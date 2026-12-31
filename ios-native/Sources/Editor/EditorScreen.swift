// SPDX-License-Identifier: AGPL-3.0-or-later

import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

public struct EditorScreen: View {
    private let projectPath: String
    private let sessionId: Int
    private let startTool: String?
    private let api: ConcatApi
    @ObservedObject private var exports: ExportManager
    @ObservedObject private var models: ModelStore
    @ObservedObject private var mediaCache: MediaCache
    private let mediaDir: URL
    private let onClosed: () -> Void

    @StateObject private var editor: EditorViewModel
    @StateObject private var captions: CaptionsViewModel
    @StateObject private var speech: SpeechViewModel
    @StateObject private var voiceover: VoiceoverViewModel

    @Environment(\.scenePhase) private var scenePhase

    private enum MenuMode: Equatable {
        case root
        case audio
        case text
    }

    private enum EditorPanel: Equatable {
        case speed
        case volume
        case opacity
        case fade
        case textNew
        case textEdit
        case effects
        case filters
        case transitions
        case aspect
        case background
        case crop
        case mask
        case animation
        case cover
        case stickers
        case captions
        case speech
        case voiceover

        var requiresClip: Bool {
            switch self {
            case .speed, .volume, .opacity, .fade, .crop, .mask, .animation, .textEdit, .effects, .filters:
                return true
            default:
                return false
            }
        }
    }

    private enum PickerRequest: String, Identifiable {
        case media
        case overlay
        case sounds
        case replaceVisual
        case replaceAudio
        case coverPhoto
        case srt
        case captionsVideo

        var id: String { rawValue }
    }

    private struct CatalogueRequest: Identifiable {
        let id = UUID()
        let shelf: Shelf
        let adjustFirst: Bool
    }

    private struct ToolItem: Identifiable {
        let id: String
        let icon: String
        let label: String
        let active: Bool
        let enabled: Bool
        let isBack: Bool
        let action: () -> Void

        init(
            id: String,
            icon: String,
            label: String,
            active: Bool = false,
            enabled: Bool = true,
            isBack: Bool = false,
            action: @escaping () -> Void
        ) {
            self.id = id
            self.icon = icon
            self.label = label
            self.active = active
            self.enabled = enabled
            self.isBack = isBack
            self.action = action
        }
    }

    @State private var menu: MenuMode = .root
    @State private var panel: EditorPanel? = nil
    @State private var fullscreen: Bool = false
    @State private var showExport: Bool = false
    @State private var catalogueRequest: CatalogueRequest? = nil
    @State private var pickerRequest: PickerRequest? = nil
    @State private var showRename: Bool = false
    @State private var renameText: String = ""
    @State private var inlineEditClip: Clip? = nil
    @State private var inlineText: String = ""
    @State private var didApplyStartTool: Bool = false

    public init(
        projectPath: String,
        sessionId: Int,
        startTool: String?,
        api: ConcatApi,
        exports: ExportManager,
        models: ModelStore,
        mediaCache: MediaCache,
        mediaDir: URL,
        onClosed: @escaping () -> Void
    ) {
        self.projectPath = projectPath
        self.sessionId = sessionId
        self.startTool = startTool
        self.api = api
        self.exports = exports
        self.models = models
        self.mediaCache = mediaCache
        self.mediaDir = mediaDir
        self.onClosed = onClosed

        self._editor = StateObject(wrappedValue: EditorViewModel(
            projectPath: projectPath,
            api: api,
            exports: exports,
            models: models,
            mediaCache: mediaCache,
            mediaDir: mediaDir
        ))
        self._captions = StateObject(wrappedValue: CaptionsViewModel(api: api, projectPath: projectPath))
        self._speech = StateObject(wrappedValue: SpeechViewModel(api: api, projectPath: projectPath))
        self._voiceover = StateObject(wrappedValue: VoiceoverViewModel(mediaDir: mediaDir))
    }

    public var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let isDesk = w >= Dimens.wideFrom && h >= Dimens.tallFrom
            let isBeside = w >= Dimens.wideFrom && h < Dimens.tallFrom

            Group {
                if isDesk {
                    deskLayout(size: geo.size)
                } else if isBeside {
                    besideLayout(size: geo.size)
                } else {
                    stackedLayout(size: geo.size)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ConcatColors.page.ignoresSafeArea())
        }
        .onChange(of: editor.selected) { newSel in
            if newSel == nil, let p = panel, p.requiresClip {
                panel = nil
            } else if newSel != nil, panel == .textNew {
                panel = nil
            }
        }
        .onChange(of: editor.view != nil) { loaded in
            if loaded && !didApplyStartTool {
                didApplyStartTool = true
                applyStartToolIfNeeded()
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .background, .inactive:
                editor.appDidEnterBackground()
            case .active:
                editor.appWillEnterForeground()
            @unknown default:
                break
            }
        }
        .sheet(isPresented: $showExport, onDismiss: {
            if case .running = exports.state { } else { exports.dismiss() }
        }) {
            if let v = editor.view {
                ExportSheet(
                    view: v,
                    exports: exports,
                    onStart: { choice in editor.startExport(choice) },
                    onClose: { showExport = false }
                )
                .presentationDetents([.medium, .large])
            }
        }
        .sheet(item: $catalogueRequest) { req in
            CatalogueSheet(
                shelf: req.shelf,
                adjustFirst: req.adjustFirst,
                editor: editor,
                onClose: { catalogueRequest = nil }
            )
            .presentationDetents([.large])
        }
        .sheet(item: $pickerRequest) { req in
            pickerSheet(for: req)
        }
        .alert("Rename project", isPresented: $showRename) {
            TextField("Project name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                editor.renameProject(renameText)
            }
        }
    }

    // MARK: - Responsive Layouts

    @ViewBuilder
    private func stackedLayout(size: CGSize) -> some View {
        VStack(spacing: 0) {
            topBar
            if fullscreen {
                previewArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                transportBar
            } else {
                let previewH = max(140, (size.height - Dimens.topBar) * Dimens.previewShare)
                previewArea
                    .frame(height: previewH)
                transportBar
                ZStack(alignment: .bottom) {
                    timelineSection
                    if panel != nil {
                        activePanelView
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                bottomToolbar
            }
        }
        .animation(.easeOut(duration: 0.22), value: panel)
    }

    @ViewBuilder
    private func besideLayout(size: CGSize) -> some View {
        VStack(spacing: 0) {
            if !fullscreen {
                topBar
            }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    previewArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    transportBar
                }
                .frame(width: fullscreen ? size.width : size.width * Dimens.besideShare)

                if !fullscreen {
                    VStack(spacing: 0) {
                        ZStack(alignment: .bottom) {
                            timelineSection
                            if panel != nil {
                                activePanelView
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        bottomToolbar
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .animation(.easeOut(duration: 0.22), value: panel)
    }

    @ViewBuilder
    private func deskLayout(size: CGSize) -> some View {
        VStack(spacing: 0) {
            topBar
            if fullscreen {
                previewArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                transportBar
            } else {
                let topH = max(220, (size.height - Dimens.topBar) * Dimens.deskPreviewShare)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        previewArea
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        transportBar
                    }
                    .frame(maxWidth: .infinity)

                    if panel != nil {
                        activePanelView
                            .frame(width: Dimens.sidePanel)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(height: topH)

                timelineSection
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomToolbar
            }
        }
        .animation(.easeOut(duration: 0.22), value: panel)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            IconAction(systemName: "xmark", label: "Save and close", size: 18, box: 38) {
                editor.close(onClosed: onClosed)
            }

            Button {
                renameText = editor.view?.name ?? ""
                showRename = true
            } label: {
                Text(editor.view?.name ?? "Concat")
                    .font(ConcatType.heading)
                    .foregroundColor(ConcatColors.fg)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if let badge = resolutionBadge {
                Button {
                    showExport = true
                } label: {
                    HStack(spacing: 3) {
                        Text(badge)
                            .font(ConcatType.badge)
                            .foregroundColor(ConcatColors.fg)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(ConcatColors.fgMuted)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .overlay(RoundedRectangle(cornerRadius: Radii.sm).stroke(ConcatColors.lineStrong, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            let canExport = (editor.view?.clips.isEmpty == false)
            AccentButton(text: "Export", enabled: canExport, height: 32) {
                showExport = true
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Dimens.topBar)
        .background(ConcatColors.page)
    }

    private var resolutionBadge: String? {
        guard let v = editor.view else { return nil }
        let m = min(v.width, v.height)
        guard m > 0 else { return nil }
        if m >= 2000 { return "4K" }
        if m >= 1300 { return "2K" }
        if m >= 1000 { return "1080P" }
        if m >= 700 { return "720P" }
        return "\(m)P"
    }

    // MARK: - Preview Area

    private var previewArea: some View {
        GeometryReader { geo in
            let v = editor.view
            let aspect = (v != nil && v!.width > 0 && v!.height > 0)
                ? CGFloat(v!.width) / CGFloat(v!.height)
                : (9.0 / 16.0)
            let availW = max(20, geo.size.width - 24)
            let availH = max(20, geo.size.height - 12)
            let boxW: CGFloat = availW / availH > aspect ? availH * aspect : availW
            let boxH: CGFloat = availW / availH > aspect ? availH : availW / aspect

            ZStack {
                Color.black
                    .overlay {
                        ZStack {
                            MetalPreviewView(preview: editor.preview)

                            if editor.previewSlower {
                                VStack {
                                    Spacer()
                                    Text("Preview runs in a slower mode on this device. Exports are not affected.")
                                        .font(ConcatType.caption)
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(RoundedRectangle(cornerRadius: Radii.sm).fill(Color.black.opacity(0.65)))
                                        .padding(.bottom, 8)
                                }
                            }

                            if let v {
                                PreviewOverlayView(
                                    view: v,
                                    selectedId: inlineEditClip == nil ? editor.selected : nil,
                                    position: editor.position,
                                    bounds: editor.bounds,
                                    onSelect: { editor.select($0) },
                                    onDoubleTapText: { clip in
                                        editor.pause()
                                        inlineText = clip.text?.optString("content", "") ?? ""
                                        inlineEditClip = clip
                                    },
                                    onCommitTransform: { id, s, ox, oy, rot in
                                        editor.setTransform(clipId: id, scale: s, offsetX: ox, offsetY: oy, rotation: rot)
                                    }
                                )
                            }

                            if let editing = inlineEditClip {
                                inlineTextEditor(clip: editing, frameSize: CGSize(width: boxW, height: boxH))
                            }
                        }
                    }
                    .frame(width: boxW, height: boxH)
                    .clipped()

                // Toast overlay
                if let toast = editor.message {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(ConcatType.label)
                            .foregroundColor(ConcatColors.fg)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: Radii.lg).fill(ConcatColors.raised))
                            .overlay(RoundedRectangle(cornerRadius: Radii.lg).stroke(ConcatColors.lineStrong, lineWidth: 1))
                            .padding(.bottom, 10)
                            .onTapGesture { editor.dismissToast() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func inlineTextEditor(clip: Clip, frameSize: CGSize) -> some View {
        let fontSize = clip.text?.optDouble("fontSize", 0.07) ?? 0.07
        let colorHex = clip.text?.optNonBlankString("color") ?? "#FFFFFF"
        let ptSize = min(max(CGFloat(fontSize) * frameSize.height * CGFloat(clip.scale), 14), 40)

        ZStack {
            Color.black.opacity(0.72)
                .onTapGesture { commitInlineText(clip: clip) }

            TextField("Enter text", text: $inlineText, axis: .vertical)
                .font(.system(size: ptSize, weight: .bold))
                .foregroundColor(Color(cssHex: colorHex))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .offset(
                    x: frameSize.width * CGFloat(clip.offsetX),
                    y: frameSize.height * CGFloat(clip.offsetY)
                )

            VStack {
                HStack {
                    Spacer()
                    Button {
                        commitInlineText(clip: clip)
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(ConcatColors.onAccent)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(ConcatColors.accent))
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                }
                Spacer()
            }
        }
    }

    private func commitInlineText(clip: Clip) {
        let fontSize = clip.text?.optDouble("fontSize", 0.07) ?? 0.07
        let colorHex = clip.text?.optNonBlankString("color") ?? "#FFFFFF"
        editor.saveText(clipId: clip.id, content: inlineText, fontSize: fontSize, color: colorHex)
        inlineEditClip = nil
    }

    // MARK: - Transport Bar

    private var transportBar: some View {
        let dur = editor.view?.duration ?? 0.0
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(shortTimecode(editor.position))
                    .font(ConcatType.timecode)
                    .foregroundColor(ConcatColors.fg)
                Text(" / ")
                    .font(ConcatType.timecode)
                    .foregroundColor(ConcatColors.fgDim)
                Text(shortTimecode(dur))
                    .font(ConcatType.timecode)
                    .foregroundColor(ConcatColors.fgDim)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)

            IconAction(
                systemName: editor.playing ? "pause.fill" : "play.fill",
                label: editor.playing ? "Pause" : "Play",
                enabled: dur > 0,
                size: 22,
                box: 44
            ) {
                editor.togglePlay()
            }

            HStack(spacing: 2) {
                Spacer(minLength: 0)
                if let clip = editor.selectedClip, clip.kind.placeable {
                    let keyed = editor.isKeyedAtPlayhead(clip)
                    IconAction(
                        systemName: keyed ? "diamond.fill" : "diamond",
                        label: "Keyframe",
                        tint: keyed ? ConcatColors.accent : ConcatColors.fg,
                        size: 16,
                        box: 36
                    ) {
                        editor.toggleKeyframe()
                    }
                }
                IconAction(
                    systemName: "arrow.uturn.backward",
                    label: "Undo",
                    enabled: editor.view?.canUndo == true,
                    size: 18,
                    box: 36
                ) {
                    editor.undo()
                }
                IconAction(
                    systemName: "arrow.uturn.forward",
                    label: "Redo",
                    enabled: editor.view?.canRedo == true,
                    size: 18,
                    box: 36
                ) {
                    editor.redo()
                }
                IconAction(
                    systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    label: "Fullscreen",
                    tint: fullscreen ? ConcatColors.accent : ConcatColors.fg,
                    size: 16,
                    box: 36
                ) {
                    fullscreen.toggle()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12)
        .frame(height: Dimens.transport)
        .background(ConcatColors.page)
    }

    // MARK: - Timeline Section

    @ViewBuilder
    private var timelineSection: some View {
        if let v = editor.view {
            TimelineView(
                view: v,
                position: editor.position,
                selectedId: editor.selected,
                coverImage: editor.coverImage,
                mediaCache: mediaCache,
                projectPath: projectPath,
                onScrub: { editor.scrubTo($0) },
                onSelect: { editor.select($0) },
                onTrim: { id, edge, delta in editor.trim(clipId: id, edge: edge, delta: delta) },
                onMove: { id, start, target in editor.move(clipId: id, start: start, target: target) },
                onAddMedia: { pickerRequest = .media },
                onOpenCover: { panel = .cover },
                onOpenTransition: { clipId in
                    editor.select(clipId)
                    panel = .transitions
                },
                onToggleMainSound: { trackId, muted in
                    editor.setTrackSoundMuted(trackId: trackId, muted: muted)
                }
            )
        } else {
            ProgressView()
                .tint(ConcatColors.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Bottom Toolbar

    private var bottomToolbar: some View {
        let items = currentTools()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(items) { item in
                    if item.isBack {
                        IconAction(systemName: item.icon, label: "Back", size: 18, box: 44, action: item.action)
                        Rectangle()
                            .fill(ConcatColors.lineStrong)
                            .frame(width: 1, height: 32)
                            .padding(.trailing, 4)
                    } else {
                        ToolButton(
                            systemImage: item.icon,
                            label: item.label,
                            active: item.active,
                            enabled: item.enabled,
                            action: item.action
                        )
                    }
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: Dimens.toolbar)
        .background(ConcatColors.launchPanel)
        .overlay(alignment: .top) {
            Rectangle().fill(ConcatColors.line).frame(height: 1)
        }
    }

    private func togglePanel(_ target: EditorPanel) {
        panel = (panel == target) ? nil : target
    }

    private func currentTools() -> [ToolItem] {
        let mainId = editor.view?.mainTrackId

        if let sel = editor.selectedClip {
            if sel.kind == .transition {
                return [
                    ToolItem(id: "back", icon: "chevron.left", label: "", isBack: true) {
                        editor.select(nil)
                        panel = nil
                    },
                    ToolItem(id: "change", icon: "square.on.square.intersection.dashed", label: "Change", active: panel == .transitions) {
                        togglePanel(.transitions)
                    },
                    ToolItem(id: "adjust", icon: "slider.horizontal.3", label: "Adjust") {
                        catalogueRequest = CatalogueRequest(shelf: .transitions, adjustFirst: true)
                    },
                    ToolItem(id: "dup", icon: "doc.on.doc", label: "Duplicate") {
                        editor.duplicateSelected()
                    },
                    ToolItem(id: "del", icon: "trash", label: "Delete") {
                        editor.deleteSelected()
                    }
                ]
            }

            let picture = sel.kind.isPicture
            let sound = sel.kind.hasSound
            let moved = abs(sel.scale - 1.0) > 1e-4 || abs(sel.offsetX) > 1e-4 || abs(sel.offsetY) > 1e-4 || abs(sel.rotation) > 1e-4
            let media = editor.view?.mediaOf(sel)

            var tools: [ToolItem] = [
                ToolItem(id: "back", icon: "chevron.left", label: "", isBack: true) {
                    editor.select(nil)
                    panel = nil
                }
            ]
            if sel.kind == .text {
                tools.append(ToolItem(id: "editText", icon: "textformat", label: "Edit", active: panel == .textEdit) {
                    togglePanel(.textEdit)
                })
            }
            tools.append(ToolItem(id: "split", icon: "scissors", label: "Split") {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                editor.split()
            })
            if sel.kind != .text {
                tools.append(ToolItem(id: "speed", icon: "gauge.with.dots.needle.67percent", label: "Speed", active: panel == .speed) {
                    togglePanel(.speed)
                })
            }
            if sound {
                tools.append(ToolItem(id: "volume", icon: "speaker.wave.2", label: "Volume", active: panel == .volume) {
                    togglePanel(.volume)
                })
                tools.append(ToolItem(id: "fade", icon: "waveform.path.ecg", label: "Fade", active: panel == .fade) {
                    togglePanel(.fade)
                })
            }
            tools.append(ToolItem(id: "delete", icon: "trash", label: "Delete") { editor.deleteSelected() })
            tools.append(ToolItem(id: "duplicate", icon: "doc.on.doc", label: "Duplicate") { editor.duplicateSelected() })
            tools.append(ToolItem(id: "effects", icon: "sparkles", label: "Effects", active: panel == .effects) {
                togglePanel(.effects)
            })
            if sel.kind != .audio {
                tools.append(ToolItem(id: "filters", icon: "camera.filters", label: "Filters", active: panel == .filters) {
                    togglePanel(.filters)
                })
            }
            tools.append(ToolItem(id: "adjust", icon: "slider.horizontal.3", label: "Adjust") {
                catalogueRequest = CatalogueRequest(shelf: .effects, adjustFirst: true)
            })
            if sel.kind != .audio {
                tools.append(ToolItem(id: "opacity", icon: "circle.lefthalf.filled", label: "Opacity", active: panel == .opacity) {
                    togglePanel(.opacity)
                })
            }
            if picture {
                tools.append(ToolItem(id: "flip", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", label: "Flip", active: sel.flipH) {
                    editor.flip()
                })
            }
            if sel.kind.placeable {
                tools.append(ToolItem(id: "anim", icon: "wand.and.stars", label: "Animation", active: panel == .animation) {
                    togglePanel(.animation)
                })
            }
            if picture {
                tools.append(ToolItem(id: "crop", icon: "crop", label: "Crop", active: panel == .crop) {
                    togglePanel(.crop)
                })
                tools.append(ToolItem(id: "mask", icon: "circle.dashed", label: "Mask", active: panel == .mask) {
                    togglePanel(.mask)
                })
                tools.append(ToolItem(id: "freeze", icon: "snowflake", label: "Freeze") {
                    editor.freeze()
                })
            }
            if sel.kind == .video || sel.kind == .audio {
                let isThisReversing = editor.reversing?.clipId == sel.id
                let revPct = Int((editor.reversing?.fraction ?? 0) * 100)
                tools.append(ToolItem(
                    id: "reverse",
                    icon: "backward.end.alt",
                    label: isThisReversing ? "Reversing \(revPct)%" : "Reverse",
                    active: isThisReversing,
                    enabled: isThisReversing || editor.reversing == nil
                ) {
                    if isThisReversing { editor.cancelReverse() } else { editor.reverse() }
                })
            }
            if picture || sel.kind == .audio {
                tools.append(ToolItem(id: "replace", icon: "arrow.triangle.2.circlepath", label: "Replace") {
                    pickerRequest = (sel.kind == .audio) ? .replaceAudio : .replaceVisual
                })
                tools.append(ToolItem(id: "slot", icon: "square.grid.2x2", label: "Template slot", active: media?.placeholder == true) {
                    editor.toggleSlot()
                })
            }
            if sel.kind == .video {
                tools.append(ToolItem(
                    id: "mute",
                    icon: sel.muted ? "speaker.slash" : "speaker.wave.2",
                    label: sel.muted ? "Unmute" : "Mute",
                    active: sel.muted
                ) {
                    editor.toggleMute()
                })
            }
            if sel.kind.placeable {
                tools.append(ToolItem(id: "reset", icon: "arrow.counterclockwise", label: "Reset", enabled: moved) {
                    editor.resetTransform()
                })
            }
            if sound {
                tools.append(ToolItem(id: "captions", icon: "captions.bubble", label: "Captions", active: panel == .captions) {
                    togglePanel(.captions)
                })
            }
            if picture && sel.trackId == mainId {
                tools.append(ToolItem(id: "transition", icon: "square.on.square.intersection.dashed", label: "Transition", active: panel == .transitions) {
                    togglePanel(.transitions)
                })
            }
            return tools
        }

        // Unselected menus
        switch menu {
        case .root:
            return [
                ToolItem(id: "edit", icon: "scissors", label: "Edit") { editor.selectAtPlayhead(trackId: mainId) },
                ToolItem(id: "audio", icon: "music.note", label: "Audio") { menu = .audio },
                ToolItem(id: "text", icon: "textformat", label: "Text") { menu = .text },
                ToolItem(id: "stickers", icon: "star.square", label: "Stickers", active: panel == .stickers) { togglePanel(.stickers) },
                ToolItem(id: "overlay", icon: "square.stack.3d.up", label: "Overlay") { pickerRequest = .overlay },
                ToolItem(id: "effects", icon: "sparkles", label: "Effects", active: panel == .effects) {
                    editor.selectAtPlayhead(trackId: mainId)
                    togglePanel(.effects)
                },
                ToolItem(id: "filters", icon: "camera.filters", label: "Filters", active: panel == .filters) {
                    editor.selectAtPlayhead(trackId: mainId)
                    togglePanel(.filters)
                },
                ToolItem(id: "captions", icon: "captions.bubble", label: "Captions", active: panel == .captions) { togglePanel(.captions) },
                ToolItem(id: "transitions", icon: "square.on.square.intersection.dashed", label: "Transitions", active: panel == .transitions) { togglePanel(.transitions) },
                ToolItem(id: "aspect", icon: "aspectratio", label: "Aspect", active: panel == .aspect) { togglePanel(.aspect) },
                ToolItem(id: "background", icon: "checkerboard.rectangle", label: "Background", active: panel == .background) { togglePanel(.background) },
                ToolItem(id: "adjust", icon: "slider.horizontal.3", label: "Adjust") {
                    editor.selectAtPlayhead(trackId: mainId)
                    catalogueRequest = CatalogueRequest(shelf: .effects, adjustFirst: true)
                },
                ToolItem(id: "media", icon: "plus.rectangle.on.folder", label: "Media") { pickerRequest = .media }
            ]

        case .audio:
            return [
                ToolItem(id: "back", icon: "chevron.left", label: "", isBack: true) { menu = .root },
                ToolItem(id: "sounds", icon: "music.note.list", label: "Sounds") { pickerRequest = .sounds },
                ToolItem(id: "voiceover", icon: "mic", label: "Voiceover", active: panel == .voiceover) { togglePanel(.voiceover) },
                ToolItem(id: "tts", icon: "waveform", label: "Text to speech", active: panel == .speech) { togglePanel(.speech) },
                ToolItem(id: "captions", icon: "captions.bubble", label: "Captions", active: panel == .captions) { togglePanel(.captions) }
            ]

        case .text:
            return [
                ToolItem(id: "back", icon: "chevron.left", label: "", isBack: true) { menu = .root },
                ToolItem(id: "addText", icon: "plus", label: "Add text", active: panel == .textNew) { togglePanel(.textNew) },
                ToolItem(id: "autoCap", icon: "captions.bubble", label: "Auto captions", active: panel == .captions) { togglePanel(.captions) },
                ToolItem(id: "tts", icon: "waveform", label: "Text to speech", active: panel == .speech) { togglePanel(.speech) }
            ]
        }
    }

    // MARK: - Active Panel Routing

    @ViewBuilder
    private var activePanelView: some View {
        let close: () -> Void = { panel = nil }
        switch panel {
        case .speed:
            if let clip = editor.selectedClip {
                SpeedPanel(clip: clip, onCommit: { editor.setSpeed($0) }, onClose: close)
            }
        case .volume:
            if let clip = editor.selectedClip {
                VolumePanel(clip: clip, onCommit: { editor.setVolume($0) }, onToggleMute: { editor.toggleMute() }, onClose: close)
            }
        case .opacity:
            if let clip = editor.selectedClip {
                OpacityPanel(clip: clip, onCommit: { editor.setOpacity($0) }, onClose: close)
            }
        case .fade:
            if let clip = editor.selectedClip {
                FadePanel(clip: clip, onCommit: { editor.setFades(fadeIn: $0, fadeOut: $1) }, onClose: close)
            }
        case .textNew:
            TextPanel(clip: nil, onSave: { id, c, s, col, w in editor.saveText(clipId: id, content: c, fontSize: s, color: col, fontWeight: w) }, onClose: close)
        case .textEdit:
            if let clip = editor.selectedClip {
                TextPanel(clip: clip, onSave: { id, c, s, col, w in editor.saveText(clipId: id, content: c, fontSize: s, color: col, fontWeight: w) }, onClose: close)
            }
        case .effects:
            PackagePanel(shelf: .effects, editor: editor, onOpenAll: { catalogueRequest = CatalogueRequest(shelf: .effects, adjustFirst: false) }, onClose: close)
        case .filters:
            PackagePanel(shelf: .filters, editor: editor, onOpenAll: { catalogueRequest = CatalogueRequest(shelf: .filters, adjustFirst: false) }, onClose: close)
        case .transitions:
            PackagePanel(shelf: .transitions, editor: editor, onOpenAll: { catalogueRequest = CatalogueRequest(shelf: .transitions, adjustFirst: false) }, onClose: close)
        case .aspect:
            AspectPanel(width: editor.view?.width ?? 1080, height: editor.view?.height ?? 1920, onPick: { editor.setAspect(width: $0, height: $1) }, onClose: close)
        case .background:
            BackgroundPanel(onPick: { editor.setBackground($0) }, onClose: close)
        case .crop:
            if let clip = editor.selectedClip {
                CropPanel(clip: clip, onCommit: { editor.setLook($0) }, onClose: close)
            }
        case .mask:
            if let clip = editor.selectedClip {
                MaskPanel(clip: clip, onCommit: { editor.setLook($0) }, onClose: close)
            }
        case .animation:
            if let clip = editor.selectedClip {
                AnimationPanel(clip: clip, onCommit: { editor.setLook($0) }, onClose: close)
            }
        case .cover:
            CoverPanel(
                hasCover: editor.view?.cover != nil,
                coverImage: editor.coverImage,
                onUseCurrentFrame: { editor.setCoverFrame() },
                onPickPhoto: { pickerRequest = .coverPhoto },
                onReset: { editor.resetCover() },
                onClose: close
            )
        case .stickers:
            StickersPanel(shapes: editor.stickers, onAdd: { card, name in editor.addSticker(card, name: name) }, onClose: close)
        case .captions:
            CaptionsPanel(captions: captions, editor: editor, models: models, onImportSrt: { pickerRequest = .srt }, onClose: close)
        case .speech:
            SpeechPanel(speech: speech, editor: editor, models: models, onClose: close)
        case .voiceover:
            VoiceoverPanel(voiceover: voiceover, editor: editor, onClose: close)
        case nil:
            EmptyView()
        }
    }

    // MARK: - Pickers & Start Tool

    private func applyStartToolIfNeeded() {
        switch startTool {
        case "captions":
            let hasSound = editor.view?.clips.contains { $0.kind.hasSound } == true
            if hasSound {
                panel = .captions
            } else {
                pickerRequest = .captionsVideo
            }
        case "speech":
            panel = .speech
        default:
            break
        }
    }

    @ViewBuilder
    private func pickerSheet(for request: PickerRequest) -> some View {
        switch request {
        case .media:
            PhotoVideoPicker(filter: .any(of: [.videos, .images]), selectionLimit: 50, mediaDir: mediaDir) { urls in
                pickerRequest = nil
                editor.importFiles(urls, audio: false)
            }
        case .overlay:
            PhotoVideoPicker(filter: .any(of: [.videos, .images]), selectionLimit: 10, mediaDir: mediaDir) { urls in
                pickerRequest = nil
                editor.importOverlay(urls)
            }
        case .sounds:
            DocumentPicker(contentTypes: [.audio], allowsMultipleSelection: true) { urls in
                pickerRequest = nil
                let local = urls.compactMap { try? copyMediaToLocalDir($0, mediaDir: mediaDir) }
                editor.importFiles(local, audio: true)
            }
        case .replaceVisual:
            PhotoVideoPicker(filter: .any(of: [.videos, .images]), selectionLimit: 1, mediaDir: mediaDir) { urls in
                pickerRequest = nil
                if let first = urls.first { editor.replace(fileURL: first) }
            }
        case .replaceAudio:
            DocumentPicker(contentTypes: [.audio], allowsMultipleSelection: false) { urls in
                pickerRequest = nil
                if let first = urls.first, let local = try? copyMediaToLocalDir(first, mediaDir: mediaDir) {
                    editor.replace(fileURL: local)
                }
            }
        case .coverPhoto:
            PhotoVideoPicker(filter: .images, selectionLimit: 1, mediaDir: mediaDir) { urls in
                pickerRequest = nil
                if let first = urls.first { editor.setCoverPicture(first) }
            }
        case .srt:
            DocumentPicker(contentTypes: [.plainText, .data], allowsMultipleSelection: false) { urls in
                pickerRequest = nil
                if let first = urls.first, let local = try? copyMediaToLocalDir(first, mediaDir: mediaDir) {
                    editor.importSubtitles(local)
                    panel = nil
                }
            }
        case .captionsVideo:
            PhotoVideoPicker(filter: .videos, selectionLimit: 1, mediaDir: mediaDir) { urls in
                pickerRequest = nil
                if !urls.isEmpty {
                    editor.importFiles(urls, audio: false)
                }
                panel = .captions
            }
        }
    }
}

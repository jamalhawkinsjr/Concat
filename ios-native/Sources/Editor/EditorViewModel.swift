// SPDX-License-Identifier: AGPL-3.0-or-later

import Combine
import Foundation
import SwiftUI
import UIKit

public enum LaneTarget: Equatable {
    case existing(String)
    case newTop
    case newBottom
}

public enum Shelf: String, Equatable, CaseIterable, Identifiable {
    case effects = "Effects"
    case filters = "Filters"
    case transitions = "Transitions"

    public var id: String { rawValue }

    public func kinds(for clip: Clip?) -> [String] {
        switch self {
        case .effects:
            guard let clip else { return ["effect"] }
            switch clip.kind {
            case .audio: return ["audio"]
            case .video: return ["effect", "audio"]
            default: return ["effect"]
            }
        case .filters:
            return ["filter"]
        case .transitions:
            return ["transition"]
        }
    }
}

@MainActor
public final class EditorViewModel: ObservableObject {
    public let projectPath: String
    public let api: ConcatApi
    public let exports: ExportManager
    public let models: ModelStore
    public let mediaCache: MediaCache
    public let mediaDir: URL

    @Published public private(set) var view: ProjectView? = nil
    @Published public var selected: String? = nil
    @Published public var position: Double = 0.0
    @Published public private(set) var playing: Bool = false
    @Published public private(set) var previewSlower: Bool = false
    @Published public private(set) var busy: Bool = false
    @Published public var message: String? = nil
    @Published public private(set) var reversing: (clipId: String, fraction: Double)? = nil
    @Published public private(set) var bounds: [String: ClipBounds] = [:]
    @Published public private(set) var stickers: [ShapeCard] = []
    @Published public private(set) var coverImage: UIImage? = nil
    @Published public private(set) var preview: PreviewBridge? = nil
    @Published public private(set) var packages: [PackageInfo] = []
    @Published public private(set) var packagesLoaded: Bool = false

    private var pollTask: Task<Void, Never>?
    private var autosaveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var seekTask: Task<Void, Never>?
    private var pendingSeek: Double? = nil
    private var scrubbedAt: Date = .distantPast
    private var dirty: Bool = false
    private var isBackgrounded: Bool = false
    private var closed: Bool = false

    private var editQueueRunning = false
    private var editQueue: [() async -> Void] = []

    private var liveChainPending: (clipId: String, field: String, chain: [JSONValue])? = nil
    private var liveChainRunning = false

    private var reverseTracker: JobTracker!
    private var eventCancellable: AnyCancellable?
    private var lastCoverJSON: JSONValue? = nil

    public var selectedClip: Clip? {
        view?.clip(selected)
    }

    public init(
        projectPath: String,
        api: ConcatApi,
        exports: ExportManager,
        models: ModelStore,
        mediaCache: MediaCache,
        mediaDir: URL
    ) {
        self.projectPath = projectPath
        self.api = api
        self.exports = exports
        self.models = models
        self.mediaCache = mediaCache
        self.mediaDir = mediaDir

        self.reverseTracker = JobTracker(prefix: "reverse") { [weak self] event in
            self?.handleReverseEvent(event)
        }

        self.eventCancellable = api.rawEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.reverseTracker.offer(event)
            }

        open()
    }

    deinit {
        pollTask?.cancel()
        autosaveTask?.cancel()
        toastTask?.cancel()
        seekTask?.cancel()
    }

    private func open() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let opened = try await self.api.openProject(self.projectPath)
                self.applyView(opened)
                let prev = try await self.api.preview(projectPath: self.projectPath)
                self.preview = prev
                self.startPolling()
                self.loadStaticCatalogues()
            } catch {
                self.toast(error.localizedDescription)
            }
        }
    }

    private func loadStaticCatalogues() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let shapes = try? await self.api.shapes() {
                self.stickers = shapes
            }
            if let pkgs = try? await self.api.catalogue() {
                self.packages = pkgs
                self.packagesLoaded = true
            } else {
                self.packagesLoaded = true
            }
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let preview = self.preview else { break }
                let nowPlaying = preview.isPlaying()
                self.playing = nowPlaying
                self.previewSlower = preview.slower()
                if Date().timeIntervalSince(self.scrubbedAt) >= 0.3 {
                    let pos = preview.position()
                    if let maxDur = self.view?.duration {
                        self.position = min(max(pos, 0), max(0, maxDur))
                    } else {
                        self.position = max(0, pos)
                    }
                }
                let delayNs: UInt64 = nowPlaying ? 33_000_000 : 250_000_000
                try? await Task.sleep(nanoseconds: delayNs)
            }
        }
    }

    public func toast(_ text: String) {
        message = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled {
                self?.message = nil
            }
        }
    }

    public func dismissToast() {
        toastTask?.cancel()
        message = nil
    }

    private func applyView(_ next: ProjectView, selectCreated: Bool = false) {
        view = next
        if selectCreated, let cid = next.createdId {
            selected = cid
        } else if let sel = selected, next.clip(sel) == nil {
            selected = nil
        }
        position = min(max(position, 0), max(0, next.duration))
        refreshBounds()
        refreshCoverIfNeeded(next.cover)
    }

    private func refreshBounds() {
        let path = projectPath
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let map = try? await self.api.clipBounds(path) {
                self.bounds = map
            }
        }
    }

    private func refreshCoverIfNeeded(_ cover: JSONValue?) {
        guard cover != lastCoverJSON else { return }
        lastCoverJSON = cover
        guard cover != nil else {
            coverImage = nil
            return
        }
        let path = projectPath
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("concat-cover-\(UUID().uuidString).png")
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.api.projectCover(path, output: outURL.path, width: 160, height: 160)
                if let img = UIImage(contentsOfFile: outURL.path) {
                    self.coverImage = img
                }
            } catch {
                // Keep existing cover preview if rendering fails transiently.
            }
            try? FileManager.default.removeItem(at: outURL)
        }
    }

    // MARK: - Serialized Edit Queue & Autosave

    public func edit(
        selectCreated: Bool = false,
        _ operation: @escaping () async throws -> ProjectView
    ) {
        editQueue.append { [weak self] in
            guard let self else { return }
            self.busy = true
            defer { self.busy = false }
            do {
                let updated = try await operation()
                try? self.preview?.refresh()
                self.applyView(updated, selectCreated: selectCreated)
                self.saveSoon()
            } catch {
                self.toast(error.localizedDescription)
            }
        }
        drainEditQueue()
    }

    private func drainEditQueue() {
        guard !editQueueRunning else { return }
        editQueueRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.editQueueRunning = false }
            while !self.editQueue.isEmpty {
                let next = self.editQueue.removeFirst()
                await next()
            }
        }
    }

    private func saveSoon() {
        dirty = true
        autosaveTask?.cancel()
        if isBackgrounded {
            flushSave()
            return
        }
        autosaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled else { return }
            self.flushSave()
        }
    }

    private func flushSave() {
        guard dirty, !closed else { return }
        dirty = false
        let path = projectPath
        Task {
            try? await api.saveProject(path)
        }
    }

    // MARK: - Lifecycle

    public func appDidEnterBackground() {
        isBackgrounded = true
        pause()
        autosaveTask?.cancel()
        flushSave()
    }

    public func appWillEnterForeground() {
        isBackgrounded = false
    }

    public func close(onClosed: @escaping () -> Void) {
        guard !closed else { return }
        closed = true
        pause()
        pollTask?.cancel()
        autosaveTask?.cancel()
        preview?.release()
        preview = nil

        let path = projectPath
        let snap = view
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let snap {
                await self.writeProjectCardMetadata(path: path, view: snap)
            }
            try? await self.api.closeProject(path, save: true)
            onClosed()
        }
    }

    private func writeProjectCardMetadata(path: String, view: ProjectView) async {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let cardURL = folder.appendingPathComponent(".concat-card.json")
        let cardJSON = JSONValue.object([
            "duration": .number(view.duration),
            "clips": .int(Int64(view.clips.count)),
            "savedAt": .int(Int64(Date().timeIntervalSince1970 * 1000))
        ]).toJSONString()
        try? cardJSON.write(to: cardURL, atomically: true, encoding: .utf8)

        let thumbURL = folder.appendingPathComponent(".concat-thumb.png")
        if view.clips.isEmpty {
            try? FileManager.default.removeItem(at: thumbURL)
            return
        }
        let targetW = view.height >= view.width ? 270 : 480
        let targetH = max(2, Int((Double(targetW) * Double(view.height) / Double(max(1, view.width))).rounded()) & ~1)
        if view.cover != nil {
            try? await api.projectCover(path, output: thumbURL.path, width: targetW, height: targetH)
        } else {
            let at = min(0.5, max(0.0, view.duration * 0.1))
            try? await api.previewFrameTo(path, time: at, output: thumbURL.path, width: targetW, height: targetH)
        }
    }

    // MARK: - Transport

    public func togglePlay() {
        guard let preview, (view?.duration ?? 0) > 0 else { return }
        if preview.isPlaying() {
            preview.pause()
            playing = false
        } else {
            preview.play()
            playing = true
        }
    }

    public func pause() {
        guard let preview else { return }
        if preview.isPlaying() {
            preview.pause()
        }
        playing = false
    }

    public func scrubTo(_ seconds: Double) {
        let maxDur = max(0.0, view?.duration ?? 0.0)
        let clamped = min(max(seconds, 0.0), maxDur)
        if playing { pause() }
        scrubbedAt = Date()
        position = clamped
        pendingSeek = clamped
        guard seekTask == nil else { return }
        seekTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.seekTask = nil }
            while let target = self.pendingSeek {
                self.pendingSeek = nil
                self.preview?.seek(target)
                await Task.yield()
            }
        }
    }

    public func select(_ clipId: String?) {
        selected = clipId
    }

    public func selectAtPlayhead(trackId: String? = nil) {
        guard let view else { return }
        let candidates = trackId == nil ? view.clips : view.clips.filter { $0.trackId == trackId }
        if let under = candidates.first(where: { position >= $0.start && position < $0.end }) {
            selected = under.id
            return
        }
        if let nearest = candidates.min(by: { abs($0.start - position) < abs($1.start - position) }) {
            selected = nearest.id
        }
    }

    // MARK: - Undo / Redo & Timeline Edits

    public func undo() {
        edit { [api, projectPath] in try await api.undo(projectPath) }
    }

    public func redo() {
        edit { [api, projectPath] in try await api.redo(projectPath) }
    }

    public func move(clipId: String, start: Double, target: LaneTarget) {
        let clampedStart = max(0.0, start)
        let cmd: JSONValue
        switch target {
        case .existing(let trackId):
            cmd = Commands.moveClips(moves: [(clipId: clipId, start: clampedStart, trackId: trackId)])
        case .newTop:
            cmd = Commands.moveClipsToNewTrack(moves: [(clipId: clipId, start: clampedStart)], bottom: false)
        case .newBottom:
            cmd = Commands.moveClipsToNewTrack(moves: [(clipId: clipId, start: clampedStart)], bottom: true)
        }
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func trim(clipId: String, edge: String, delta: Double) {
        let cmd = Commands.trimClip(clipId: clipId, edge: edge, delta: delta, ripple: false)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func split() {
        guard let clip = selectedClip else { return }
        let at = position
        let cmd = Commands.splitClips(clipIds: [clip.id], time: at)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func deleteSelected() {
        guard let clip = selectedClip else { return }
        selected = nil
        let cmd = Commands.removeClips(clipIds: [clip.id], ripple: true)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func duplicateSelected() {
        guard let clip = selectedClip else { return }
        let cmd = Commands.duplicateClips(clipIds: [clip.id])
        edit(selectCreated: true) { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func freeze() {
        guard let view, let clip = selectedClip else { return }
        let margin = 1.0 / max(1.0, view.fps)
        guard position > clip.start + margin && position < clip.end - margin else {
            toast("Move the playhead inside the clip to freeze it.")
            return
        }
        let at = position
        edit(selectCreated: true) { [api, projectPath] in
            try await api.freezeClip(path: projectPath, clipId: clip.id, time: at, duration: 1.0)
        }
    }

    public func replace(fileURL: URL) {
        guard let clip = selectedClip else { return }
        edit { [api, projectPath] in
            try await api.replaceClip(path: projectPath, clipId: clip.id, file: fileURL.path)
        }
    }

    public func reverse() {
        guard let clip = selectedClip else { return }
        guard reversing == nil else {
            toast("A reverse is already running.")
            return
        }
        reversing = (clip.id, 0.0)
        reverseTracker.expect()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let job = try await self.api.reverseClip(path: self.projectPath, clipId: clip.id)
                self.reverseTracker.start(job)
            } catch {
                self.reverseTracker.stop()
                self.reversing = nil
                self.toast(error.localizedDescription)
            }
        }
    }

    public func cancelReverse() {
        guard let job = reverseTracker.job else { return }
        Task {
            try? await api.reverseCancel(job: job)
        }
    }

    private func handleReverseEvent(_ event: JSONValue) {
        let kind = event.optString("event")
        switch kind {
        case "reverse.progress":
            if let cur = reversing {
                reversing = (cur.clipId, min(max(event.optDouble("fraction", 0.0), 0.0), 1.0))
            }
        case "reverse.done":
            let clipId = event.optString("clipId")
            let file = event.optString("file")
            let sourceStart = event.optDouble("sourceStart", 0.0)
            let covered = event.optDouble("covered", 0.0)
            reverseTracker.stop()
            reversing = nil
            edit { [api, projectPath] in
                try await api.useReversedClip(
                    path: projectPath,
                    clipId: clipId,
                    file: file,
                    sourceStart: sourceStart,
                    covered: covered
                )
            }
        case "reverse.failed":
            reverseTracker.stop()
            reversing = nil
            if !event.wasCancelled {
                toast(event.errorMessage(fallback: "Reverse failed."))
            }
        default:
            break
        }
    }

    // MARK: - Clip Properties

    public func setSpeed(_ speed: Double) {
        guard let clip = selectedClip else { return }
        let rounded = (speed * 100.0).rounded() / 100.0
        let cmd = Commands.setClipSpeed(clipId: clip.id, speed: rounded)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setVolume(_ volume: Double) {
        guard let clip = selectedClip else { return }
        let cmd = Commands.updateClip(clipId: clip.id, patch: ["volume": .number(volume)])
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setOpacity(_ opacity: Double) {
        guard let clip = selectedClip else { return }
        let cmd = Commands.updateClip(clipId: clip.id, patch: ["opacity": .number(min(max(opacity, 0.0), 1.0))])
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setFades(fadeIn: Double, fadeOut: Double) {
        guard let clip = selectedClip else { return }
        let cmd = Commands.updateClip(clipId: clip.id, patch: [
            "fadeIn": .number(max(0, fadeIn)),
            "fadeOut": .number(max(0, fadeOut))
        ])
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setLook(_ patch: [String: JSONValue]) {
        guard let clip = selectedClip else { return }
        let cmd = Commands.updateClip(clipId: clip.id, patch: patch)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func toggleMute() {
        guard let clip = selectedClip else { return }
        let cmd = Commands.updateClip(clipId: clip.id, patch: ["muted": .bool(!clip.muted)])
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setTrackSoundMuted(trackId: String, muted: Bool) {
        guard let view else { return }
        let videos = view.clips.filter { $0.trackId == trackId && $0.kind == .video }
        guard !videos.isEmpty else { return }
        let cmds = videos.map { Commands.updateClip(clipId: $0.id, patch: ["muted": .bool(muted)]) }
        edit { [api, projectPath] in try await api.apply(projectPath, command: Commands.batch(cmds)) }
    }

    public func toggleSlot() {
        guard let view, let clip = selectedClip, let media = view.mediaOf(clip) else { return }
        let cmd = Commands.setMediaPlaceholder(mediaId: media.id, placeholder: !media.placeholder)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func flip() {
        guard let clip = selectedClip else { return }
        let cmd = Commands.updateClip(clipId: clip.id, patch: ["flipH": .bool(!clip.flipH)])
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setTransform(clipId: String, scale: Double, offsetX: Double, offsetY: Double, rotation: Double) {
        let cmd = Commands.setClipTransform(
            clipId: clipId,
            scale: scale,
            offsetX: offsetX,
            offsetY: offsetY,
            rotation: rotation
        )
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func resetTransform() {
        guard let clip = selectedClip else { return }
        setTransform(clipId: clip.id, scale: 1.0, offsetX: 0.0, offsetY: 0.0, rotation: 0.0)
    }

    public func isKeyedAtPlayhead(_ clip: Clip) -> Bool {
        guard let view, clip.duration > 0 else { return false }
        let at = min(max((position - clip.start) / clip.duration, 0.0), 1.0)
        let tol = 0.5 / (max(1.0, view.fps) * clip.duration)
        return clip.keyedAt(at, tolerance: tol)
    }

    public func toggleKeyframe() {
        guard let view, let clip = selectedClip, clip.duration > 0 else { return }
        let at = min(max((position - clip.start) / clip.duration, 0.0), 1.0)
        let tol = 0.5 / (max(1.0, view.fps) * clip.duration)
        if clip.keyedAt(at, tolerance: tol) {
            var clears: [JSONValue] = []
            for (prop, times) in clip.keys {
                for t in times where abs(t - at) <= tol {
                    clears.append(Commands.clearClipKey(clipId: clip.id, property: prop, at: t))
                }
            }
            guard !clears.isEmpty else { return }
            edit { [api, projectPath] in try await api.apply(projectPath, command: Commands.batch(clears)) }
        } else {
            let sets: [JSONValue] = [
                Commands.setClipKey(clipId: clip.id, property: "scale", at: at, value: clip.scale),
                Commands.setClipKey(clipId: clip.id, property: "offsetX", at: at, value: clip.offsetX),
                Commands.setClipKey(clipId: clip.id, property: "offsetY", at: at, value: clip.offsetY),
                Commands.setClipKey(clipId: clip.id, property: "rotation", at: at, value: clip.rotation),
                Commands.setClipKey(clipId: clip.id, property: "opacity", at: at, value: clip.opacity)
            ]
            edit { [api, projectPath] in try await api.apply(projectPath, command: Commands.batch(sets)) }
        }
    }

    // MARK: - Project & Timeline Settings

    public func setAspect(width: Int, height: Int) {
        guard let view else { return }
        edit { [api, projectPath] in
            try await api.setVideo(
                projectPath,
                width: width,
                height: height,
                rateNum: view.rateNum,
                rateDen: view.rateDen
            )
        }
    }

    public func setBackground(_ background: JSONValue) {
        guard let view, !view.timelineId.isEmpty else { return }
        let cmd = Commands.setTimelineBackground(timelineId: view.timelineId, background: background)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func renameProject(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        edit { [api, projectPath] in
            try await api.renameProject(projectPath, name: trimmed)
            return try await api.getProject(projectPath)
        }
    }

    // MARK: - Text, Stickers, Cover, Media, Subtitles

    public func saveText(clipId: String?, content: String, fontSize: Double, color: String, fontWeight: Int? = nil) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let existing = view?.clip(clipId)
        let style = Commands.textStyle(
            content: content,
            fontSize: fontSize,
            color: color,
            base: existing?.text,
            fontWeight: fontWeight
        )
        if let existing {
            if existing.caption,
               let track = view?.tracks.first(where: { $0.id == existing.trackId }),
               var laneLook = track.captions {
                var laneStyle = laneLook.optObject("style") ?? .object([:])
                laneStyle["fontSize"] = .number(fontSize)
                laneStyle["color"] = .string(color)
                if let fontWeight { laneStyle["fontWeight"] = .int(Int64(fontWeight)) }
                laneLook["style"] = laneStyle
                let batch = Commands.batch([
                    Commands.updateClip(clipId: existing.id, patch: ["text": style]),
                    Commands.setCaptionLook(trackId: track.id, look: laneLook)
                ])
                edit { [api, projectPath] in try await api.apply(projectPath, command: batch) }
            } else {
                let cmd = Commands.updateClip(clipId: existing.id, patch: ["text": style])
                edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
            }
        } else {
            let at = position
            let cmd = Commands.addTextClip(start: at, style: style)
            edit(selectCreated: true) { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
        }
    }

    public func setCoverFrame() {
        let cmd = Commands.setCover(.object(["kind": .string("frame"), "time": .number(position)]))
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setCoverPicture(_ url: URL) {
        let cmd = Commands.setCover(.object(["kind": .string("picture"), "path": .string(url.path)]))
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func resetCover() {
        let cmd = Commands.setCover(nil)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func addSticker(_ card: ShapeCard, name: String) {
        let at = position
        let cmd = Commands.addShapeClip(start: at, style: card.style, name: name)
        edit(selectCreated: true) { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func importFiles(_ urls: [URL], audio: Bool) {
        guard !urls.isEmpty else { return }
        let startAt = audio ? position : (view?.pictureEnd ?? 0.0)
        edit(selectCreated: true) { [api, projectPath] in
            var ids: [String] = []
            var latest: ProjectView? = nil
            for url in urls {
                let v = try await api.importMedia(projectPath, file: url.path)
                latest = v
                if let item = v.media.first(where: { $0.path == url.path }) ?? v.media.last {
                    ids.append(item.id)
                }
            }
            guard !ids.isEmpty else {
                if let latest { return latest }
                return try await api.getProject(projectPath)
            }
            let cmd = Commands.addClipsInSequence(mediaIds: ids, start: startAt)
            return try await api.apply(projectPath, command: cmd)
        }
    }

    public func importOverlay(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let at = position
        edit(selectCreated: true) { [api, projectPath] in
            var latest: ProjectView? = nil
            for url in urls {
                let v1 = try await api.importMedia(projectPath, file: url.path)
                guard let media = v1.media.first(where: { $0.path == url.path }) ?? v1.media.last else { continue }
                let v2 = try await api.apply(projectPath, command: Commands.addTrack(bottom: false))
                guard let trackId = v2.createdId ?? v2.tracks.last?.id else { continue }
                latest = try await api.apply(
                    projectPath,
                    command: Commands.addClip(mediaId: media.id, trackId: trackId, start: at, ripple: false)
                )
            }
            if let latest { return latest }
            return try await api.getProject(projectPath)
        }
    }

    public func placeSound(filePath: String, at: Double) {
        edit(selectCreated: true) { [api, projectPath] in
            let v1 = try await api.importMedia(projectPath, file: filePath)
            guard let media = v1.media.first(where: { $0.path == filePath }) ?? v1.media.last else {
                return v1
            }
            return try await api.apply(
                projectPath,
                command: Commands.addClipsInSequence(mediaIds: [media.id], start: at)
            )
        }
    }

    public func importSubtitles(_ url: URL) {
        edit { [api, projectPath] in
            defer { try? FileManager.default.removeItem(at: url) }
            return try await api.captionsImport(path: projectPath, file: url.path, placement: "bottom", size: "medium")
        }
    }

    // MARK: - Packages, Effects, Filters, Transitions

    public func applyPackage(_ pkg: PackageInfo) {
        if pkg.kind == "transition" {
            if let clip = selectedClip, clip.kind == .transition {
                let batch = Commands.batch([
                    Commands.removeClips(clipIds: [clip.id], ripple: false),
                    Commands.addTransitionClip(
                        transitionId: pkg.id,
                        name: pkg.name,
                        start: clip.start,
                        duration: clip.duration,
                        trackId: clip.trackId
                    )
                ])
                edit(selectCreated: true) { [api, projectPath] in try await api.apply(projectPath, command: batch) }
            } else {
                let anchor = selectedClip?.start ?? position
                let start = max(0.0, anchor - 0.5)
                let cmd = Commands.addTransitionClip(
                    transitionId: pkg.id,
                    name: pkg.name,
                    start: start,
                    duration: 1.0,
                    trackId: nil
                )
                edit(selectCreated: true) { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
            }
            return
        }

        guard let clip = selectedClip else {
            toast("Select a clip first.")
            return
        }
        let field = pkg.kind == "audio" ? "filters" : "videoEffects"
        let current = (field == "filters" ? clip.filters : clip.videoEffects).map(\.raw)
        let nextChain = current + [AppliedEffect.fresh(pkg.id)]
        let cmd = Commands.setChain(clipId: clip.id, field: field, chain: nextChain)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func setLinkLive(clipId: String, field: String, index: Int, linkJSON: JSONValue) {
        guard let clip = view?.clip(clipId), clip.kind != .transition else { return }
        var chain = (field == "filters" ? clip.filters : clip.videoEffects).map(\.raw)
        guard chain.indices.contains(index) else { return }
        chain[index] = linkJSON
        liveChainPending = (clipId, field, chain)
        guard !liveChainRunning else { return }
        liveChainRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.liveChainRunning = false }
            while let next = self.liveChainPending {
                self.liveChainPending = nil
                let cmd = Commands.setChain(clipId: next.clipId, field: next.field, chain: next.chain)
                if let updated = try? await self.api.apply(self.projectPath, command: cmd) {
                    try? self.preview?.refresh()
                    self.applyView(updated)
                    self.saveSoon()
                }
            }
        }
    }

    public func removeLink(clipId: String, field: String, index: Int) {
        guard let clip = view?.clip(clipId) else { return }
        var chain = (field == "filters" ? clip.filters : clip.videoEffects).map(\.raw)
        guard chain.indices.contains(index) else { return }
        chain.remove(at: index)
        let cmd = Commands.setChain(clipId: clipId, field: field, chain: chain)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    public func removeShelfLinks(clipId: String, shelf: Shelf) {
        guard let clip = view?.clip(clipId) else { return }
        let kinds = Set(shelf.kinds(for: clip))
        let pkgById = Dictionary(uniqueKeysWithValues: packages.map { ($0.id, $0) })

        var cmds: [JSONValue] = []
        if kinds.contains("audio") {
            let kept = clip.filters.filter { eff in
                let k = pkgById[eff.id]?.kind ?? "audio"
                return !kinds.contains(k)
            }.map(\.raw)
            if kept.count != clip.filters.count {
                cmds.append(Commands.setChain(clipId: clipId, field: "filters", chain: kept))
            }
        }
        if kinds.contains("effect") || kinds.contains("filter") {
            let kept = clip.videoEffects.filter { eff in
                let k = pkgById[eff.id]?.kind ?? "effect"
                return !kinds.contains(k)
            }.map(\.raw)
            if kept.count != clip.videoEffects.count {
                cmds.append(Commands.setChain(clipId: clipId, field: "videoEffects", chain: kept))
            }
        }
        guard !cmds.isEmpty else { return }
        let cmd = cmds.count == 1 ? cmds[0] : Commands.batch(cmds)
        edit { [api, projectPath] in try await api.apply(projectPath, command: cmd) }
    }

    // MARK: - Export

    public func startExport(_ choice: ExportChoice) {
        guard let view else { return }
        pause()
        let path = projectPath
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.api.saveProject(path)
            self.exports.start(
                path: path,
                title: view.name,
                width: view.width,
                height: view.height,
                choice: choice
            )
        }
    }
}

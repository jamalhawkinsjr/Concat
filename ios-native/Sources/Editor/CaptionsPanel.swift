// SPDX-License-Identifier: AGPL-3.0-or-later

import Combine
import SwiftUI
import UIKit

public enum CaptionsStep: Equatable {
    case setup
    case hearing
    case review
}

@MainActor
public final class CaptionsViewModel: ObservableObject {
    @Published public var step: CaptionsStep = .setup
    @Published public var clipId: String? = nil
    @Published public var modelId: String? = nil
    @Published public var language: String? = nil
    @Published public var layoutKey: String = "style"
    @Published public var styleId: String = "concat.classic"
    @Published public private(set) var styles: [CaptionStyleCard] = []
    @Published public private(set) var stage: String = "Listening"
    @Published public private(set) var fraction: Double = 0.0
    @Published public var segments: [CaptionSegment] = []
    @Published public var error: String? = nil

    private let api: ConcatApi
    private let projectPath: String
    private var tracker: JobTracker!
    private var eventCancellable: AnyCancellable?
    private var stylesLoaded = false

    public init(api: ConcatApi, projectPath: String) {
        self.api = api
        self.projectPath = projectPath
        self.tracker = JobTracker(prefix: "captions") { [weak self] event in
            self?.handleEvent(event)
        }
        self.eventCancellable = api.rawEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.tracker.offer(event)
            }
    }

    public func prepare(view: ProjectView?, preferredClip: String?, models: ModelStore) {
        models.refresh()
        let soundClips = (view?.clips ?? []).filter { $0.kind.hasSound }
        if let pref = preferredClip, soundClips.contains(where: { $0.id == pref }) {
            clipId = pref
        } else if clipId == nil || !soundClips.contains(where: { $0.id == clipId }) {
            clipId = soundClips.first?.id
        }
        if modelId == nil || !models.info.transcribers.contains(where: { $0.id == modelId && $0.downloaded }) {
            modelId = models.info.transcribers.first(where: \.downloaded)?.id
        }
        if !stylesLoaded {
            stylesLoaded = true
            let lang = Locale.current.language.languageCode?.identifier ?? "en"
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let list = try? await self.api.captionStyles(language: lang), !list.isEmpty {
                    self.styles = list
                    if !list.contains(where: { $0.id == self.styleId }) {
                        self.styleId = list.first?.id ?? "concat.classic"
                    }
                }
            }
        }
    }

    public func startTranscribe(models: ModelStore) {
        guard let clipId, let modelId else { return }
        let selectedModel = models.info.transcribers.first { $0.id == modelId }
        let lang = (selectedModel?.englishOnly == true) ? nil : language
        error = nil
        stage = "Transcribing"
        fraction = 0.0
        step = .hearing
        tracker.expect()

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let job = try await self.api.captionsTranscribe(
                    path: self.projectPath,
                    clipId: clipId,
                    model: modelId,
                    language: lang
                )
                self.tracker.start(job)
            } catch {
                self.tracker.stop()
                self.error = error.localizedDescription
                self.step = .setup
            }
        }
    }

    public func cancelTranscribe() {
        guard let job = tracker.job else {
            step = .setup
            return
        }
        Task {
            try? await api.captionsCancel(job: job)
        }
    }

    public func discardReview() {
        segments = []
        step = .setup
    }

    public func captionLayoutJSON() -> JSONValue? {
        switch layoutKey {
        case "short":
            return .object(["charsPerLine": .int(32), "linesPerScreen": .int(1), "wordsPerLine": .int(0)])
        case "twoLines":
            return .object(["charsPerLine": .int(42), "linesPerScreen": .int(2), "wordsPerLine": .int(0)])
        case "oneWord":
            return .object(["charsPerLine": .int(32), "linesPerScreen": .int(1), "wordsPerLine": .int(1)])
        default:
            return nil
        }
    }

    public func place(editor: EditorViewModel, onDone: @escaping () -> Void) {
        guard let clipId else { return }
        let kept = segments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !kept.isEmpty else { return }
        let style = styleId
        let layout = captionLayoutJSON()
        editor.edit { [api, projectPath] in
            try await api.captionsPlace(
                path: projectPath,
                clipId: clipId,
                segments: kept,
                placement: "bottom",
                size: "medium",
                style: style,
                layout: layout
            )
        }
        segments = []
        step = .setup
        onDone()
    }

    private func handleEvent(_ event: JSONValue) {
        switch event.optString("event") {
        case "captions.progress":
            stage = event.optNonBlankString("stage") ?? "Transcribing"
            fraction = min(max(event.optDouble("fraction", 0.0), 0.0), 1.0)
        case "captions.done":
            tracker.stop()
            let segs = event.optArray("segments").map(CaptionSegment.from)
            if segs.isEmpty {
                error = "Nothing was said in that clip."
                step = .setup
            } else {
                segments = segs
                step = .review
            }
        case "captions.failed":
            tracker.stop()
            if !event.wasCancelled {
                error = event.errorMessage(fallback: "Transcription failed.")
            }
            step = .setup
        default:
            break
        }
    }
}

public struct CaptionsPanel: View {
    @ObservedObject public var captions: CaptionsViewModel
    @ObservedObject public var editor: EditorViewModel
    @ObservedObject public var models: ModelStore
    public let onImportSrt: () -> Void
    public let onClose: () -> Void

    private let languages: [(code: String?, label: String)] = [
        (nil, "Auto"), ("en", "English"), ("es", "Spanish"), ("fr", "French"),
        ("de", "German"), ("pt", "Portuguese"), ("it", "Italian"), ("nl", "Dutch"),
        ("ar", "Arabic"), ("hi", "Hindi"), ("ur", "Urdu"), ("tr", "Turkish"),
        ("ru", "Russian"), ("ja", "Japanese"), ("ko", "Korean"), ("zh", "Chinese")
    ]

    private let layouts: [(key: String, label: String)] = [
        ("style", "As the style"),
        ("short", "Short line"),
        ("twoLines", "Two lines"),
        ("oneWord", "One word")
    ]

    public var body: some View {
        ToolPanel(title: "Auto captions", onClose: onClose) {
            switch captions.step {
            case .setup:
                setupBody
            case .hearing:
                hearingBody
            case .review:
                reviewBody
            }
        }
        .onAppear {
            captions.prepare(view: editor.view, preferredClip: editor.selected, models: models)
        }
        .onChange(of: models.info) { _ in
            captions.prepare(view: editor.view, preferredClip: editor.selected, models: models)
        }
    }

    @ViewBuilder
    private var setupBody: some View {
        if let err = captions.error {
            Text(err)
                .font(ConcatType.label)
                .foregroundColor(ConcatColors.warn)
        }

        let soundClips = (editor.view?.clips ?? []).filter { $0.kind.hasSound }
        let fps = editor.view?.fps ?? 30.0

        PanelLabel("Clip")
        if soundClips.isEmpty {
            Text("Add a video or a sound with speech in it first.")
                .font(ConcatType.label)
                .foregroundColor(ConcatColors.fgMuted)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(soundClips) { clip in
                        let shortName = String(clip.name.prefix(18))
                        ChoiceChip(
                            text: "\(shortName) at \(timecode(clip.start, fps: fps))",
                            selected: captions.clipId == clip.id
                        ) {
                            captions.clipId = clip.id
                        }
                    }
                }
            }
        }

        PanelLabel("Speech model")
        ModelPickerView(
            models: models.info.transcribers,
            selectedId: captions.modelId,
            downloads: models.downloads,
            onSelect: { captions.modelId = $0.id },
            onDownload: { models.download($0) }
        )

        let selectedModel = models.info.transcribers.first { $0.id == captions.modelId }
        if selectedModel?.englishOnly != true {
            PanelLabel("Language")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(languages, id: \.label) { item in
                        ChoiceChip(text: item.label, selected: captions.language == item.code) {
                            captions.language = item.code
                        }
                    }
                }
            }
        }

        if !captions.styles.isEmpty {
            PanelLabel("Style")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(captions.styles) { card in
                        CaptionStyleCardView(card: card, selected: captions.styleId == card.id) {
                            captions.styleId = card.id
                        }
                    }
                }
            }
        }

        PanelLabel("Words on screen")
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(layouts, id: \.key) { item in
                    ChoiceChip(text: item.label, selected: captions.layoutKey == item.key) {
                        captions.layoutKey = item.key
                    }
                }
            }
        }

        HStack(spacing: 10) {
            let canStart = captions.clipId != nil && (selectedModel?.downloaded == true)
            AccentButton(text: "Transcribe", enabled: canStart) {
                captions.startTranscribe(models: models)
            }
            GhostButton(text: "Import SRT…", action: onImportSrt)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var hearingBody: some View {
        JobProgressView(stage: captions.stage, fraction: captions.fraction)
        PanelLabel("It carries on if you close this panel.")
        GhostButton(text: "Cancel") {
            captions.cancelTranscribe()
        }
    }

    @ViewBuilder
    private var reviewBody: some View {
        let fps = editor.view?.fps ?? 30.0
        let count = captions.segments.count
        PanelLabel(count == 1 ? "1 line heard. Correct it before placing it." : "\(count) lines heard. Correct any before placing them.")

        VStack(spacing: 8) {
            ForEach($captions.segments) { $seg in
                VStack(alignment: .leading, spacing: 4) {
                    Text(timecode(seg.start, fps: fps))
                        .font(ConcatType.timecode)
                        .foregroundColor(ConcatColors.fgMuted)
                    TextField("Caption text", text: $seg.text, axis: .vertical)
                        .lineLimit(1...3)
                        .font(ConcatType.body)
                        .foregroundColor(ConcatColors.fg)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: Radii.sm).fill(ConcatColors.launchField))
                }
            }
        }

        HStack(spacing: 10) {
            GhostButton(text: "Discard") {
                captions.discardReview()
            }
            Spacer()
            let hasAny = captions.segments.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            AccentButton(text: "Place", enabled: hasAny) {
                captions.place(editor: editor, onDone: onClose)
            }
        }
        .padding(.top, 4)
    }
}

private struct CaptionStyleCardView: View {
    let card: CaptionStyleCard
    let selected: Bool
    let action: () -> Void

    @State private var frameIndex: Int = 0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    ConcatColors.launchRaised
                    if let img = currentBaseImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                    } else {
                        Text(card.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: Radii.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: Radii.sm)
                        .stroke(selected ? ConcatColors.accent : ConcatColors.line, lineWidth: selected ? 2 : 1)
                )

                Text(card.name)
                    .font(ConcatType.caption)
                    .foregroundColor(selected ? ConcatColors.accent : ConcatColors.fgMuted)
                    .lineLimit(1)
            }
            .frame(width: 128)
        }
        .buttonStyle(.plain)
        .task(id: selected) {
            guard selected, card.frames.count > 1 else {
                frameIndex = 0
                return
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 520_000_000)
                if !Task.isCancelled {
                    frameIndex = (frameIndex + 1) % card.frames.count
                }
            }
        }
    }

    private var currentBaseImage: UIImage? {
        if selected, card.frames.indices.contains(frameIndex),
           let data = Data(base64Encoded: card.frames[frameIndex].base),
           let img = UIImage(data: data) {
            return img
        }
        if let preview = card.preview,
           let data = Data(base64Encoded: preview),
           let img = UIImage(data: data) {
            return img
        }
        return nil
    }
}

// SPDX-License-Identifier: AGPL-3.0-or-later

import Combine
import SwiftUI

@MainActor
public final class SpeechViewModel: ObservableObject {
    @Published public var text: String = ""
    @Published public var modelId: String? = nil
    @Published public var voiceId: Int? = nil
    @Published public var speed: Double = 1.0
    @Published public private(set) var running: Bool = false
    @Published public private(set) var stage: String = "Speaking"
    @Published public private(set) var fraction: Double = 0.0
    @Published public var error: String? = nil

    private let api: ConcatApi
    private let projectPath: String
    private var tracker: JobTracker!
    private var eventCancellable: AnyCancellable?
    private var targetAt: Double = 0.0
    private var onPlaced: ((String, Double) -> Void)? = nil

    public init(api: ConcatApi, projectPath: String) {
        self.api = api
        self.projectPath = projectPath
        self.tracker = JobTracker(prefix: "speech") { [weak self] event in
            self?.handleEvent(event)
        }
        self.eventCancellable = api.rawEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.tracker.offer(event)
            }
    }

    public func prepare(models: ModelStore) {
        models.refresh()
        if modelId == nil || !models.info.speech.contains(where: { $0.id == modelId && $0.downloaded }) {
            modelId = models.info.speech.first(where: \.downloaded)?.id
        }
        syncVoice(models: models)
    }

    public func syncVoice(models: ModelStore) {
        guard let model = models.info.speech.first(where: { $0.id == modelId }) else { return }
        let matching = models.info.voices.filter { $0.family == model.family }
        if !matching.contains(where: { $0.id == voiceId }) {
            voiceId = matching.first?.id ?? 0
        }
    }

    public func speak(at position: Double, onComplete: @escaping (String, Double) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let modelId else { return }
        error = nil
        running = true
        stage = "Generating speech"
        fraction = 0.0
        targetAt = position
        onPlaced = onComplete
        tracker.expect()

        let voice = voiceId ?? 0
        let rate = speed
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let job = try await self.api.speechSpeak(
                    path: self.projectPath,
                    text: trimmed,
                    model: modelId,
                    voice: voice,
                    speed: rate
                )
                self.tracker.start(job)
            } catch {
                self.tracker.stop()
                self.running = false
                self.error = error.localizedDescription
            }
        }
    }

    public func cancel() {
        guard let job = tracker.job else {
            running = false
            return
        }
        Task {
            try? await api.speechCancel(job: job)
        }
    }

    private func handleEvent(_ event: JSONValue) {
        switch event.optString("event") {
        case "speech.progress":
            stage = event.optNonBlankString("stage") ?? "Generating speech"
            fraction = min(max(event.optDouble("fraction", 0.0), 0.0), 1.0)
        case "speech.done":
            tracker.stop()
            running = false
            let file = event.optString("file")
            if !file.isEmpty {
                text = ""
                onPlaced?(file, targetAt)
            }
        case "speech.failed":
            tracker.stop()
            running = false
            if !event.wasCancelled {
                error = event.errorMessage(fallback: "Speech generation failed.")
            }
        default:
            break
        }
    }
}

public struct SpeechPanel: View {
    @ObservedObject public var speech: SpeechViewModel
    @ObservedObject public var editor: EditorViewModel
    @ObservedObject public var models: ModelStore
    public let onClose: () -> Void

    public var body: some View {
        ToolPanel(title: "Text to speech", onClose: onClose) {
            if let err = speech.error {
                Text(err)
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.warn)
            }

            TextField("What should be said", text: $speech.text, axis: .vertical)
                .lineLimit(3...8)
                .font(ConcatType.body)
                .foregroundColor(ConcatColors.fg)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchField))
                .disabled(speech.running)

            PanelLabel("Model")
            ModelPickerView(
                models: models.info.speech,
                selectedId: speech.modelId,
                downloads: models.downloads,
                onSelect: {
                    speech.modelId = $0.id
                    speech.syncVoice(models: models)
                },
                onDownload: { models.download($0) }
            )

            let selectedModel = models.info.speech.first { $0.id == speech.modelId }
            let voices = selectedModel.map { m in models.info.voices.filter { $0.family == m.family } } ?? []
            if !voices.isEmpty {
                PanelLabel("Voice")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(voices) { v in
                            ChoiceChip(text: formatVoiceName(v.name), selected: speech.voiceId == v.id) {
                                speech.voiceId = v.id
                            }
                        }
                    }
                }
            }

            ValueSlider(
                label: "Speed",
                value: $speech.speed,
                range: 0.5...2.0,
                step: 0.25,
                describe: { String(format: "%.2fx", $0) }
            )

            if speech.running {
                JobProgressView(stage: speech.stage, fraction: speech.fraction)
                GhostButton(text: "Cancel") {
                    speech.cancel()
                }
            } else {
                let ready = !speech.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && (selectedModel?.downloaded == true)
                AccentButton(text: "Speak and place at playhead", enabled: ready) {
                    let at = editor.position
                    speech.speak(at: at) { filePath, placeAt in
                        editor.placeSound(filePath: filePath, at: placeAt)
                    }
                }
            }
        }
        .onAppear { speech.prepare(models: models) }
        .onChange(of: models.info) { _ in speech.prepare(models: models) }
    }

    private func formatVoiceName(_ raw: String) -> String {
        if raw == "system_default" { return "Phone's default" }
        if raw == "chatterbox_clone" { return "The selected clip's voice" }
        let parts = raw.split(separator: "_", maxSplits: 1)
        let base = (parts.count == 2 && parts[0].count <= 3) ? String(parts[1]) : raw
        return base.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import SwiftUI

public enum VoiceoverState: Equatable {
    case idle
    case countIn(seconds: Int)
    case recording(elapsed: Double, level: Double)
}

@MainActor
public final class VoiceoverViewModel: ObservableObject {
    @Published public private(set) var state: VoiceoverState = .idle
    @Published public var error: String? = nil

    private let mediaDir: URL
    private var recorder: AVAudioRecorder? = nil
    private var fileURL: URL? = nil
    private var capturedAt: Double = 0.0
    private var timerTask: Task<Void, Never>? = nil
    private var startedAt: Date = Date()

    public init(mediaDir: URL) {
        self.mediaDir = mediaDir
    }

    public func begin(at playhead: Double, onPause: () -> Void) {
        error = nil
        capturedAt = playhead
        onPause()

        let session = AVAudioSession.sharedInstance()
        session.requestRecordPermission { granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard granted else {
                    self.error = "Microphone permission is required to record voiceover."
                    return
                }
                self.startCountIn()
            }
        }
    }

    private func startCountIn() {
        timerTask?.cancel()
        timerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for n in [3, 2, 1] {
                self.state = .countIn(seconds: n)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            self.startRecording()
        }
    }

    private func startRecording() {
        do {
            try AudioSessionCoordinator.activateRecording()
            try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
            let stamp = Int64(Date().timeIntervalSince1970 * 1000)
            let url = mediaDir.appendingPathComponent("voiceover-\(stamp).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.record() else {
                error = "Could not start microphone recording."
                state = .idle
                return
            }
            recorder = rec
            fileURL = url
            startedAt = Date()
            state = .recording(elapsed: 0.0, level: 0.0)

            timerTask?.cancel()
            timerTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, let rec = self.recorder else { break }
                    rec.updateMeters()
                    let db = rec.averagePower(forChannel: 0)
                    let linear = pow(10.0, Double(db) / 20.0)
                    let level = min(max(linear, 0.0), 1.0)
                    let elapsed = Date().timeIntervalSince(self.startedAt)
                    self.state = .recording(elapsed: elapsed, level: level)
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
        } catch {
            self.error = error.localizedDescription
            self.state = .idle
        }
    }

    public func stopAndPlace(onPlace: (String, Double) -> Void) {
        timerTask?.cancel()
        recorder?.stop()
        recorder = nil
        AudioSessionCoordinator.activatePlayback()
        state = .idle
        if let url = fileURL {
            fileURL = nil
            onPlace(url.path, capturedAt)
        }
    }

    public func discard() {
        timerTask?.cancel()
        recorder?.stop()
        recorder = nil
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
            fileURL = nil
        }
        AudioSessionCoordinator.activatePlayback()
        state = .idle
    }
}

public struct VoiceoverPanel: View {
    @ObservedObject public var voiceover: VoiceoverViewModel
    @ObservedObject public var editor: EditorViewModel
    public let onClose: () -> Void

    public var body: some View {
        ToolPanel(title: "Voiceover", onClose: {
            voiceover.discard()
            onClose()
        }) {
            if let err = voiceover.error {
                Text(err)
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.warn)
            }

            switch voiceover.state {
            case .idle:
                VStack(spacing: 16) {
                    PanelLabel("Records from the microphone and lands at the playhead.")
                    Button {
                        voiceover.begin(at: editor.position, onPause: { editor.pause() })
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color(hex: 0xFF375F))
                                .frame(width: 84, height: 84)
                            Text("Rec")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)

            case .countIn(let seconds):
                VStack(spacing: 16) {
                    Text("\(seconds)")
                        .font(.system(size: 64, weight: .bold))
                        .foregroundColor(ConcatColors.accent)
                    GhostButton(text: "Cancel") {
                        voiceover.discard()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)

            case .recording(let elapsed, let level):
                VStack(spacing: 14) {
                    let mins = Int(elapsed) / 60
                    let secs = elapsed - Double(mins * 60)
                    Text(String(format: "REC %d:%04.1f", mins, secs))
                        .font(.system(size: 20, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: 0xFF375F))

                    GeometryReader { geo in
                        let fill = min(max(sqrt(level), 0), 1)
                        let barColor: Color = fill <= 0.75 ? ConcatColors.green : (fill <= 0.92 ? ConcatColors.meterMid : Color(hex: 0xFF375F))
                        ZStack(alignment: .leading) {
                            Capsule().fill(ConcatColors.raised)
                            Capsule()
                                .fill(barColor)
                                .frame(width: geo.size.width * CGFloat(fill))
                        }
                    }
                    .frame(height: 14)

                    HStack(spacing: 10) {
                        GhostButton(text: "Discard") {
                            voiceover.discard()
                        }
                        Spacer()
                        AccentButton(text: "Stop and place") {
                            voiceover.stopAndPlace { path, at in
                                editor.placeSound(filePath: path, at: at)
                                onClose()
                            }
                        }
                    }
                }
            }
        }
    }
}

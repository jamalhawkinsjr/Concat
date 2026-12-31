// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Combine
import Foundation
import UIKit

public protocol PreviewBridge: AnyObject {
    func attachSurface(layerPointer: UInt64, width: UInt32, height: UInt32) throws -> String
    func detachSurface()
    func refresh() throws
    func play()
    func pause()
    func seek(_ seconds: Double)
    func position() -> Double
    func duration() -> Double
    func isPlaying() -> Bool
    func slower() -> Bool
    func release()
}

public protocol EngineBridge: AnyObject {
    var events: PassthroughSubject<String, Never> { get }
    func call(_ request: String) -> String
    func preview(projectPath: String) throws -> PreviewBridge
}

private final class EventBridge: ApiEvents, @unchecked Sendable {
    private let subject: PassthroughSubject<String, Never>
    init(_ subject: PassthroughSubject<String, Never>) {
        self.subject = subject
    }
    func event(json: String) {
        subject.send(json)
    }
}

private final class IOSKeepAwake: KeepAwake, @unchecked Sendable {
    func stayAwake(on: Bool) {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = on
        }
    }
}

/// System text-to-speech bridge ("Phone voice") using AVSpeechSynthesizer.write
/// so Concat's Read Aloud works offline with Apple's built-in voices.
private final class IOSPhoneVoice: PhoneVoice, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.concat.editor.tts")

    func say(text: String, path: String, rate: Float) -> String? {
        let semaphore = DispatchSemaphore(value: 0)
        var failure: String?

        queue.async {
            let synthesizer = AVSpeechSynthesizer()
            let utterance = AVSpeechUtterance(string: text)
            let defaultRate = AVSpeechUtteranceDefaultSpeechRate
            let scaled = defaultRate * rate
            utterance.rate = min(
                max(scaled, AVSpeechUtteranceMinimumSpeechRate),
                AVSpeechUtteranceMaximumSpeechRate
            )

            let outputURL = URL(fileURLWithPath: path)
            try? FileManager.default.removeItem(at: outputURL)
            var audioFile: AVAudioFile?
            var finished = false

            synthesizer.write(utterance) { buffer in
                guard !finished else { return }
                guard let pcmBuffer = buffer as? AVAudioPCMBuffer else { return }
                if pcmBuffer.frameLength == 0 {
                    finished = true
                    audioFile = nil
                    semaphore.signal()
                    return
                }
                do {
                    if audioFile == nil {
                        var settings = pcmBuffer.format.settings
                        settings[AVLinearPCMIsFloatKey] = false
                        settings[AVLinearPCMBitDepthKey] = 16
                        audioFile = try AVAudioFile(
                            forWriting: outputURL,
                            settings: settings,
                            commonFormat: pcmBuffer.format.commonFormat,
                            interleaved: pcmBuffer.format.isInterleaved
                        )
                    }
                    try audioFile?.write(from: pcmBuffer)
                } catch {
                    failure = error.localizedDescription
                    finished = true
                    audioFile = nil
                    synthesizer.stopSpeaking(at: .immediate)
                    semaphore.signal()
                }
            }

            if semaphore.wait(timeout: .now() + 180) == .timedOut {
                synthesizer.stopSpeaking(at: .immediate)
                failure = "Phone voice timed out"
            }
        }

        // Wait on the engine worker thread until the serialized synthesis finishes.
        let outer = DispatchSemaphore(value: 0)
        queue.async { outer.signal() }
        outer.wait()
        return failure
    }
}

public final class NativePreview: PreviewBridge {
    private let preview: Preview

    init(_ preview: Preview) {
        self.preview = preview
    }

    public func attachSurface(layerPointer: UInt64, width: UInt32, height: UInt32) throws -> String {
        try preview.attachSurface(window: layerPointer, width: width, height: height, mode: "metal")
    }

    public func detachSurface() {
        preview.detachSurface()
    }

    public func refresh() throws {
        try preview.refresh()
    }

    public func play() {
        AudioSessionCoordinator.activatePlayback()
        preview.play()
    }

    public func pause() {
        preview.pause()
    }

    public func seek(_ seconds: Double) {
        preview.seek(seconds: seconds)
    }

    public func position() -> Double {
        preview.position()
    }

    public func duration() -> Double {
        preview.duration()
    }

    public func isPlaying() -> Bool {
        preview.isPlaying()
    }

    public func slower() -> Bool {
        preview.stats().fallbacks > 0
    }

    public func release() {
        preview.detachSurface()
    }
}

public final class NativeEngineBridge: EngineBridge {
    public let events = PassthroughSubject<String, Never>()
    private let api: EditorApi
    private let phoneVoice: IOSPhoneVoice
    private let keepAwake: IOSKeepAwake

    public init(configDir: URL, dataDir: URL) throws {
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)

        initMobileLogging(configDir: configDir.path, dataDir: dataDir.path)
        AudioSessionCoordinator.configureInitial()

        self.api = EditorApi(
            configDir: configDir.path,
            dataDir: dataDir.path,
            events: EventBridge(events)
        )
        self.phoneVoice = IOSPhoneVoice()
        setPhoneVoice(voice: phoneVoice)
        self.keepAwake = IOSKeepAwake()
        setKeepAwake(hook: keepAwake)
    }

    public func call(_ request: String) -> String {
        api.call(request: request)
    }

    public func preview(projectPath: String) throws -> PreviewBridge {
        NativePreview(try api.preview(projectPath: projectPath))
    }
}

public enum AudioSessionCoordinator {
    public static func configureInitial() {
        activatePlayback()
    }

    public static func activatePlayback() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    public static func activateRecording() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetooth]
        )
        try session.setActive(true)
    }
}

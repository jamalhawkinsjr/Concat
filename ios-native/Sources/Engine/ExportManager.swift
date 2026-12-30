// SPDX-License-Identifier: AGPL-3.0-or-later

import Combine
import Foundation
import Photos

public enum ExportQuality: String, CaseIterable, Identifiable, Sendable {
    case smaller = "Smaller"
    case recommended = "Recommended"
    case higher = "Higher"

    public var id: String { rawValue }

    public var crf: Int {
        switch self {
        case .smaller: return 24
        case .recommended: return 20
        case .higher: return 17
        }
    }

    public var preset: String {
        switch self {
        case .smaller: return "veryfast"
        case .recommended: return "medium"
        case .higher: return "slow"
        }
    }

    public var label: String {
        switch self {
        case .smaller: return "Smaller file"
        case .recommended: return "Recommended"
        case .higher: return "Higher quality"
        }
    }
}

public let EXPORT_SIDES: [(Int, String)] = [
    (480, "480p"),
    (720, "720p"),
    (1080, "1080p"),
    (1440, "2K"),
    (2160, "4K")
]

public let EXPORT_RATES: [Int] = [24, 25, 30, 50, 60]

public struct ExportChoice: Equatable, Sendable {
    public var shortSide: Int
    public var fps: Int?
    public var quality: ExportQuality

    public init(shortSide: Int = 1080, fps: Int? = nil, quality: ExportQuality = .recommended) {
        self.shortSide = shortSide
        self.fps = fps
        self.quality = quality
    }

    public func estimateBytes(width: Int, height: Int, timelineFps: Double, duration: Double) -> Int64 {
        guard duration > 0 else { return 0 }
        let (w, h) = ExportManager.sized(width: width, height: height, shortSide: shortSide)
        let rate = Double(fps ?? Int(max(1, timelineFps.rounded())))
        let mbps = 16.0
            * pow(2.0, Double(16 - quality.crf) / 5.0)
            * (Double(w * h) / Double(1920 * 1080))
            * (rate / 30.0)
        let clampedBitrate = min(max(mbps * 1_000_000.0, 500_000.0), 200_000_000.0)
        let videoBits = clampedBitrate * duration
        let audioBits = 192_000.0 * duration
        return Int64((videoBits + audioBits) / 8.0)
    }
}

public enum ExportState: Equatable, Sendable {
    case idle
    case running(job: String, title: String, stage: String, fraction: Double)
    case done(title: String, fileURL: URL, savedToPhotos: Bool, note: String?)
    case failed(title: String, message: String, cancelled: Bool)
}

@MainActor
public final class ExportManager: ObservableObject {
    @Published public private(set) var state: ExportState = .idle
    @Published public var lastChoice: ExportChoice

    private let api: ConcatApi
    private let exportsDir: URL
    private let defaults = UserDefaults.standard
    private var cancellable: AnyCancellable?
    private var early: [String: ApiEvent] = [:]

    private static let kSide = "concat.export.side"
    private static let kFps = "concat.export.fps"
    private static let kQuality = "concat.export.quality"

    public init(api: ConcatApi, exportsDir: URL) {
        self.api = api
        self.exportsDir = exportsDir
        let side = defaults.integer(forKey: Self.kSide)
        let fpsRaw = defaults.integer(forKey: Self.kFps)
        let qualRaw = defaults.string(forKey: Self.kQuality) ?? ExportQuality.recommended.rawValue
        self.lastChoice = ExportChoice(
            shortSide: side > 0 ? side : 1080,
            fps: fpsRaw > 0 ? fpsRaw : nil,
            quality: ExportQuality(rawValue: qualRaw) ?? .recommended
        )

        self.cancellable = api.events
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handleEvent(event)
            }
    }

    public nonisolated static func sized(width: Int, height: Int, shortSide: Int) -> (Int, Int) {
        guard width > 0, height > 0 else { return (1080, 1920) }
        let scale = Double(shortSide) / Double(min(width, height))
        func even(_ v: Double) -> Int {
            max(2, Int(v.rounded()) & ~1)
        }
        return (even(Double(width) * scale), even(Double(height) * scale))
    }

    public func start(path: String, title: String, width: Int, height: Int, choice: ExportChoice) {
        if case .running = state { return }
        saveChoice(choice)
        let (outW, outH) = Self.sized(width: width, height: height, shortSide: choice.shortSide)

        let cleanTitle = sanitizeFileName(title)
        let stamp = Int(Date().timeIntervalSince1970)
        try? FileManager.default.createDirectory(at: exportsDir, withIntermediateDirectories: true)
        let outputURL = exportsDir.appendingPathComponent("\(cleanTitle)-\(stamp).mp4")

        state = .running(job: "", title: title, stage: "Starting", fraction: 0.0)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let job = try await self.api.exportRun(
                    path: path,
                    output: outputURL.path,
                    width: outW,
                    height: outH,
                    crf: choice.quality.crf,
                    preset: choice.quality.preset,
                    fps: choice.fps
                )
                self.state = .running(job: job, title: title, stage: "Starting", fraction: 0.0)
                if let buffered = self.early.removeValue(forKey: job) {
                    self.handleEvent(buffered)
                }
            } catch {
                self.state = .failed(title: title, message: error.localizedDescription, cancelled: false)
            }
        }
    }

    public func cancel() {
        guard case .running(let job, _, _, _) = state, !job.isEmpty else { return }
        Task {
            try? await api.exportCancel(job: job)
        }
    }

    public func dismiss() {
        if case .running = state { return }
        state = .idle
    }

    private func saveChoice(_ choice: ExportChoice) {
        lastChoice = choice
        defaults.set(choice.shortSide, forKey: Self.kSide)
        defaults.set(choice.fps ?? 0, forKey: Self.kFps)
        defaults.set(choice.quality.rawValue, forKey: Self.kQuality)
    }

    private func handleEvent(_ event: ApiEvent) {
        guard case .running(let currentJob, let title, _, _) = state else {
            if early.count > 8 { early.removeAll() }
            early[event.job] = event
            return
        }
        if currentJob.isEmpty {
            if early.count > 8 { early.removeAll() }
            early[event.job] = event
            return
        }
        guard event.job == currentJob else { return }

        switch event {
        case .progress(_, let frame, let total, let stage):
            let frac = total > 0 ? min(max(Double(frame) / Double(total), 0), 1) : 0
            state = .running(job: currentJob, title: title, stage: stage.isEmpty ? "Exporting" : stage, fraction: frac)
        case .analysing(_, let what, let fraction):
            state = .running(job: currentJob, title: title, stage: what.capitalized, fraction: min(max(fraction, 0), 1))
        case .done(_, let output, _, _):
            let url = URL(fileURLWithPath: output)
            saveToPhotoLibrary(url: url, title: title)
        case .failed(_, let code, let message):
            state = .failed(title: title, message: message, cancelled: code == "cancelled")
        }
    }

    private func saveToPhotoLibrary(url: URL, title: String) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor [weak self] in
                    self?.state = .done(
                        title: title,
                        fileURL: url,
                        savedToPhotos: false,
                        note: "Saved in Concat › Exports (Photos access not granted)."
                    )
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { success, error in
                Task { @MainActor [weak self] in
                    if success {
                        self?.state = .done(
                            title: title,
                            fileURL: url,
                            savedToPhotos: true,
                            note: "Saved to Photos and Concat › Exports."
                        )
                    } else {
                        self?.state = .done(
                            title: title,
                            fileURL: url,
                            savedToPhotos: false,
                            note: error?.localizedDescription ?? "Saved in Concat › Exports."
                        )
                    }
                }
            }
        }
    }

    private func sanitizeFileName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _-"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return str.isEmpty ? "Concat" : str
    }
}

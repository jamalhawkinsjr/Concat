// SPDX-License-Identifier: AGPL-3.0-or-later

import Combine
import Foundation

public struct ModelDownload: Equatable, Sendable {
    public let received: Int64
    public let total: Int64
    public let unpacking: Bool

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return min(max(Double(received) / Double(total), 0), 1)
    }
}

@MainActor
public final class ModelStore: ObservableObject {
    @Published public private(set) var info: ModelsInfo = .empty
    @Published public private(set) var loaded: Bool = false
    @Published public private(set) var downloads: [String: ModelDownload] = [:]
    @Published public var error: String?

    private let api: ConcatApi
    private var cancellable: AnyCancellable?

    public init(api: ConcatApi) {
        self.api = api
        self.cancellable = api.rawEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handleEvent(event)
            }
    }

    public func refresh() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                self.info = try await self.api.models()
                self.loaded = true
            } catch {
                self.error = error.localizedDescription
                self.loaded = true
            }
        }
    }

    public func kindOf(_ model: ModelInfo) -> String {
        info.transcribers.contains(where: { $0.id == model.id }) ? "transcriber" : "speech"
    }

    public func download(_ model: ModelInfo) {
        guard downloads[model.id] == nil else { return }
        downloads[model.id] = ModelDownload(received: 0, total: model.sizeBytes, unpacking: false)
        let kind = kindOf(model)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.api.modelsDownload(kind: kind, id: model.id)
            } catch {
                self.downloads.removeValue(forKey: model.id)
                self.error = error.localizedDescription
            }
        }
    }

    public func delete(_ model: ModelInfo) {
        let kind = kindOf(model)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.api.modelsDelete(kind: kind, id: model.id)
                self.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    public func dismissError() {
        error = nil
    }

    private func handleEvent(_ event: JSONValue) {
        let kind = event.optString("event")
        let id = event.optString("id")
        guard !id.isEmpty else { return }
        switch kind {
        case "models.progress":
            downloads[id] = ModelDownload(
                received: event.optInt64("received", 0),
                total: event.optInt64("total", 0),
                unpacking: event.optBool("unpacking", false)
            )
        case "models.done":
            downloads.removeValue(forKey: id)
            refresh()
        case "models.failed":
            downloads.removeValue(forKey: id)
            error = event.errorMessage(fallback: "Model download failed.")
        default:
            break
        }
    }
}

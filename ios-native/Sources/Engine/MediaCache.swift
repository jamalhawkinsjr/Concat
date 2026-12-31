// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import SwiftUI
import UIKit

@MainActor
public final class MediaCache: ObservableObject {
    public struct StripKey: Hashable {
        public let file: String
        public let from: Int
        public let to: Int
        public let count: Int
        public let height: Int

        public var range: RangeKey {
            RangeKey(file: file, from: from, to: to, height: height)
        }
    }

    public struct RangeKey: Hashable {
        public let file: String
        public let from: Int
        public let to: Int
        public let height: Int
    }

    @Published public private(set) var version: Int = 0

    private let api: ConcatApi
    private let strips = NSCache<NSString, UIImage>()
    private let nearest = NSCache<NSString, UIImage>()
    private let peaksCache = NSCache<NSString, PeaksBox>()
    private var pending: Set<String> = []
    private var refused: Set<String> = []
    private var activeJobs = 0
    private let maxConcurrent = 2
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private final class PeaksBox {
        let value: Peaks
        init(_ value: Peaks) { self.value = value }
    }

    private static let buckets = [1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 60]

    public static func bucket(_ wanted: Int) -> Int {
        buckets.first { $0 >= wanted } ?? 60
    }

    public init(api: ConcatApi) {
        self.api = api
        strips.totalCostLimit = 24 * 1024 * 1024
        nearest.totalCostLimit = 6 * 1024 * 1024
        peaksCache.countLimit = 48
    }

    private func acquireGate() async {
        if activeJobs < maxConcurrent {
            activeJobs += 1
            return
        }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    private func releaseGate() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            activeJobs = max(0, activeJobs - 1)
        }
    }

    private func stripKeyString(_ key: StripKey) -> String {
        "\(key.file)|\(key.from)|\(key.to)|\(key.count)|\(key.height)"
    }

    private func rangeKeyString(_ key: RangeKey) -> String {
        "\(key.file)|\(key.from)|\(key.to)|\(key.height)"
    }

    public func strip(file: String, from: Double, to: Double, count: Int, height: Int) -> UIImage? {
        let key = StripKey(
            file: file,
            from: Int((from * 10).rounded()),
            to: Int((to * 10).rounded()),
            count: Self.bucket(count),
            height: height
        )
        let kStr = stripKeyString(key) as NSString
        if let hit = strips.object(forKey: kStr) {
            return hit
        }
        let rStr = rangeKeyString(key.range) as NSString
        let fallback = nearest.object(forKey: rStr)

        let id = "strip:\(kStr)"
        if !pending.contains(id) && !refused.contains(id) {
            pending.insert(id)
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.acquireGate()
                defer {
                    self.pending.remove(id)
                    self.releaseGate()
                }
                do {
                    let data = try await self.api.mediaFilmstrip(
                        file: file,
                        from: from,
                        to: to,
                        count: key.count,
                        height: key.height
                    )
                    if let image = UIImage(data: data) {
                        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
                        self.strips.setObject(image, forKey: kStr, cost: max(1, cost))
                        self.nearest.setObject(image, forKey: rStr, cost: max(1, cost))
                        self.version &+= 1
                    } else {
                        self.refused.insert(id)
                    }
                } catch {
                    self.refused.insert(id)
                }
            }
        }
        return fallback
    }

    public func peaks(projectPath: String?, file: String) -> Peaks? {
        let key = file as NSString
        if let hit = peaksCache.object(forKey: key) {
            return hit.value
        }
        let id = "peaks:\(file)"
        if !pending.contains(id) && !refused.contains(id) {
            pending.insert(id)
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.acquireGate()
                defer {
                    self.pending.remove(id)
                    self.releaseGate()
                }
                do {
                    let result = try await self.api.mediaPeaks(projectPath: projectPath, file: file, perSecond: 20)
                    self.peaksCache.setObject(PeaksBox(result), forKey: key)
                    self.version &+= 1
                } catch {
                    self.refused.insert(id)
                }
            }
        }
        return nil
    }
}

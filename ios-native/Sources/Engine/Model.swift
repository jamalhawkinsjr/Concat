// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct ProjectInfo: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let width: Int
    public let height: Int
    public let rateNum: Int64
    public let rateDen: Int64
    public let openedAt: Int64

    public static func from(_ json: JSONValue) -> ProjectInfo {
        ProjectInfo(
            path: json.optString("path"),
            name: json.optString("name"),
            width: json.optInt("width", 1080),
            height: json.optInt("height", 1920),
            rateNum: json.optInt64("rateNum", 30),
            rateDen: max(1, json.optInt64("rateDen", 1)),
            openedAt: json.optInt64("openedAt", 0)
        )
    }
}

public enum ClipKind: String, Equatable, Hashable, Sendable {
    case video = "video"
    case audio = "audio"
    case image = "image"
    case text = "text"
    case shape = "shape"
    case layer = "layer"
    case soundLayer = "soundLayer"
    case transition = "transition"
    case other = "other"

    public static func parse(_ raw: String) -> ClipKind {
        ClipKind(rawValue: raw) ?? .other
    }

    public var hasSound: Bool {
        self == .video || self == .audio
    }

    public var isPicture: Bool {
        self == .video || self == .image
    }

    public var placeable: Bool {
        switch self {
        case .text, .shape, .image, .video, .other: return true
        default: return false
        }
    }
}

public struct AppliedEffect: Equatable, Sendable {
    public let id: String
    public let params: [String: Double]
    public let enabled: Bool
    public let raw: JSONValue

    public static func from(_ json: JSONValue) -> AppliedEffect {
        var map: [String: Double] = [:]
        if let p = json.optObject("params")?.objectValue {
            for (k, v) in p {
                if let d = v.doubleValue { map[k] = d }
            }
        }
        return AppliedEffect(
            id: json.optString("id"),
            params: map,
            enabled: json.optBool("enabled", true),
            raw: json
        )
    }

    public func withParam(_ key: String, _ value: Double) -> JSONValue {
        var copy = raw
        var paramsObj = copy.optObject("params") ?? .object([:])
        paramsObj[key] = .number(value)
        copy["params"] = paramsObj
        return copy
    }

    public func withEnabled(_ on: Bool) -> JSONValue {
        var copy = raw
        copy["enabled"] = .bool(on)
        return copy
    }

    public static func fresh(_ id: String) -> JSONValue {
        .object([
            "id": .string(id),
            "params": .object([:]),
            "enabled": .bool(true)
        ])
    }
}

public struct MediaItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let path: String
    public let name: String
    public let kind: String
    public let duration: Double?
    public let width: Int
    public let height: Int
    public let placeholder: Bool

    public static func from(_ json: JSONValue) -> MediaItem {
        let dur: Double? = (json["duration"] == nil || json["duration"]!.isNull) ? nil : json["duration"]?.doubleValue
        return MediaItem(
            id: json.optString("id"),
            path: json.optString("path"),
            name: json.optString("name"),
            kind: json.optString("kind"),
            duration: dur,
            width: json.optInt("width", 0),
            height: json.optInt("height", 0),
            placeholder: json.optBool("placeholder", false)
        )
    }
}

public struct Track: Identifiable, Equatable, Sendable {
    public let id: String
    public let visible: Bool
    public let muted: Bool
    public let captions: JSONValue?

    public static func from(_ json: JSONValue) -> Track {
        Track(
            id: json.optString("id"),
            visible: json.optBool("visible", true),
            muted: json.optBool("muted", false),
            captions: json.optObject("captions")
        )
    }
}

public struct Clip: Identifiable, Equatable, Sendable {
    public let id: String
    public let trackId: String
    public let mediaId: String
    public let name: String
    public let kind: ClipKind
    public let start: Double
    public let duration: Double
    public let sourceStart: Double
    public let volume: Double
    public let speed: Double
    public let text: JSONValue?
    public let caption: Bool
    public let videoEffects: [AppliedEffect]
    public let filters: [AppliedEffect]
    public let scale: Double
    public let offsetX: Double
    public let offsetY: Double
    public let rotation: Double
    public let opacity: Double
    public let muted: Bool
    public let flipH: Bool
    public let fadeIn: Double
    public let fadeOut: Double
    public let keys: [String: [Double]]
    public let crop: JSONValue?
    public let masks: [JSONValue]
    public let motion: JSONValue?

    public var end: Double { start + duration }

    public func keyedAt(_ at: Double, tolerance: Double) -> Bool {
        keys.values.contains { times in
            times.contains { abs($0 - at) <= tolerance }
        }
    }

    public static func from(_ json: JSONValue) -> Clip {
        var keyMap: [String: [Double]] = [:]
        for entry in json.optArray("keys") {
            let prop = entry.optString("property")
            if !prop.isEmpty, let at = entry["at"]?.doubleValue, !at.isNaN {
                keyMap[prop, default: []].append(at)
            }
        }
        return Clip(
            id: json.optString("id"),
            trackId: json.optString("trackId"),
            mediaId: json.optString("mediaId"),
            name: json.optString("name"),
            kind: ClipKind.parse(json.optString("kind")),
            start: json.optDouble("start", 0.0),
            duration: json.optDouble("duration", 0.0),
            sourceStart: json.optDouble("sourceStart", 0.0),
            volume: json.optDouble("volume", 1.0),
            speed: json.optDouble("speed", 1.0),
            text: json.optObject("text"),
            caption: json.optBool("caption", false),
            videoEffects: json.optArray("videoEffects").map(AppliedEffect.from),
            filters: json.optArray("filters").map(AppliedEffect.from),
            scale: json.optDouble("scale", 1.0),
            offsetX: json.optDouble("offsetX", 0.0),
            offsetY: json.optDouble("offsetY", 0.0),
            rotation: json.optDouble("rotation", 0.0),
            opacity: json.optDouble("opacity", 1.0),
            muted: json.optBool("muted", false),
            flipH: json.optBool("flipH", false),
            fadeIn: json.optDouble("fadeIn", 0.0),
            fadeOut: json.optDouble("fadeOut", 0.0),
            keys: keyMap,
            crop: json.optObject("crop"),
            masks: json.optArray("masks"),
            motion: json.optObject("motion")
        )
    }
}

public struct ProjectView: Equatable, Sendable {
    public let name: String
    public let width: Int
    public let height: Int
    public let rateNum: Int64
    public let rateDen: Int64
    public let canUndo: Bool
    public let canRedo: Bool
    public let media: [MediaItem]
    public let tracks: [Track]
    public let clips: [Clip]
    public let createdId: String?
    public let timelineId: String
    public let cover: JSONValue?

    public var fps: Double {
        Double(rateNum) / Double(max(1, rateDen))
    }

    public var duration: Double {
        clips.map(\.end).max() ?? 0.0
    }

    public var pictureEnd: Double {
        clips.filter { $0.kind == .video || $0.kind == .image }.map(\.end).max() ?? 0.0
    }

    public var mainTrackIndex: Int {
        if let idx = tracks.firstIndex(where: { track in
            clips.contains { $0.trackId == track.id && ($0.kind == .video || $0.kind == .image) }
        }) {
            return idx
        }
        return 0
    }

    public var mainTrackId: String? {
        guard tracks.indices.contains(mainTrackIndex) else { return tracks.first?.id }
        return tracks[mainTrackIndex].id
    }

    public func clip(_ id: String?) -> Clip? {
        guard let id else { return nil }
        return clips.first { $0.id == id }
    }

    public func mediaOf(_ clip: Clip) -> MediaItem? {
        media.first { $0.id == clip.mediaId }
    }

    public static func from(_ json: JSONValue) -> ProjectView {
        let project = json.optObject("project") ?? .object([:])
        let settings = json.optObject("settings") ?? .object([:])
        let timelines = project.optArray("timelines")
        let activeId = project.optString("activeTimelineId")
        let timeline = timelines.first { $0.optString("id") == activeId } ?? timelines.first ?? .object([:])
        let video = timeline.optObject("video") ?? settings

        let width = video.optInt("width", settings.optInt("width", 1080))
        let height = video.optInt("height", settings.optInt("height", 1920))
        let rateNum = video.optInt64("rateNum", settings.optInt64("rateNum", 30))
        let rateDen = max(1, video.optInt64("rateDen", settings.optInt64("rateDen", 1)))

        let clips = timeline.optArray("clips")
            .map(Clip.from)
            .sorted { $0.start < $1.start }

        return ProjectView(
            name: settings.optString("name"),
            width: width > 0 ? width : 1080,
            height: height > 0 ? height : 1920,
            rateNum: rateNum > 0 ? rateNum : 30,
            rateDen: rateDen,
            canUndo: json.optBool("canUndo", false),
            canRedo: json.optBool("canRedo", false),
            media: project.optArray("media").map(MediaItem.from),
            tracks: timeline.optArray("tracks").map(Track.from),
            clips: clips,
            createdId: json.optNonBlankString("createdId"),
            timelineId: timeline.optString("id"),
            cover: project.optObject("cover")
        )
    }
}

public enum ApiEvent: Sendable {
    case progress(job: String, frame: Int64, total: Int64, stage: String)
    case analysing(job: String, what: String, fraction: Double)
    case done(job: String, output: String, width: Int, height: Int)
    case failed(job: String, code: String, message: String)

    public var job: String {
        switch self {
        case .progress(let job, _, _, _): return job
        case .analysing(let job, _, _): return job
        case .done(let job, _, _, _): return job
        case .failed(let job, _, _): return job
        }
    }

    public static func parse(_ text: String) -> ApiEvent? {
        guard let json = try? JSONValue.parse(text) else { return nil }
        let job = json.optString("job")
        switch json.optString("event") {
        case "export.progress":
            return .progress(
                job: job,
                frame: json.optInt64("frame", 0),
                total: json.optInt64("total", 0),
                stage: json.optString("stage")
            )
        case "cutout.progress":
            return .analysing(job: job, what: "cutout", fraction: json.optDouble("fraction", 0.0))
        case "stabilize.progress":
            return .analysing(job: job, what: "stabilize", fraction: json.optDouble("fraction", 0.0))
        case "export.done":
            return .done(
                job: job,
                output: json.optString("output"),
                width: json.optInt("width", 0),
                height: json.optInt("height", 0)
            )
        case "export.failed":
            let err = json.optObject("error")
            return .failed(
                job: job,
                code: err?.optString("code", "failed") ?? "failed",
                message: err?.optString("message", "Export failed") ?? "Export failed"
            )
        default:
            return nil
        }
    }
}

public struct ModelInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let blurb: String
    public let family: String
    public let englishOnly: Bool
    public let sizeBytes: Int64
    public let downloaded: Bool

    public static func from(_ json: JSONValue) -> ModelInfo {
        let id = json.optString("id")
        let label = json.optNonBlankString("label") ?? id
        return ModelInfo(
            id: id,
            label: label,
            blurb: json.optString("blurb"),
            family: json.optString("family"),
            englishOnly: json.optBool("englishOnly", false),
            sizeBytes: json.optInt64("sizeBytes", 0),
            downloaded: json.optBool("downloaded", false)
        )
    }
}

public struct VoiceItem: Identifiable, Equatable, Sendable {
    public let id: Int
    public let name: String
    public let family: String

    public static func from(_ json: JSONValue) -> VoiceItem {
        VoiceItem(
            id: json.optInt("id", 0),
            name: json.optString("name"),
            family: json.optString("family")
        )
    }
}

public struct ModelsInfo: Equatable, Sendable {
    public static let empty = ModelsInfo(transcribers: [], speech: [], voices: [])
    public let transcribers: [ModelInfo]
    public let speech: [ModelInfo]
    public let voices: [VoiceItem]

    public static func from(_ json: JSONValue) -> ModelsInfo {
        ModelsInfo(
            transcribers: json.optArray("transcribers").map(ModelInfo.from),
            speech: json.optArray("speech").map(ModelInfo.from),
            voices: json.optArray("voices").map(VoiceItem.from)
        )
    }
}

public struct ParamInfo: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let key: String
    public let label: String
    public let type: String
    public let min: Double
    public let max: Double
    public let defaultValue: Double
    public let step: Double
    public let unit: String
    public let values: [Double]
    public let labels: [String]

    public var sliderable: Bool {
        type == "float" || type == "int" || type == "bool" || type == "enum"
    }

    public static func from(_ json: JSONValue) -> ParamInfo {
        let key = json.optString("key")
        return ParamInfo(
            key: key,
            label: json.optNonBlankString("label") ?? key,
            type: json.optString("type", "float"),
            min: json.optDouble("min", 0.0),
            max: json.optDouble("max", 1.0),
            defaultValue: json.optDouble("default", 0.0),
            step: json.optDouble("step", 0.0),
            unit: json.optString("unit"),
            values: json.optArray("values").compactMap(\.doubleValue),
            labels: json.optArray("labels").compactMap(\.stringValue)
        )
    }
}

public struct PackageInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: String
    public let category: String
    public let description: String
    public let intensity: String?
    public let params: [ParamInfo]

    public static func from(_ json: JSONValue) -> PackageInfo {
        let id = json.optString("id")
        return PackageInfo(
            id: id,
            name: json.optNonBlankString("name") ?? id,
            kind: json.optString("kind"),
            category: json.optNonBlankString("category") ?? "Other",
            description: json.optString("description"),
            intensity: json.optNonBlankString("intensity"),
            params: json.optArray("params").map(ParamInfo.from)
        )
    }
}

public struct CaptionSegment: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let start: Double
    public let end: Double
    public var text: String
    public let words: [JSONValue]?

    public init(id: UUID = UUID(), start: Double, end: Double, text: String, words: [JSONValue]? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.words = words
    }

    public static func from(_ json: JSONValue) -> CaptionSegment {
        let w = json["words"]?.arrayValue
        return CaptionSegment(
            start: json.optDouble("start", 0.0),
            end: json.optDouble("end", 0.0),
            text: json.optString("text"),
            words: (w?.isEmpty ?? true) ? nil : w
        )
    }

    public func toJSON() -> JSONValue {
        var obj: [String: JSONValue] = [
            "start": .number(start),
            "end": .number(end),
            "text": .string(text)
        ]
        if let words, !words.isEmpty {
            obj["words"] = .array(words)
        }
        return .object(obj)
    }
}

public struct CaptionCardFrame: Equatable, Sendable {
    public let base: String
    public let word: String?
    public let focus: [Float]?

    public static func from(_ json: JSONValue) -> CaptionCardFrame {
        let focusArr = json["focus"]?.arrayValue?.compactMap { $0.doubleValue.map(Float.init) }
        return CaptionCardFrame(
            base: json.optString("base"),
            word: json.optNonBlankString("word"),
            focus: (focusArr?.count == 4) ? focusArr : nil
        )
    }
}

public struct CaptionStyleCard: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let nameKey: String?
    public let preview: String?
    public let frames: [CaptionCardFrame]
    public let motion: String?
    public let motionSeconds: Double

    public static func from(_ json: JSONValue) -> CaptionStyleCard {
        CaptionStyleCard(
            id: json.optString("id"),
            name: json.optString("name"),
            nameKey: json.optNonBlankString("nameKey"),
            preview: json.optNonBlankString("preview"),
            frames: json.optArray("frames").map(CaptionCardFrame.from),
            motion: json.optNonBlankString("motion"),
            motionSeconds: json.optDouble("motionSeconds", 0.0)
        )
    }
}

public struct TemplateSlot: Identifiable, Equatable, Sendable {
    public var id: String { mediaId }
    public let mediaId: String
    public let name: String
    public let kind: String
    public let seconds: Double

    public static func from(_ json: JSONValue) -> TemplateSlot {
        TemplateSlot(
            mediaId: json.optString("mediaId"),
            name: json.optString("name"),
            kind: json.optString("kind"),
            seconds: json.optDouble("seconds", 0.0)
        )
    }
}

public struct TemplateCard: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let width: Int
    public let height: Int
    public let slots: [TemplateSlot]
    public let poster: String?

    public static func from(_ json: JSONValue) -> TemplateCard {
        let path = json.optString("path")
        let hasPoster = json.optBool("hasPoster", false)
        return TemplateCard(
            path: path,
            name: json.optString("name"),
            width: json.optInt("width", 1080),
            height: json.optInt("height", 1920),
            slots: json.optArray("slots").map(TemplateSlot.from),
            poster: hasPoster ? (path as NSString).appendingPathComponent("poster.jpg") : nil
        )
    }
}

public struct VersionInfo: Equatable, Sendable {
    public let apiVersion: String
    public let concat: String
    public let capabilities: [String]

    public static func from(_ json: JSONValue) -> VersionInfo {
        VersionInfo(
            apiVersion: json.optString("apiVersion", "?"),
            concat: json.optString("concat", "?"),
            capabilities: json.optArray("capabilities").compactMap(\.stringValue)
        )
    }
}

public struct ClipBounds: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let offsetX: Double
    public let offsetY: Double

    public static func from(_ json: JSONValue) -> ClipBounds {
        ClipBounds(
            width: json.optDouble("width", 0.0),
            height: json.optDouble("height", 0.0),
            offsetX: json.optDouble("offsetX", 0.0),
            offsetY: json.optDouble("offsetY", 0.0)
        )
    }
}

public struct ShapeCard: Identifiable, Equatable, Sendable {
    public let id: String
    public let style: JSONValue

    public static func from(_ json: JSONValue) -> ShapeCard {
        ShapeCard(
            id: json.optString("id"),
            style: json.optObject("style") ?? .object([:])
        )
    }
}

public struct Peaks: Sendable {
    public let min: [Float]
    public let max: [Float]
    public let perSecond: Float
}

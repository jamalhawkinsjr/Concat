// SPDX-License-Identifier: AGPL-3.0-or-later

import Combine
import Foundation

public struct ApiException: LocalizedError, Sendable {
    public let code: String
    public let message: String
    public var errorDescription: String? { message }

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

/// Async JSON-RPC client over `EngineBridge`, matching Android's `ConcatApi.kt`.
public final class ConcatApi: @unchecked Sendable {
    public let engine: EngineBridge
    public let rawEvents = PassthroughSubject<JSONValue, Never>()
    public let events = PassthroughSubject<ApiEvent, Never>()
    private var cancellable: AnyCancellable?
    private let workQueue = DispatchQueue(label: "app.concat.editor.api", qos: .userInitiated, attributes: .concurrent)

    public init(engine: EngineBridge) {
        self.engine = engine
        self.cancellable = engine.events.sink { [weak self] text in
            guard let self else { return }
            if let json = try? JSONValue.parse(text) {
                self.rawEvents.send(json)
            }
            if let parsed = ApiEvent.parse(text) {
                self.events.send(parsed)
            }
        }
    }

    public func preview(projectPath: String) async throws -> PreviewBridge {
        try await runBlocking {
            try self.engine.preview(projectPath: projectPath)
        }
    }

    private func runBlocking<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            workQueue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    @discardableResult
    public func call(_ method: String, params: [String: JSONValue] = [:]) async throws -> JSONValue {
        var req = params
        req["method"] = .string(method)
        let text = JSONValue.object(req).toJSONString()
        let rawReply = try await runBlocking {
            self.engine.call(text)
        }
        let reply = try JSONValue.parse(rawReply)
        if let err = reply.optObject("error") {
            throw ApiException(
                code: err.optString("code", "failed"),
                message: err.optNonBlankString("message") ?? "The editor refused the request."
            )
        }
        return reply["result"] ?? .null
    }

    // MARK: - Projects & Templates

    public func listProjects() async throws -> [ProjectInfo] {
        let res = try await call("project.list")
        return (res.arrayValue ?? []).map(ProjectInfo.from)
    }

    public func createProject(location: String, name: String, width: Int, height: Int, fps: Int = 30) async throws -> String {
        _ = try await call("project.create", params: [
            "location": .string(location),
            "name": .string(name),
            "video": .object([
                "width": .int(Int64(width)),
                "height": .int(Int64(height)),
                "rateNum": .int(Int64(fps)),
                "rateDen": .int(1)
            ])
        ])
        let recents = try await listProjects()
        guard let first = recents.first?.path, !first.isEmpty else {
            throw ApiException(code: "failed", message: "Could not locate newly created project.")
        }
        return first
    }

    public func openProject(_ path: String) async throws -> ProjectView {
        ProjectView.from(try await call("project.open", params: ["path": .string(path)]))
    }

    public func getProject(_ path: String) async throws -> ProjectView {
        ProjectView.from(try await call("project.get", params: ["path": .string(path)]))
    }

    public func saveProject(_ path: String) async throws {
        _ = try await call("project.save", params: ["path": .string(path)])
    }

    public func renameProject(_ path: String, name: String) async throws {
        _ = try await call("project.save", params: ["path": .string(path), "name": .string(name)])
    }

    public func setVideo(_ path: String, width: Int, height: Int, rateNum: Int64, rateDen: Int64) async throws -> ProjectView {
        ProjectView.from(try await call("project.setVideo", params: [
            "path": .string(path),
            "video": .object([
                "width": .int(Int64(width)),
                "height": .int(Int64(height)),
                "rateNum": .int(rateNum),
                "rateDen": .int(max(1, rateDen))
            ])
        ]))
    }

    public func closeProject(_ path: String, save: Bool) async throws {
        _ = try await call("project.close", params: ["path": .string(path), "save": .bool(save)])
    }

    public func projectCover(_ path: String, output: String, width: Int, height: Int) async throws {
        _ = try await call("project.cover", params: [
            "path": .string(path),
            "output": .string(output),
            "width": .int(Int64(width)),
            "height": .int(Int64(height))
        ])
    }

    public func listTemplates() async throws -> [TemplateCard] {
        let res = try await call("template.list")
        return (res.arrayValue ?? []).map(TemplateCard.from)
    }

    public func useTemplate(template: String, location: String, name: String, fills: [(String, String)]) async throws -> String {
        let fillJSON: [JSONValue] = fills.map { (mediaId, file) in
            .object(["mediaId": .string(mediaId), "file": .string(file)])
        }
        _ = try await call("template.instantiate", params: [
            "template": .string(template),
            "location": .string(location),
            "name": .string(name),
            "fills": .array(fillJSON)
        ])
        let recents = try await listProjects()
        guard let first = recents.first?.path, !first.isEmpty else {
            throw ApiException(code: "failed", message: "Could not locate project created from template.")
        }
        return first
    }

    public func saveTemplate(_ path: String, name: String) async throws -> TemplateCard {
        TemplateCard.from(try await call("template.save", params: [
            "path": .string(path),
            "name": .string(name)
        ]))
    }

    // MARK: - Media & Preview

    public func mediaFilmstrip(file: String, from: Double, to: Double, count: Int, height: Int) async throws -> Data {
        let res = try await call("media.filmstrip", params: [
            "file": .string(file),
            "from": .number(from),
            "to": .number(to),
            "count": .int(Int64(min(max(count, 1), 60))),
            "height": .int(Int64(min(max(height, 16), 240)))
        ])
        let b64 = res.optNonBlankString("png") ?? res.optNonBlankString("pngBase64") ?? ""
        guard let data = Data(base64Encoded: b64) else {
            throw ApiException(code: "failed", message: "Invalid filmstrip image data.")
        }
        return data
    }

    public func mediaPeaks(projectPath: String?, file: String, perSecond: Int = 20) async throws -> Peaks {
        let res = try await call("media.peaks", params: [
            "path": projectPath.map(JSONValue.string) ?? .null,
            "file": .string(file),
            "stream": .null,
            "perSecond": .int(Int64(perSecond))
        ])
        let mins = res.optArray("min").compactMap { $0.doubleValue.map(Float.init) }
        let maxs = res.optArray("max").compactMap { $0.doubleValue.map(Float.init) }
        let rate = Float(res.optDouble("perSecond", Double(perSecond)))
        return Peaks(min: mins, max: maxs, perSecond: rate)
    }

    public func importMedia(_ path: String, file: String) async throws -> ProjectView {
        ProjectView.from(try await call("media.import", params: [
            "path": .string(path),
            "file": .string(file)
        ]))
    }

    public func previewFrameTo(_ path: String, time: Double, output: String, width: Int, height: Int) async throws {
        _ = try await call("preview.frame", params: [
            "path": .string(path),
            "time": .number(time),
            "output": .string(output),
            "width": .int(Int64(width)),
            "height": .int(Int64(height))
        ])
    }

    // MARK: - Editing

    public func undo(_ path: String) async throws -> ProjectView {
        ProjectView.from(try await call("edit.undo", params: ["path": .string(path)]))
    }

    public func redo(_ path: String) async throws -> ProjectView {
        ProjectView.from(try await call("edit.redo", params: ["path": .string(path)]))
    }

    public func apply(_ path: String, command: JSONValue) async throws -> ProjectView {
        ProjectView.from(try await call("edit.apply", params: [
            "path": .string(path),
            "command": command
        ]))
    }

    // MARK: - Export

    public func exportRun(
        path: String,
        output: String,
        width: Int,
        height: Int,
        crf: Int,
        preset: String,
        fps: Int?
    ) async throws -> String {
        var params: [String: JSONValue] = [
            "path": .string(path),
            "output": .string(output),
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "crf": .int(Int64(crf)),
            "preset": .string(preset),
            "codec": .string("h264")
        ]
        if let fps {
            params["rateNum"] = .int(Int64(fps))
            params["rateDen"] = .int(1)
        }
        let res = try await call("export.run", params: params)
        return res.optString("job")
    }

    public func exportCancel(job: String) async throws {
        _ = try await call("export.cancel", params: ["job": .string(job)])
    }

    // MARK: - Version, Catalogue, Shapes, Bounds

    public func version() async throws -> VersionInfo {
        VersionInfo.from(try await call("version"))
    }

    public func catalogue(kind: String? = nil) async throws -> [PackageInfo] {
        var params: [String: JSONValue] = [:]
        if let kind { params["kind"] = .string(kind) }
        let res = try await call("catalogue.list", params: params)
        return (res.arrayValue ?? []).map(PackageInfo.from)
    }

    public func shapes() async throws -> [ShapeCard] {
        let res = try await call("shapes.list")
        return (res.arrayValue ?? []).map(ShapeCard.from)
    }

    public func clipBounds(_ path: String) async throws -> [String: ClipBounds] {
        let res = try await call("clips.bounds", params: ["path": .string(path)])
        var out: [String: ClipBounds] = [:]
        for item in res.arrayValue ?? [] {
            let id = item.optString("clipId")
            if !id.isEmpty {
                out[id] = ClipBounds.from(item)
            }
        }
        return out
    }

    // MARK: - Models, Captions, Speech, Clip Ops

    public func models() async throws -> ModelsInfo {
        ModelsInfo.from(try await call("models.list"))
    }

    public func modelsDownload(kind: String, id: String) async throws -> String {
        let res = try await call("models.download", params: [
            "kind": .string(kind),
            "id": .string(id)
        ])
        return res.optString("job")
    }

    public func modelsDelete(kind: String, id: String) async throws {
        _ = try await call("models.delete", params: [
            "kind": .string(kind),
            "id": .string(id)
        ])
    }

    public func captionsTranscribe(path: String, clipId: String, model: String, language: String?) async throws -> String {
        var params: [String: JSONValue] = [
            "path": .string(path),
            "clipId": .string(clipId),
            "model": .string(model)
        ]
        if let language, !language.isEmpty {
            params["language"] = .string(language)
        }
        let res = try await call("captions.transcribe", params: params)
        return res.optString("job")
    }

    public func captionsPlace(
        path: String,
        clipId: String,
        segments: [CaptionSegment],
        placement: String,
        size: String,
        style: String,
        layout: JSONValue?
    ) async throws -> ProjectView {
        var params: [String: JSONValue] = [
            "path": .string(path),
            "clipId": .string(clipId),
            "segments": .array(segments.map { $0.toJSON() }),
            "placement": .string(placement),
            "size": .string(size),
            "style": .string(style)
        ]
        if let layout {
            params["layout"] = layout
        }
        return ProjectView.from(try await call("captions.place", params: params))
    }

    public func captionStyles(language: String) async throws -> [CaptionStyleCard] {
        let res = try await call("captions.styles", params: ["language": .string(language)])
        return (res.arrayValue ?? []).map(CaptionStyleCard.from)
    }

    public func captionsImport(path: String, file: String, placement: String = "bottom", size: String = "medium") async throws -> ProjectView {
        ProjectView.from(try await call("captions.import", params: [
            "path": .string(path),
            "file": .string(file),
            "placement": .string(placement),
            "size": .string(size)
        ]))
    }

    public func captionsCancel(job: String) async throws {
        _ = try await call("captions.cancel", params: ["job": .string(job)])
    }

    public func speechSpeak(path: String, text: String, model: String, voice: Int, speed: Double) async throws -> String {
        let res = try await call("speech.speak", params: [
            "path": .string(path),
            "text": .string(text),
            "model": .string(model),
            "voice": .int(Int64(voice)),
            "speed": .number(speed)
        ])
        return res.optString("job")
    }

    public func speechCancel(job: String) async throws {
        _ = try await call("speech.cancel", params: ["job": .string(job)])
    }

    public func freezeClip(path: String, clipId: String, time: Double, duration: Double = 1.0) async throws -> ProjectView {
        ProjectView.from(try await call("clips.freeze", params: [
            "path": .string(path),
            "clipId": .string(clipId),
            "time": .number(time),
            "duration": .number(duration)
        ]))
    }

    public func replaceClip(path: String, clipId: String, file: String) async throws -> ProjectView {
        ProjectView.from(try await call("clips.replace", params: [
            "path": .string(path),
            "clipId": .string(clipId),
            "file": .string(file)
        ]))
    }

    public func reverseClip(path: String, clipId: String) async throws -> String {
        let res = try await call("clips.reverse", params: [
            "path": .string(path),
            "clipId": .string(clipId)
        ])
        return res.optString("job")
    }

    public func useReversedClip(path: String, clipId: String, file: String, sourceStart: Double, covered: Double) async throws -> ProjectView {
        ProjectView.from(try await call("clips.useReversed", params: [
            "path": .string(path),
            "clipId": .string(clipId),
            "file": .string(file),
            "sourceStart": .number(sourceStart),
            "covered": .number(covered)
        ]))
    }

    public func reverseCancel(job: String) async throws {
        _ = try await call("reverse.cancel", params: ["job": .string(job)])
    }
}

// MARK: - Edit Commands

public enum Commands {
    public static func addClipsInSequence(mediaIds: [String], start: Double, trackId: String? = nil) -> JSONValue {
        .object([
            "op": .string("addClipsInSequence"),
            "mediaIds": .array(mediaIds.map(JSONValue.string)),
            "start": .number(start),
            "trackId": trackId.map(JSONValue.string) ?? .null,
            "ripple": .bool(trackId != nil)
        ])
    }

    public static func addClip(mediaId: String, trackId: String, start: Double, ripple: Bool = false) -> JSONValue {
        .object([
            "op": .string("addClip"),
            "mediaId": .string(mediaId),
            "trackId": .string(trackId),
            "start": .number(start),
            "ripple": .bool(ripple)
        ])
    }

    public static func addTextClip(start: Double, style: JSONValue, trackId: String? = nil, duration: Double? = nil) -> JSONValue {
        var obj: [String: JSONValue] = [
            "op": .string("addTextClip"),
            "trackId": trackId.map(JSONValue.string) ?? .null,
            "above": .bool(true),
            "start": .number(start),
            "style": style
        ]
        if let duration { obj["duration"] = .number(duration) }
        return .object(obj)
    }

    public static func setCaptionLook(trackId: String, look: JSONValue) -> JSONValue {
        .object([
            "op": .string("setCaptionLook"),
            "trackId": .string(trackId),
            "look": look
        ])
    }

    public static func setCover(_ cover: JSONValue?) -> JSONValue {
        .object([
            "op": .string("setCover"),
            "cover": cover ?? .null
        ])
    }

    public static func addShapeClip(start: Double, style: JSONValue, name: String, duration: Double? = nil) -> JSONValue {
        var obj: [String: JSONValue] = [
            "op": .string("addShapeClip"),
            "trackId": .null,
            "above": .bool(true),
            "start": .number(start),
            "style": style,
            "name": .string(name)
        ]
        if let duration { obj["duration"] = .number(duration) }
        return .object(obj)
    }

    public static func splitClips(clipIds: [String], time: Double) -> JSONValue {
        .object([
            "op": .string("splitClips"),
            "clipIds": .array(clipIds.map(JSONValue.string)),
            "time": .number(time)
        ])
    }

    public static func duplicateClips(clipIds: [String]) -> JSONValue {
        .object([
            "op": .string("duplicateClips"),
            "clipIds": .array(clipIds.map(JSONValue.string))
        ])
    }

    public static func removeClips(clipIds: [String], ripple: Bool = true) -> JSONValue {
        .object([
            "op": .string("removeClips"),
            "clipIds": .array(clipIds.map(JSONValue.string)),
            "ripple": .bool(ripple)
        ])
    }

    public static func setClipSpeed(clipId: String, speed: Double) -> JSONValue {
        .object([
            "op": .string("setClipSpeed"),
            "clipId": .string(clipId),
            "speed": .number(speed),
            "ripple": .bool(true)
        ])
    }

    public static func trimClip(clipId: String, edge: String, delta: Double, ripple: Bool = false) -> JSONValue {
        .object([
            "op": .string("trimClip"),
            "clipId": .string(clipId),
            "edge": .string(edge),
            "delta": .number(delta),
            "ripple": .bool(ripple)
        ])
    }

    public static func updateClip(clipId: String, patch: [String: JSONValue]) -> JSONValue {
        .object([
            "op": .string("updateClip"),
            "clipId": .string(clipId),
            "patch": .object(patch)
        ])
    }

    public static func setChain(clipId: String, field: String, chain: [JSONValue]) -> JSONValue {
        updateClip(clipId: clipId, patch: [field: .array(chain)])
    }

    public static func setClipTransform(clipId: String, scale: Double, offsetX: Double, offsetY: Double, rotation: Double) -> JSONValue {
        .object([
            "op": .string("setClipTransform"),
            "clipId": .string(clipId),
            "scale": .number(scale),
            "offsetX": .number(offsetX),
            "offsetY": .number(offsetY),
            "rotation": .number(rotation)
        ])
    }

    public static func setClipKey(clipId: String, property: String, at: Double, value: Double) -> JSONValue {
        .object([
            "op": .string("setClipKey"),
            "clipId": .string(clipId),
            "property": .string(property),
            "at": .number(at),
            "value": .number(value)
        ])
    }

    public static func clearClipKey(clipId: String, property: String, at: Double) -> JSONValue {
        .object([
            "op": .string("clearClipKey"),
            "clipId": .string(clipId),
            "property": .string(property),
            "at": .number(at)
        ])
    }

    public static func setTimelineBackground(timelineId: String, background: JSONValue) -> JSONValue {
        .object([
            "op": .string("setTimelineBackground"),
            "timelineId": .string(timelineId),
            "background": background
        ])
    }

    public static func moveClips(moves: [(clipId: String, start: Double, trackId: String)]) -> JSONValue {
        .object([
            "op": .string("moveClips"),
            "moves": .array(moves.map {
                .object([
                    "clipId": .string($0.clipId),
                    "start": .number($0.start),
                    "trackId": .string($0.trackId)
                ])
            })
        ])
    }

    public static func moveClipsToNewTrack(moves: [(clipId: String, start: Double)], bottom: Bool) -> JSONValue {
        .object([
            "op": .string("moveClipsToNewTrack"),
            "moves": .array(moves.map {
                .object([
                    "clipId": .string($0.clipId),
                    "start": .number($0.start)
                ])
            }),
            "bottom": .bool(bottom)
        ])
    }

    public static func addTrack(bottom: Bool) -> JSONValue {
        .object([
            "op": .string("addTrack"),
            "bottom": .bool(bottom)
        ])
    }

    public static func setMediaPlaceholder(mediaId: String, placeholder: Bool) -> JSONValue {
        .object([
            "op": .string("setMediaPlaceholder"),
            "mediaId": .string(mediaId),
            "placeholder": .bool(placeholder)
        ])
    }

    public static func addTransitionClip(
        transitionId: String,
        name: String,
        start: Double,
        duration: Double? = nil,
        trackId: String? = nil
    ) -> JSONValue {
        var obj: [String: JSONValue] = [
            "op": .string("addTransitionClip"),
            "transitionId": .string(transitionId),
            "name": .string(name),
            "start": .number(start),
            "trackId": trackId.map(JSONValue.string) ?? .null
        ]
        if let duration { obj["duration"] = .number(duration) }
        return .object(obj)
    }

    public static func batch(_ commands: [JSONValue]) -> JSONValue {
        .object([
            "op": .string("batch"),
            "commands": .array(commands)
        ])
    }

    public static func textStyle(
        content: String,
        fontSize: Double,
        color: String,
        base: JSONValue? = nil,
        fontWeight: Int? = nil
    ) -> JSONValue {
        var style = base ?? .object([:])
        style["content"] = .string(content)
        style["fontSize"] = .number(fontSize)
        style["color"] = .string(color)
        if let fontWeight {
            style["fontWeight"] = .int(Int64(fontWeight))
        }
        return style
    }
}

// MARK: - JobTracker

@MainActor
public final class JobTracker {
    public private(set) var job: String?
    private var waiting = false
    private var early: [JSONValue] = []
    private let prefix: String
    private let handle: (JSONValue) -> Void

    public init(prefix: String, handle: @escaping (JSONValue) -> Void) {
        self.prefix = prefix
        self.handle = handle
    }

    public func expect() {
        job = nil
        early.removeAll()
        waiting = true
    }

    public func start(_ id: String) {
        job = id
        waiting = false
        let queued = early
        early.removeAll()
        for event in queued where event.optString("job") == id {
            handle(event)
        }
    }

    public func stop() {
        job = nil
        waiting = false
        early.removeAll()
    }

    public func offer(_ event: JSONValue) {
        guard event.optString("event").hasPrefix("\(prefix).") else { return }
        if let current = job {
            if event.optString("job") == current {
                handle(event)
            }
        } else if waiting && early.count < 256 {
            early.append(event)
        }
    }
}

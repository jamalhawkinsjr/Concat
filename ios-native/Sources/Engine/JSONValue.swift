// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Lossless JSON value wrapper (mirrors org.json.JSONObject / JSONArray semantics)
/// so unedited engine fields survive edit round-trips unchanged.
public enum JSONValue: Equatable, @unchecked Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case int(Int64)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public static func parse(_ text: String) throws -> JSONValue {
        guard let data = text.data(using: .utf8) else {
            throw NSError(domain: "JSONValue", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid UTF-8"])
        }
        let raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        return fromAny(raw)
    }

    public static func fromAny(_ raw: Any?) -> JSONValue {
        guard let raw = raw else { return .null }
        if raw is NSNull { return .null }
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let objCType = String(cString: num.objCType)
            if objCType == "d" || objCType == "f" {
                return .number(num.doubleValue)
            }
            return .int(num.int64Value)
        }
        if let str = raw as? String { return .string(str) }
        if let arr = raw as? [Any] { return .array(arr.map(fromAny)) }
        if let dict = raw as? [String: Any] {
            var out: [String: JSONValue] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = fromAny(v)
            }
            return .object(out)
        }
        return .null
    }

    public func toAny() -> Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let d): return d.isFinite ? d : 0.0
        case .int(let i): return i
        case .string(let s): return s
        case .array(let arr): return arr.map { $0.toAny() }
        case .object(let dict):
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = v.toAny()
            }
            return out
        }
    }

    public func toJSONString() -> String {
        let obj = toAny()
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let str = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return str
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let dict) = self { return dict }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let arr) = self { return arr }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let d): return d.isNaN ? nil : d
        case .int(let i): return Double(i)
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return Int(i)
        case .number(let d): return d.isFinite ? Int(d) : nil
        default: return nil
        }
    }

    public var int64Value: Int64? {
        switch self {
        case .int(let i): return i
        case .number(let d): return d.isFinite ? Int64(d) : nil
        default: return nil
        }
    }

    public subscript(key: String) -> JSONValue? {
        get {
            if case .object(let dict) = self { return dict[key] }
            return nil
        }
        set {
            guard case .object(var dict) = self else { return }
            dict[key] = newValue
            self = .object(dict)
        }
    }

    public func optString(_ key: String, _ fallback: String = "") -> String {
        self[key]?.stringValue ?? fallback
    }

    public func optNonBlankString(_ key: String) -> String? {
        guard let s = self[key]?.stringValue, !s.isEmpty else { return nil }
        return s
    }

    public func optBool(_ key: String, _ fallback: Bool = false) -> Bool {
        self[key]?.boolValue ?? fallback
    }

    public func optInt(_ key: String, _ fallback: Int = 0) -> Int {
        self[key]?.intValue ?? fallback
    }

    public func optInt64(_ key: String, _ fallback: Int64 = 0) -> Int64 {
        self[key]?.int64Value ?? fallback
    }

    public func optDouble(_ key: String, _ fallback: Double = 0.0) -> Double {
        guard let v = self[key]?.doubleValue, !v.isNaN else { return fallback }
        return v
    }

    public func optObject(_ key: String) -> JSONValue? {
        guard let v = self[key], case .object = v else { return nil }
        return v
    }

    public func optArray(_ key: String) -> [JSONValue] {
        self[key]?.arrayValue ?? []
    }
}

public extension JSONValue {
    func errorMessage(fallback: String) -> String {
        if let msg = self.optObject("error")?.optNonBlankString("message") {
            return msg
        }
        return fallback
    }

    var wasCancelled: Bool {
        self.optObject("error")?.optString("code") == "cancelled"
    }
}

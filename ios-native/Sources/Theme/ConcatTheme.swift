// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    init(argb: UInt32) {
        let a = Double((argb >> 24) & 0xFF) / 255.0
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    init(cssHex: String, fallback: Color = .white) {
        let trimmed = cssHex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard let val = UInt32(trimmed, radix: 16) else {
            self = fallback
            return
        }
        if trimmed.count == 6 {
            self.init(hex: val)
        } else if trimmed.count == 8 {
            self.init(argb: val)
        } else {
            self = fallback
        }
    }
}

public enum ConcatColors {
    public static let page = Color(hex: 0x0E0E10)
    public static let launchPanel = Color(hex: 0x161619)
    public static let launchRaised = Color(hex: 0x1E1E22)
    public static let launchField = Color(hex: 0x26262B)
    public static let fieldActive = Color(hex: 0x313138)
    public static let panel = Color(hex: 0x212123)
    public static let raised = Color(hex: 0x2B2B2E)
    public static let well = Color(hex: 0x19191B)
    public static let line = Color.white.opacity(0.10)
    public static let lineStrong = Color.white.opacity(0.20)
    public static let fg = Color(hex: 0xF5F5F7)
    public static let fgMuted = Color(hex: 0xA1A1A6)
    public static let fgDim = Color(hex: 0x6E6E73)
    public static let fgHot = Color.white
    public static let accent = Color(hex: 0xCBF53F)
    public static let accentHover = Color(hex: 0xD9FF63)
    public static let accentSoft = Color(hex: 0xCBF53F, alpha: 0.20)
    public static let onAccent = Color(hex: 0x15220A)
    public static let green = Color(hex: 0x30D158)
    public static let warn = Color(hex: 0xFFB340)
    public static let danger = Color(hex: 0xFF453A)
    public static let meterLow = Color(hex: 0x34C759)
    public static let meterMid = Color(hex: 0xFFD60A)
    public static let meterHigh = Color(hex: 0xFF453A)
}

public struct KindColor {
    public let color: Color
    public let well: Color
}

public enum KindColors {
    public static let video = KindColor(color: Color(hex: 0x3373D1), well: Color(hex: 0x142238))
    public static let audio = KindColor(color: Color(hex: 0x34C46F), well: Color(hex: 0x12301C))
    public static let image = KindColor(color: Color(hex: 0x9F63D6), well: Color(hex: 0x2A1E34))
    public static let text = KindColor(color: Color(hex: 0xCF5A99), well: Color(hex: 0x321C29))
    public static let filter = KindColor(color: Color(hex: 0x6D63E8), well: Color(hex: 0x23204A))
    public static let effect = KindColor(color: Color(hex: 0xF2674F), well: Color(hex: 0x3D1913))
    public static let adjustment = KindColor(color: Color(hex: 0xD153E0), well: Color(hex: 0x36173B))
    public static let transition = KindColor(color: Color(hex: 0x8FC23A), well: Color(hex: 0x24300F))
    public static let shape = KindColor(color: Color(hex: 0xD4A24B), well: Color(hex: 0x3A2D14))

    public static func of(_ kind: ClipKind) -> KindColor {
        switch kind {
        case .video: return video
        case .audio: return audio
        case .image: return image
        case .text: return text
        case .soundLayer: return filter
        case .layer: return adjustment
        case .transition: return transition
        case .shape, .other: return shape
        }
    }
}

public enum ConcatType {
    public static let display = Font.system(size: 28, weight: .bold)
    public static let title = Font.system(size: 17, weight: .semibold)
    public static let heading = Font.system(size: 15, weight: .semibold)
    public static let body = Font.system(size: 14, weight: .regular)
    public static let label = Font.system(size: 12, weight: .medium)
    public static let caption = Font.system(size: 11, weight: .medium)
    public static let badge = Font.system(size: 10, weight: .semibold)
    public static let timecode = Font.system(size: 12, weight: .medium).monospacedDigit()
}

public enum Spacing {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
}

public enum Radii {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 6
    public static let md: CGFloat = 10
    public static let lg: CGFloat = 14
    public static let xl: CGFloat = 20
}

public enum Dimens {
    public static let topBar: CGFloat = 48
    public static let transport: CGFloat = 44
    public static let toolbar: CGFloat = 72
    public static let mainTrack: CGFloat = 56
    public static let audioLane: CGFloat = 40
    public static let overlayLane: CGFloat = 32
    public static let emptyLane: CGFloat = 20
    public static let ruler: CGFloat = 28
    public static let sidePanel: CGFloat = 400
    public static let previewShare: CGFloat = 0.42
    public static let besideShare: CGFloat = 0.45
    public static let deskPreviewShare: CGFloat = 0.46
    public static let wideFrom: CGFloat = 600
    public static let tallFrom: CGFloat = 600
}

public func shortTimecode(_ seconds: Double) -> String {
    let clamped = max(0, seconds)
    let total = Int(floor(clamped))
    let m = total / 60
    let s = total % 60
    return String(format: "%02d:%02d", m, s)
}

public func timecode(_ seconds: Double, fps: Double = 30.0) -> String {
    let clamped = max(0, seconds)
    let whole = floor(clamped)
    let total = Int(whole)
    let m = total / 60
    let s = total % 60
    let f = Int((clamped - whole) * max(1.0, fps))
    return String(format: "%02d:%02d.%02d", m, s, f)
}

public func secondsLabel(_ seconds: Double) -> String {
    let clamped = max(0, seconds)
    if clamped >= 60 {
        let m = Int(clamped) / 60
        let s = clamped - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }
    return String(format: "%.1fs", clamped)
}

public func sizeLabel(_ bytes: Int64) -> String {
    if bytes <= 0 { return "Built-in" }
    if bytes >= 1_000_000_000 {
        return String(format: "%.1f GB", Double(bytes) / 1_000_000_000.0)
    }
    let mb = max(1, bytes / 1_000_000)
    return "\(mb) MB"
}

public func shortFileSize(_ bytes: Int64) -> String {
    let fmt = ByteCountFormatter()
    fmt.countStyle = .file
    return fmt.string(fromByteCount: bytes)
}

public func relativeOpenedLabel(_ openedAt: Int64) -> String {
    guard openedAt > 0 else { return "" }
    let seconds: TimeInterval = openedAt > 100_000_000_000 ? Double(openedAt) / 1000.0 : Double(openedAt)
    let date = Date(timeIntervalSince1970: seconds)
    let fmt = RelativeDateTimeFormatter()
    fmt.unitsStyle = .abbreviated
    return fmt.localizedString(for: date, relativeTo: Date())
}

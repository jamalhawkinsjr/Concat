// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

// MARK: - 1. Speed Panel

public struct SpeedPanel: View {
    public let clip: Clip
    public let onCommit: (Double) -> Void
    public let onClose: () -> Void

    @State private var logSpeed: Double

    private let presets: [Double] = [0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 5.0]

    public init(clip: Clip, onCommit: @escaping (Double) -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onClose = onClose
        self._logSpeed = State(initialValue: log2(min(max(clip.speed, 0.1), 10.0)))
    }

    private var speed: Double { pow(2.0, logSpeed) }

    public var body: some View {
        ToolPanel(title: "Speed", onClose: onClose, onConfirm: onClose) {
            ValueSlider(
                label: "Speed",
                value: $logSpeed,
                range: log2(0.1)...log2(10.0),
                describe: { String(format: "%.2fx", pow(2.0, $0)) },
                onEditingChanged: { editing in
                    if !editing { onCommit(speed) }
                }
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { p in
                        ChoiceChip(
                            text: p == floor(p) ? "\(Int(p))x" : String(format: "%gx", p),
                            selected: abs(speed - p) < 0.03
                        ) {
                            logSpeed = log2(p)
                            onCommit(p)
                        }
                    }
                }
            }
            let estDur = clip.duration * (clip.speed / max(0.1, speed))
            PanelLabel(String(format: "Duration %.1fs at %.2fx", estDur, speed))
        }
    }
}

// MARK: - 2. Volume Panel

public struct VolumePanel: View {
    public let clip: Clip
    public let onCommit: (Double) -> Void
    public let onToggleMute: () -> Void
    public let onClose: () -> Void

    @State private var volume: Double
    private let presets: [Double] = [0.0, 0.5, 1.0, 1.5, 2.0]

    public init(clip: Clip, onCommit: @escaping (Double) -> Void, onToggleMute: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onToggleMute = onToggleMute
        self.onClose = onClose
        self._volume = State(initialValue: min(max(clip.volume, 0.0), 2.0))
    }

    public var body: some View {
        ToolPanel(title: "Volume", onClose: onClose, onConfirm: onClose) {
            ValueSlider(
                label: "Volume",
                value: $volume,
                range: 0.0...2.0,
                describe: { "\(Int(($0 * 100).rounded()))%" },
                onEditingChanged: { editing in
                    if !editing { onCommit(volume) }
                }
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { p in
                        ChoiceChip(text: "\(Int(p * 100))%", selected: abs(volume - p) < 0.03) {
                            volume = p
                            onCommit(p)
                        }
                    }
                }
            }
            if clip.kind == .video {
                ChoiceChip(
                    text: clip.muted ? "Muted: tap for sound" : "Mute this clip",
                    selected: clip.muted,
                    action: onToggleMute
                )
            }
        }
    }
}

// MARK: - 3. Opacity Panel

public struct OpacityPanel: View {
    public let clip: Clip
    public let onCommit: (Double) -> Void
    public let onClose: () -> Void

    @State private var opacity: Double

    public init(clip: Clip, onCommit: @escaping (Double) -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onClose = onClose
        self._opacity = State(initialValue: min(max(clip.opacity, 0.0), 1.0))
    }

    public var body: some View {
        ToolPanel(title: "Opacity", onClose: onClose, onConfirm: onClose) {
            ValueSlider(
                label: "Opacity",
                value: $opacity,
                range: 0.0...1.0,
                describe: { "\(Int(($0 * 100).rounded()))%" },
                onEditingChanged: { editing in
                    if !editing { onCommit(opacity) }
                }
            )
        }
    }
}

// MARK: - 4. Fade Panel

public struct FadePanel: View {
    public let clip: Clip
    public let onCommit: (Double, Double) -> Void
    public let onClose: () -> Void

    @State private var fadeIn: Double
    @State private var fadeOut: Double

    private var maxFade: Double {
        min(max(clip.duration / 2.0, 0.1), 5.0)
    }

    public init(clip: Clip, onCommit: @escaping (Double, Double) -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onClose = onClose
        self._fadeIn = State(initialValue: max(0.0, clip.fadeIn))
        self._fadeOut = State(initialValue: max(0.0, clip.fadeOut))
    }

    public var body: some View {
        ToolPanel(title: "Fade", onClose: onClose, onConfirm: onClose) {
            ValueSlider(
                label: "Fade in",
                value: $fadeIn,
                range: 0.0...maxFade,
                describe: { String(format: "%.1fs", $0) },
                onEditingChanged: { editing in
                    if !editing { onCommit(fadeIn, fadeOut) }
                }
            )
            ValueSlider(
                label: "Fade out",
                value: $fadeOut,
                range: 0.0...maxFade,
                describe: { String(format: "%.1fs", $0) },
                onEditingChanged: { editing in
                    if !editing { onCommit(fadeIn, fadeOut) }
                }
            )
        }
    }
}

// MARK: - 5. Text Panel

public struct TextPanel: View {
    public let clip: Clip?
    public let onSave: (String?, String, Double, String, Int) -> Void
    public let onClose: () -> Void

    @State private var content: String
    @State private var fontSize: Double
    @State private var colorHex: String
    @State private var fontWeight: Int

    private let swatches: [String] = [
        "#FFFFFF", "#000000", "#CBF53F", "#FFD60A", "#FF9F0A",
        "#FF375F", "#BF5AF2", "#0A84FF", "#30D158"
    ]
    private let weights: [(String, Int)] = [("Regular", 400), ("Bold", 700), ("Black", 900)]

    public init(clip: Clip?, onSave: @escaping (String?, String, Double, String, Int) -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onSave = onSave
        self.onClose = onClose
        let style = clip?.text
        self._content = State(initialValue: style?.optString("content", "") ?? "")
        self._fontSize = State(initialValue: min(max(style?.optDouble("fontSize", 0.07) ?? 0.07, 0.03), 0.20))
        self._colorHex = State(initialValue: style?.optNonBlankString("color") ?? "#FFFFFF")
        self._fontWeight = State(initialValue: style?.optInt("fontWeight", 700) ?? 700)
    }

    private var titleText: String {
        guard let clip else { return "Add text" }
        return clip.caption ? "Caption" : "Text"
    }

    public var body: some View {
        ToolPanel(
            title: titleText,
            onClose: onClose,
            onConfirm: {
                if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    onSave(clip?.id, content, fontSize, colorHex, fontWeight)
                }
                onClose()
            }
        ) {
            if clip?.caption == true {
                PanelLabel("The words are this caption's; the look changes every caption.")
            }

            TextField("Enter text", text: $content, axis: .vertical)
                .lineLimit(1...4)
                .font(ConcatType.body)
                .foregroundColor(ConcatColors.fg)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchField))

            HStack(spacing: 8) {
                ForEach(weights, id: \.1) { label, weight in
                    ChoiceChip(text: label, selected: fontWeight == weight) {
                        fontWeight = weight
                    }
                }
            }

            ValueSlider(
                label: "Size",
                value: $fontSize,
                range: 0.03...0.20,
                describe: { "\(Int(($0 * 100).rounded()))" }
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(swatches, id: \.self) { hex in
                        let selected = colorHex.caseInsensitiveCompare(hex) == .orderedSame
                        Button {
                            colorHex = hex
                        } label: {
                            ZStack {
                                if selected {
                                    Circle()
                                        .stroke(ConcatColors.accent, lineWidth: 2)
                                        .frame(width: 36, height: 36)
                                }
                                Circle()
                                    .fill(Color(cssHex: hex))
                                    .frame(width: 28, height: 28)
                                    .overlay(Circle().stroke(ConcatColors.lineStrong, lineWidth: 1))
                            }
                            .frame(width: 38, height: 38)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 6. Package Panel (Effects / Filters / Transitions)

public struct PackagePanel: View {
    public let shelf: Shelf
    @ObservedObject public var editor: EditorViewModel
    public let onOpenAll: () -> Void
    public let onClose: () -> Void

    @State private var strengthValue: Double = 0.5
    @State private var trackedLinkId: String = ""

    public var body: some View {
        let clip = editor.selectedClip
        let allowedKinds = Set(shelf.kinds(for: clip))
        let offered = editor.packages.filter { allowedKinds.contains($0.kind) }

        let appliedChain: [(field: String, index: Int, effect: AppliedEffect)] = {
            guard let clip else { return [] }
            var out: [(String, Int, AppliedEffect)] = []
            if allowedKinds.contains("audio") {
                for (i, e) in clip.filters.enumerated() { out.append(("filters", i, e)) }
            }
            if allowedKinds.contains("effect") || allowedKinds.contains("filter") || allowedKinds.contains("transition") {
                for (i, e) in clip.videoEffects.enumerated() { out.append(("videoEffects", i, e)) }
            }
            return out
        }()
        let appliedIds = Set(appliedChain.map { $0.effect.id })

        return ToolPanel(
            title: shelf.rawValue,
            onClose: onClose,
            onConfirm: onClose,
            actions: {
                GhostButton(text: "All", systemImage: "magnifyingglass", height: 32, action: onOpenAll)
            }
        ) {
            if !editor.packagesLoaded {
                PanelLabel("Loading...")
            } else if shelf != .transitions && clip == nil {
                PanelLabel("Select a clip to apply one.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        if shelf != .transitions, let clip {
                            Button {
                                editor.removeShelfLinks(clipId: clip.id, shelf: shelf)
                            } label: {
                                VStack(spacing: 4) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: Radii.md)
                                            .fill(ConcatColors.launchRaised)
                                            .frame(width: 64, height: 64)
                                        Image(systemName: "eye.slash")
                                            .font(.system(size: 20))
                                            .foregroundColor(ConcatColors.fgMuted)
                                    }
                                    Text("None")
                                        .font(ConcatType.caption)
                                        .foregroundColor(ConcatColors.fgMuted)
                                        .lineLimit(1)
                                }
                                .frame(width: 64)
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(offered) { pkg in
                            let applied = appliedIds.contains(pkg.id)
                            Button {
                                editor.applyPackage(pkg)
                            } label: {
                                VStack(spacing: 4) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: Radii.md)
                                            .fill(packageTileColor(pkg.id))
                                            .frame(width: 64, height: 64)
                                        Text(packageMonogram(pkg.name))
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radii.md)
                                            .stroke(applied ? ConcatColors.accent : ConcatColors.line, lineWidth: applied ? 2 : 1)
                                    )
                                    .overlay(alignment: .topTrailing) {
                                        if applied {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 18))
                                                .foregroundColor(ConcatColors.accent)
                                                .background(Circle().fill(ConcatColors.onAccent).padding(2))
                                                .offset(x: 4, y: -4)
                                        }
                                    }
                                    Text(pkg.name)
                                        .font(ConcatType.caption)
                                        .foregroundColor(applied ? ConcatColors.accent : ConcatColors.fg)
                                        .lineLimit(1)
                                }
                                .frame(width: 64)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Live intensity slider for newest applied link on non-transition clips
                if let clip, clip.kind != .transition,
                   let latest = appliedChain.last(where: { item in offered.contains { $0.id == item.effect.id } }),
                   let pkg = offered.first(where: { $0.id == latest.effect.id }),
                   let param = primaryStrengthParam(pkg) {
                    let keyId = "\(clip.id):\(latest.field):\(latest.index):\(pkg.id):\(param.key)"
                    let currentVal = latest.effect.params[param.key] ?? param.defaultValue
                    ValueSlider(
                        label: "\(pkg.name) · \(param.label)",
                        value: Binding(
                            get: { trackedLinkId == keyId ? strengthValue : currentVal },
                            set: { newVal in
                                trackedLinkId = keyId
                                strengthValue = newVal
                                editor.setLinkLive(
                                    clipId: clip.id,
                                    field: latest.field,
                                    index: latest.index,
                                    linkJSON: latest.effect.withParam(param.key, newVal)
                                )
                            }
                        ),
                        range: param.min...max(param.min + 0.001, param.max),
                        describe: { formatParamValue($0, param: param) }
                    )
                }
            }
        }
    }

    private func primaryStrengthParam(_ pkg: PackageInfo) -> ParamInfo? {
        if let intensity = pkg.intensity,
           let p = pkg.params.first(where: { $0.key == intensity && ($0.type == "float" || $0.type == "int") }) {
            return p
        }
        return pkg.params.first { $0.type == "float" || $0.type == "int" }
    }
}

public func packageTileColor(_ id: String) -> Color {
    var hash: UInt64 = 5381
    for b in id.utf8 {
        hash = ((hash << 5) &+ hash) &+ UInt64(b)
    }
    let hue = Double(hash % 360) / 360.0
    return Color(hue: hue, saturation: 0.45, brightness: 0.35)
}

public func packageMonogram(_ name: String) -> String {
    let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    if words.count >= 2 {
        return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
    }
    return String(name.prefix(2)).uppercased()
}

public func formatParamValue(_ value: Double, param: ParamInfo) -> String {
    let num = (param.type == "int" || param.step >= 1.0)
        ? String(format: "%.0f", value)
        : String(format: "%.2f", value)
    return param.unit.isEmpty ? num : "\(num)\(param.unit)"
}

// MARK: - 7. Aspect Panel

public struct AspectPanel: View {
    public let width: Int
    public let height: Int
    public let onPick: (Int, Int) -> Void
    public let onClose: () -> Void

    private let ratios: [(label: String, w: Int, h: Int)] = [
        ("9:16", 1080, 1920),
        ("16:9", 1920, 1080),
        ("1:1", 1080, 1080),
        ("4:5", 1080, 1350),
        ("3:4", 1080, 1440),
        ("21:9", 2520, 1080)
    ]

    public var body: some View {
        ToolPanel(title: "Aspect ratio", onClose: onClose, onConfirm: onClose) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(ratios, id: \.label) { r in
                        let selected = r.w == width && r.h == height
                        Button {
                            onPick(r.w, r.h)
                        } label: {
                            VStack(spacing: 6) {
                                let boxW: CGFloat = r.w >= r.h ? 34 : 34 * CGFloat(r.w) / CGFloat(r.h)
                                let boxH: CGFloat = r.h >= r.w ? 34 : 34 * CGFloat(r.h) / CGFloat(r.w)
                                ZStack {
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(selected ? ConcatColors.accent : ConcatColors.fgMuted, lineWidth: 2)
                                        .frame(width: max(14, boxW), height: max(14, boxH))
                                }
                                .frame(width: 48, height: 42)
                                .background(
                                    RoundedRectangle(cornerRadius: Radii.md)
                                        .fill(selected ? ConcatColors.accentSoft : ConcatColors.raised)
                                )
                                Text(r.label)
                                    .font(ConcatType.caption)
                                    .foregroundColor(selected ? ConcatColors.accent : ConcatColors.fg)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 8. Background Panel

public struct BackgroundPanel: View {
    public let onPick: (JSONValue) -> Void
    public let onClose: () -> Void

    private let colors: [String] = [
        "#000000", "#FFFFFF", "#1E1E22", "#CBF53F",
        "#FF375F", "#0A84FF", "#FFD60A", "#BF5AF2"
    ]

    public var body: some View {
        ToolPanel(title: "Background", onClose: onClose, onConfirm: onClose) {
            PanelLabel("Behind the main track, where the picture does not fill the frame.")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        onPick(.object(["kind": .string("blur"), "amount": .number(0.6)]))
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                RoundedRectangle(cornerRadius: Radii.sm)
                                    .fill(ConcatColors.raised)
                                    .frame(width: 44, height: 44)
                                Image(systemName: "drop.halffull")
                                    .foregroundColor(ConcatColors.fg)
                            }
                            Text("Blur")
                                .font(ConcatType.caption)
                                .foregroundColor(ConcatColors.fgMuted)
                        }
                    }
                    .buttonStyle(.plain)

                    ForEach(colors, id: \.self) { hex in
                        Button {
                            onPick(.object(["kind": .string("color"), "color": .string(hex)]))
                        } label: {
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: Radii.sm)
                                    .fill(Color(cssHex: hex))
                                    .frame(width: 44, height: 44)
                                    .overlay(RoundedRectangle(cornerRadius: Radii.sm).stroke(ConcatColors.lineStrong, lineWidth: 1))
                                Text(" ")
                                    .font(ConcatType.caption)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 9. Crop Panel

public struct CropPanel: View {
    public let clip: Clip
    public let onCommit: ([String: JSONValue]) -> Void
    public let onClose: () -> Void

    @State private var left: Double
    @State private var right: Double
    @State private var top: Double
    @State private var bottom: Double

    public init(clip: Clip, onCommit: @escaping ([String: JSONValue]) -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onClose = onClose
        self._left = State(initialValue: clip.crop?.optDouble("left", 0.0) ?? 0.0)
        self._right = State(initialValue: clip.crop?.optDouble("right", 0.0) ?? 0.0)
        self._top = State(initialValue: clip.crop?.optDouble("top", 0.0) ?? 0.0)
        self._bottom = State(initialValue: clip.crop?.optDouble("bottom", 0.0) ?? 0.0)
    }

    private func send() {
        if left < 1e-4 && right < 1e-4 && top < 1e-4 && bottom < 1e-4 {
            onCommit(["crop": .null])
        } else {
            onCommit(["crop": .object([
                "left": .number(left),
                "top": .number(top),
                "right": .number(right),
                "bottom": .number(bottom)
            ])])
        }
    }

    public var body: some View {
        ToolPanel(
            title: "Crop",
            onClose: onClose,
            onConfirm: onClose,
            actions: {
                ChoiceChip(text: "Reset", selected: false) {
                    left = 0; right = 0; top = 0; bottom = 0
                    onCommit(["crop": .null])
                }
            }
        ) {
            ValueSlider(label: "Left", value: $left, range: 0...max(0.01, 0.9 - right), describe: { "\(Int(($0 * 100).rounded()))%" }) { if !$0 { send() } }
            ValueSlider(label: "Right", value: $right, range: 0...max(0.01, 0.9 - left), describe: { "\(Int(($0 * 100).rounded()))%" }) { if !$0 { send() } }
            ValueSlider(label: "Top", value: $top, range: 0...max(0.01, 0.9 - bottom), describe: { "\(Int(($0 * 100).rounded()))%" }) { if !$0 { send() } }
            ValueSlider(label: "Bottom", value: $bottom, range: 0...max(0.01, 0.9 - top), describe: { "\(Int(($0 * 100).rounded()))%" }) { if !$0 { send() } }
        }
    }
}

// MARK: - 10. Mask Panel

public struct MaskPanel: View {
    public let clip: Clip
    public let onCommit: ([String: JSONValue]) -> Void
    public let onClose: () -> Void

    @State private var shape: String?
    @State private var feather: Double
    @State private var invert: Bool

    private let shapes: [(id: String?, label: String)] = [
        (nil, "None"), ("linear", "Line"), ("mirror", "Band"),
        ("circle", "Circle"), ("rectangle", "Box"), ("heart", "Heart"), ("star", "Star")
    ]

    public init(clip: Clip, onCommit: @escaping ([String: JSONValue]) -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onClose = onClose
        let first = clip.masks.first
        self._shape = State(initialValue: first?.optObject("source")?.optNonBlankString("shape"))
        self._feather = State(initialValue: first?.optDouble("feather", 0.0) ?? 0.0)
        self._invert = State(initialValue: first?.optBool("invert", false) ?? false)
    }

    private func send(chosenShape: String?, chosenFeather: Double, chosenInvert: Bool) {
        let rest = Array(clip.masks.dropFirst())
        guard let chosenShape else {
            onCommit(["masks": .array(rest)])
            return
        }
        let existing = clip.masks.first
        let existingShape = existing?.optObject("source")?.optNonBlankString("shape")
        var head: JSONValue
        if existingShape == chosenShape, let existing {
            head = existing
        } else {
            head = .object([
                "source": .object([
                    "kind": .string("shape"),
                    "shape": .string(chosenShape)
                ])
            ])
        }
        head["feather"] = .number(chosenFeather)
        head["invert"] = .bool(chosenInvert)
        onCommit(["masks": .array([head] + rest)])
    }

    public var body: some View {
        ToolPanel(title: "Mask", onClose: onClose, onConfirm: onClose) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shapes, id: \.label) { item in
                        ChoiceChip(text: item.label, selected: shape == item.id) {
                            shape = item.id
                            send(chosenShape: item.id, chosenFeather: feather, chosenInvert: invert)
                        }
                    }
                }
            }
            if shape != nil {
                ValueSlider(
                    label: "Feather",
                    value: $feather,
                    range: 0.0...1.0,
                    describe: { "\(Int(($0 * 100).rounded()))%" },
                    onEditingChanged: { editing in
                        if !editing { send(chosenShape: shape, chosenFeather: feather, chosenInvert: invert) }
                    }
                )
                HStack(spacing: 8) {
                    ChoiceChip(text: "Keep inside", selected: !invert) {
                        invert = false
                        send(chosenShape: shape, chosenFeather: feather, chosenInvert: false)
                    }
                    ChoiceChip(text: "Keep outside", selected: invert) {
                        invert = true
                        send(chosenShape: shape, chosenFeather: feather, chosenInvert: true)
                    }
                }
            }
        }
    }
}

// MARK: - 11. Animation Panel

public struct AnimationPanel: View {
    public let clip: Clip
    public let onCommit: ([String: JSONValue]) -> Void
    public let onClose: () -> Void

    private enum Phase: String, CaseIterable, Identifiable {
        case enter = "in"
        case exit = "out"
        case loop = "loop"
        var id: String { rawValue }
        var label: String {
            switch self {
            case .enter: return "In"
            case .exit: return "Out"
            case .loop: return "Loop"
            }
        }
        var subtitle: String {
            switch self {
            case .enter: return "As it comes on"
            case .exit: return "As it goes off"
            case .loop: return "All along"
            }
        }
    }

    @State private var phase: Phase = .enter
    @State private var motion: JSONValue
    @State private var durationSlider: Double = 0.5

    private let inOutMoves: [(String, String)] = [
        ("fade", "Fade"), ("slide-left", "Slide left"), ("slide-right", "Slide right"),
        ("slide-up", "Slide up"), ("slide-down", "Slide down"), ("zoom-in", "Zoom in"),
        ("zoom-out", "Zoom out"), ("pop", "Pop"), ("drop", "Drop"), ("rise", "Rise"),
        ("spin", "Spin"), ("flip", "Flip"), ("swing", "Swing"), ("squash", "Squash")
    ]
    private let loopMoves: [(String, String)] = [
        ("pulse", "Pulse"), ("heartbeat", "Heartbeat"), ("float", "Float"),
        ("wiggle", "Wiggle"), ("sway", "Sway"), ("jitter", "Jitter"),
        ("spin", "Spin"), ("flicker", "Flicker"), ("breathe", "Breathe")
    ]

    public init(clip: Clip, onCommit: @escaping ([String: JSONValue]) -> Void, onClose: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onClose = onClose
        let m = clip.motion ?? .object([:])
        self._motion = State(initialValue: m)
        self._durationSlider = State(initialValue: m.optObject("in")?.optDouble("seconds", 0.5) ?? 0.5)
    }

    private var currentKind: String? {
        motion.optObject(phase.rawValue)?.optNonBlankString("kind")
    }

    private var maxSeconds: Double {
        phase == .loop ? 4.0 : min(max(clip.duration / 2.0, 0.1), 3.0)
    }

    private func sendMotion(_ updated: JSONValue) {
        let hasAny = Phase.allCases.contains { updated.optObject($0.rawValue)?.optNonBlankString("kind") != nil }
        onCommit(["motion": hasAny ? updated : .null])
    }

    public var body: some View {
        ToolPanel(title: "Animation", onClose: onClose, onConfirm: onClose) {
            HStack(spacing: 8) {
                ForEach(Phase.allCases) { p in
                    let hasMove = motion.optObject(p.rawValue)?.optNonBlankString("kind") != nil
                    ChoiceChip(text: hasMove ? "\(p.label) •" : p.label, selected: phase == p) {
                        phase = p
                        let def = p == .loop ? 1.0 : 0.5
                        durationSlider = motion.optObject(p.rawValue)?.optDouble("seconds", def) ?? def
                    }
                }
            }
            PanelLabel(phase.subtitle)

            let moves = phase == .loop ? loopMoves : inOutMoves
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ChoiceChip(text: "None", selected: currentKind == nil) {
                        motion[phase.rawValue] = .null
                        sendMotion(motion)
                    }
                    ForEach(moves, id: \.0) { id, label in
                        ChoiceChip(text: label, selected: currentKind == id) {
                            let def = phase == .loop ? 1.0 : 0.5
                            let secs = min(motion.optObject(phase.rawValue)?.optDouble("seconds", def) ?? def, maxSeconds)
                            durationSlider = secs
                            var entry: [String: JSONValue] = ["kind": .string(id), "seconds": .number(secs)]
                            if phase == .loop {
                                let amt = motion.optObject("loop")?.optDouble("amount", 1.0) ?? 1.0
                                entry["amount"] = .number(amt)
                            }
                            motion[phase.rawValue] = .object(entry)
                            sendMotion(motion)
                        }
                    }
                }
            }

            if currentKind != nil {
                ValueSlider(
                    label: phase == .loop ? "One lap" : "Length",
                    value: $durationSlider,
                    range: 0.1...max(0.11, maxSeconds),
                    describe: { String(format: "%.1fs", $0) },
                    onEditingChanged: { editing in
                        if !editing, var entry = motion.optObject(phase.rawValue) {
                            entry["seconds"] = .number(durationSlider)
                            motion[phase.rawValue] = entry
                            sendMotion(motion)
                        }
                    }
                )
            }
        }
    }
}

// MARK: - 12. Cover Panel

public struct CoverPanel: View {
    public let hasCover: Bool
    public let coverImage: UIImage?
    public let onUseCurrentFrame: () -> Void
    public let onPickPhoto: () -> Void
    public let onReset: () -> Void
    public let onClose: () -> Void

    public var body: some View {
        ToolPanel(title: "Cover", onClose: onClose, onConfirm: onClose) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: Radii.sm)
                        .fill(ConcatColors.launchRaised)
                        .frame(width: 72, height: 72)
                    if let coverImage {
                        Image(uiImage: coverImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: Radii.sm))
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 24))
                            .foregroundColor(ConcatColors.fgDim)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    PanelLabel(hasCover ? "Shown on the project's card." : "A frame early in the edit, until you choose one.")
                    HStack(spacing: 8) {
                        AccentButton(text: "This frame", systemImage: "film", height: 34, action: onUseCurrentFrame)
                        GhostButton(text: "From photos", systemImage: "photo", height: 34, action: onPickPhoto)
                    }
                    if hasCover {
                        GhostButton(text: "Use the edit's", systemImage: "arrow.counterclockwise", height: 32, action: onReset)
                    }
                }
            }
        }
    }
}

// MARK: - 13. Stickers Panel

public struct StickersPanel: View {
    public let shapes: [ShapeCard]
    public let onAdd: (ShapeCard, String) -> Void
    public let onClose: () -> Void

    private static let labels: [String: (name: String, symbol: String)] = [
        "square": ("Square", "square"),
        "rounded": ("Rounded", "app"),
        "circle": ("Circle", "circle"),
        "ring": ("Ring", "circle.circle"),
        "triangle": ("Triangle", "triangle"),
        "pentagon": ("Pentagon", "pentagon"),
        "polygon": ("Hexagon", "hexagon"),
        "star": ("Star", "star"),
        "heart": ("Heart", "heart"),
        "pill": ("Pill", "capsule"),
        "parallelogram": ("Parallelogram", "skew"),
        "trapezoid": ("Trapezoid", "trapezoid.and.line.horizontal"),
        "line": ("Line", "line.diagonal"),
        "arrow": ("Arrow", "arrow.right"),
        "double-arrow": ("Double arrow", "arrow.left.and.right")
    ]

    public var body: some View {
        ToolPanel(title: "Stickers", onClose: onClose, onConfirm: onClose) {
            if shapes.isEmpty {
                PanelLabel("The stickers are on their way.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shapes) { card in
                            let meta = Self.labels[card.id] ?? (card.id.capitalized, "seal")
                            Button {
                                onAdd(card, meta.name)
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: Radii.sm)
                                            .fill(ConcatColors.raised)
                                            .frame(width: 52, height: 52)
                                        Image(systemName: meta.symbol)
                                            .font(.system(size: 24, weight: .medium))
                                            .foregroundColor(ConcatColors.fg)
                                    }
                                    Text(meta.name)
                                        .font(ConcatType.caption)
                                        .foregroundColor(ConcatColors.fgMuted)
                                        .lineLimit(1)
                                }
                                .frame(width: 64)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

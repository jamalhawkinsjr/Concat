// SPDX-License-Identifier: AGPL-3.0-or-later

import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Reusable Buttons & Controls

public struct IconAction: View {
    public let systemName: String
    public let label: String
    public var enabled: Bool = true
    public var tint: Color = ConcatColors.fg
    public var size: CGFloat = 20
    public var box: CGFloat = 40
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundColor(tint)
                .frame(width: box, height: box)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1.0 : 0.35)
        .accessibilityLabel(label)
    }
}

public struct AccentButton: View {
    public let text: String
    public var systemImage: String? = nil
    public var enabled: Bool = true
    public var height: CGFloat = 40
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                }
                Text(text)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(enabled ? ConcatColors.onAccent : ConcatColors.fgDim)
            .padding(.horizontal, 16)
            .frame(height: height)
            .background(Capsule().fill(enabled ? ConcatColors.accent : ConcatColors.raised))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

public struct GhostButton: View {
    public let text: String
    public var systemImage: String? = nil
    public var enabled: Bool = true
    public var height: CGFloat = 40
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .medium))
                }
                Text(text)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundColor(ConcatColors.fg)
            .padding(.horizontal, 16)
            .frame(height: height)
            .background(Capsule().fill(ConcatColors.raised))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1.0 : 0.4)
    }
}

public struct ChoiceChip: View {
    public let text: String
    public let selected: Bool
    public var enabled: Bool = true
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            Text(text)
                .font(ConcatType.label)
                .foregroundColor(selected ? ConcatColors.accent : ConcatColors.fg)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(
                    Capsule()
                        .fill(selected ? ConcatColors.accentSoft : ConcatColors.raised)
                )
                .overlay(
                    Capsule()
                        .stroke(selected ? ConcatColors.accent : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1.0 : 0.4)
    }
}

public struct ValueSlider: View {
    public let label: String
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public var step: Double? = nil
    public let describe: (Double) -> String
    public var onEditingChanged: ((Bool) -> Void)? = nil

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.fgMuted)
                Spacer()
                Text(describe(value))
                    .font(ConcatType.timecode)
                    .foregroundColor(ConcatColors.accent)
            }
            if let step, step > 0 {
                Slider(
                    value: $value,
                    in: range,
                    step: step,
                    onEditingChanged: { editing in onEditingChanged?(editing) }
                )
                .tint(ConcatColors.accent)
            } else {
                Slider(
                    value: $value,
                    in: range,
                    onEditingChanged: { editing in onEditingChanged?(editing) }
                )
                .tint(ConcatColors.accent)
            }
        }
    }
}

public struct ToolButton: View {
    public let systemImage: String
    public let label: String
    public var active: Bool = false
    public var enabled: Bool = true
    public var width: CGFloat = 64
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(active ? ConcatColors.accent : ConcatColors.fg)
                Text(label)
                    .font(ConcatType.caption)
                    .foregroundColor(active ? ConcatColors.accent : ConcatColors.fgMuted)
                    .lineLimit(1)
            }
            .frame(minWidth: width, maxHeight: .infinity)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1.0 : 0.35)
    }
}

public struct PanelLabel: View {
    public let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(ConcatType.label)
            .foregroundColor(ConcatColors.fgMuted)
    }
}

public struct ToolPanel<Actions: View, Content: View>: View {
    public let title: String
    public let onClose: () -> Void
    public var onConfirm: (() -> Void)? = nil
    public var scroll: Bool = true
    @ViewBuilder public let actions: () -> Actions
    @ViewBuilder public let content: () -> Content

    public init(
        title: String,
        onClose: @escaping () -> Void,
        onConfirm: (() -> Void)? = nil,
        scroll: Bool = true,
        @ViewBuilder actions: @escaping () -> Actions = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.onClose = onClose
        self.onConfirm = onConfirm
        self.scroll = scroll
        self.actions = actions
        self.content = content
    }

    public var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(ConcatColors.lineStrong)
                .frame(width: 36, height: 4)
                .padding(.top, 8)
                .padding(.bottom, 4)

            HStack(spacing: 8) {
                IconAction(systemName: "xmark", label: "Close", size: 18, box: 36, action: onClose)
                Text(title)
                    .font(ConcatType.heading)
                    .foregroundColor(ConcatColors.fg)
                    .lineLimit(1)
                Spacer(minLength: 4)
                actions()
                if let onConfirm {
                    Button(action: onConfirm) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(ConcatColors.onAccent)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(ConcatColors.accent))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Confirm")
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 12)

            if scroll {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        content()
                        Spacer().frame(height: 8)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedCorners(radius: Radii.xl, corners: [.topLeft, .topRight])
                .fill(ConcatColors.launchPanel)
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(
            RoundedCorners(radius: Radii.xl, corners: [.topLeft, .topRight])
                .stroke(ConcatColors.line, lineWidth: 1)
                .ignoresSafeArea(edges: .bottom)
        )
        .contentShape(Rectangle())
    }
}

public struct RoundedCorners: Shape {
    public var radius: CGFloat
    public var corners: UIRectCorner

    public init(radius: CGFloat, corners: UIRectCorner) {
        self.radius = radius
        self.corners = corners
    }

    public func path(in rect: CGRect) -> Path {
        let bezier = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(bezier.cgPath)
    }
}

// MARK: - SheetParts (ModelPicker & JobProgress)

public struct ModelPickerView: View {
    public let models: [ModelInfo]
    public let selectedId: String?
    public let downloads: [String: ModelDownload]
    public let onSelect: (ModelInfo) -> Void
    public let onDownload: (ModelInfo) -> Void

    public var body: some View {
        if models.isEmpty {
            Text("No models on offer.")
                .font(ConcatType.label)
                .foregroundColor(ConcatColors.fgMuted)
        } else {
            VStack(spacing: 6) {
                ForEach(models) { model in
                    let picked = model.id == selectedId
                    let dl = downloads[model.id]
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.label)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(ConcatColors.fg)
                                Text(modelFacts(model))
                                    .font(ConcatType.caption)
                                    .foregroundColor(ConcatColors.fgMuted)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if let dl {
                                Text(dl.unpacking ? "Unpacking" : "\(Int(dl.fraction * 100))%")
                                    .font(ConcatType.label)
                                    .foregroundColor(ConcatColors.accent)
                            } else if !model.downloaded {
                                Button("Download") { onDownload(model) }
                                    .font(ConcatType.label)
                                    .foregroundColor(ConcatColors.fg)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().stroke(ConcatColors.lineStrong, lineWidth: 1))
                            } else if picked {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(ConcatColors.accent)
                            }
                        }
                        if let dl {
                            ProgressView(value: dl.unpacking ? nil : dl.fraction)
                                .tint(ConcatColors.accent)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: Radii.md)
                            .fill(picked ? ConcatColors.raised : ConcatColors.launchRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Radii.md)
                            .stroke(picked ? ConcatColors.accent : ConcatColors.line, lineWidth: picked ? 1.5 : 1)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if model.downloaded {
                            onSelect(model)
                        }
                    }
                }
            }
        }
    }

    private func modelFacts(_ model: ModelInfo) -> String {
        var parts: [String] = []
        if !model.blurb.isEmpty { parts.append(model.blurb) }
        parts.append(sizeLabel(model.sizeBytes))
        if model.englishOnly { parts.append("English only") }
        return parts.joined(separator: " · ")
    }
}

public struct JobProgressView: View {
    public let stage: String
    public let fraction: Double

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if fraction > 0 {
                ProgressView(value: min(max(fraction, 0), 1))
                    .tint(ConcatColors.accent)
                Text("\(stage.capitalized) \(Int(fraction * 100))%")
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.fgMuted)
            } else {
                ProgressView()
                    .tint(ConcatColors.accent)
                Text(stage.capitalized)
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.fgMuted)
            }
        }
    }
}

// MARK: - Native iOS Pickers & Share Sheet

public struct DocumentPicker: UIViewControllerRepresentable {
    public let contentTypes: [UTType]
    public let allowsMultipleSelection: Bool
    public let onPick: ([URL]) -> Void

    public func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        controller.allowsMultipleSelection = allowsMultipleSelection
        controller.delegate = context.coordinator
        return controller
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}

public struct ShareSheet: UIViewControllerRepresentable {
    public let items: [Any]

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Copies a selected photo/video/file URL into the app's private media directory
/// with a unique timestamp prefix so the Rust engine can always read it directly.
public func copyMediaToLocalDir(_ sourceURL: URL, mediaDir: URL) throws -> URL {
    try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
    let accessed = sourceURL.startAccessingSecurityScopedResource()
    defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
    let stamp = Int64(Date().timeIntervalSince1970 * 1000)
    let baseName = sourceURL.lastPathComponent.isEmpty ? "media.bin" : sourceURL.lastPathComponent
    let dest = mediaDir.appendingPathComponent("\(stamp)-\(baseName)")
    if FileManager.default.fileExists(atPath: dest.path) {
        try FileManager.default.removeItem(at: dest)
    }
    try FileManager.default.copyItem(at: sourceURL, to: dest)
    return dest
}

public struct PhotoVideoPicker: UIViewControllerRepresentable {
    public let filter: PHPickerFilter
    public let selectionLimit: Int
    public let mediaDir: URL
    public let onPick: ([URL]) -> Void

    public func makeCoordinator() -> Coordinator {
        Coordinator(mediaDir: mediaDir, onPick: onPick)
    }

    public func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = filter
        config.selectionLimit = selectionLimit
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let mediaDir: URL
        let onPick: ([URL]) -> Void

        init(mediaDir: URL, onPick: @escaping ([URL]) -> Void) {
            self.mediaDir = mediaDir
            self.onPick = onPick
        }

        public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else {
                onPick([])
                return
            }
            let group = DispatchGroup()
            let lock = NSLock()
            var copied: [(Int, URL)] = []

            for (index, result) in results.enumerated() {
                let provider = result.itemProvider
                let typeId: String
                if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    typeId = UTType.movie.identifier
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    typeId = UTType.image.identifier
                } else {
                    continue
                }
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: typeId) { [mediaDir] url, _ in
                    defer { group.leave() }
                    guard let url else { return }
                    if let local = try? copyMediaToLocalDir(url, mediaDir: mediaDir) {
                        lock.lock()
                        copied.append((index, local))
                        lock.unlock()
                    }
                }
            }

            group.notify(queue: .main) {
                let sorted = copied.sorted { $0.0 < $1.0 }.map(\.1)
                self.onPick(sorted)
            }
        }
    }
}

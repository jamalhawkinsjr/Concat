// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

public struct SettingsView: View {
    private let api: ConcatApi
    @ObservedObject private var models: ModelStore
    private let logsDir: URL
    private let onBack: () -> Void

    @State private var version: VersionInfo? = nil
    @State private var copied = false
    @State private var deletingModel: ModelInfo? = nil
    @State private var shareLogURL: URL? = nil
    @State private var noLogFound = false

    public init(api: ConcatApi, models: ModelStore, logsDir: URL, onBack: @escaping () -> Void) {
        self.api = api
        self.models = models
        self.logsDir = logsDir
        self.onBack = onBack
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                IconAction(systemName: "chevron.left", label: "Back", action: onBack)
                Text("Settings")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(ConcatColors.fg)
                Spacer()
            }
            .frame(height: 52)
            .padding(.horizontal, 8)
            .background(ConcatColors.page)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Language
                    VStack(alignment: .leading, spacing: 8) {
                        PanelLabel("Language")
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            HStack {
                                Text(Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? "System language")
                                    .font(ConcatType.body)
                                    .foregroundColor(ConcatColors.fg)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(ConcatColors.fgMuted)
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchPanel))
                        }
                        .buttonStyle(.plain)
                    }

                    // Captions models
                    VStack(alignment: .leading, spacing: 8) {
                        PanelLabel("Captions models")
                        if !models.loaded {
                            Text("Loading...")
                                .font(ConcatType.body)
                                .foregroundColor(ConcatColors.fgMuted)
                        } else {
                            ForEach(models.info.transcribers) { item in
                                SettingsModelRow(
                                    info: item,
                                    download: models.downloads[item.id],
                                    onDownload: { models.download(item) },
                                    onDelete: { deletingModel = item }
                                )
                            }
                        }
                    }

                    // Read aloud models
                    VStack(alignment: .leading, spacing: 8) {
                        PanelLabel("Read aloud models")
                        if !models.loaded {
                            Text("Loading...")
                                .font(ConcatType.body)
                                .foregroundColor(ConcatColors.fgMuted)
                        } else {
                            ForEach(models.info.speech) { item in
                                SettingsModelRow(
                                    info: item,
                                    download: models.downloads[item.id],
                                    onDownload: { models.download(item) },
                                    onDelete: { deletingModel = item }
                                )
                            }
                        }
                    }

                    // About
                    VStack(alignment: .leading, spacing: 8) {
                        PanelLabel("About")
                        VStack(alignment: .leading, spacing: 10) {
                            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.15"
                            let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
                            HStack {
                                Text("App")
                                    .font(ConcatType.body)
                                    .foregroundColor(ConcatColors.fgMuted)
                                Spacer()
                                Text("\(appVersion) (\(buildNumber))")
                                    .font(ConcatType.body)
                                    .foregroundColor(ConcatColors.fg)
                            }
                            if let version {
                                HStack {
                                    Text("Engine")
                                        .font(ConcatType.body)
                                        .foregroundColor(ConcatColors.fgMuted)
                                    Spacer()
                                    Text("\(version.concat) · API \(version.apiVersion)")
                                        .font(ConcatType.label)
                                        .foregroundColor(ConcatColors.fg)
                                }
                            }
                            Button(copied ? "Copied" : "Copy details") {
                                UIPasteboard.general.string = diagnosticDetails(appVersion: appVersion, build: buildNumber)
                                copied = true
                            }
                            .font(ConcatType.label.weight(.semibold))
                            .foregroundColor(ConcatColors.accent)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchPanel))
                    }

                    // Share Log
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            if let newest = newestLogFile() {
                                noLogFound = false
                                shareLogURL = newest
                            } else {
                                noLogFound = true
                            }
                        } label: {
                            Text("Share log")
                                .font(ConcatType.body.weight(.medium))
                                .foregroundColor(ConcatColors.fg)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: Radii.md)
                                        .stroke(ConcatColors.lineStrong, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)

                        if noLogFound {
                            Text("No log file found yet.")
                                .font(ConcatType.caption)
                                .foregroundColor(ConcatColors.fgMuted)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .background(ConcatColors.page.ignoresSafeArea())
        .onAppear {
            models.refresh()
            Task {
                version = try? await api.version()
            }
        }
        .alert("Delete model?", isPresented: Binding(
            get: { deletingModel != nil },
            set: { if !$0 { deletingModel = nil } }
        )) {
            Button("Keep", role: .cancel) { deletingModel = nil }
            Button("Delete", role: .destructive) {
                if let m = deletingModel { models.delete(m) }
                deletingModel = nil
            }
        } message: {
            if let m = deletingModel {
                Text("Remove \(m.label) (\(sizeLabel(m.sizeBytes)))? You can download it again later.")
            }
        }
        .alert("Models", isPresented: Binding(
            get: { models.error != nil },
            set: { if !$0 { models.dismissError() } }
        )) {
            Button("OK") { models.dismissError() }
        } message: {
            Text(models.error ?? "")
        }
        .sheet(isPresented: Binding(
            get: { shareLogURL != nil },
            set: { if !$0 { shareLogURL = nil } }
        )) {
            if let url = shareLogURL {
                ShareSheet(items: [url])
            }
        }
    }

    private func diagnosticDetails(appVersion: String, build: String) -> String {
        let device = UIDevice.current
        return """
        Concat \(appVersion) (\(build))
        Engine \(version?.concat ?? "?"), API \(version?.apiVersion ?? "?")
        \(device.model), \(device.systemName) \(device.systemVersion)
        Arch arm64
        """
    }

    private func newestLogFile() -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: logsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        return entries
            .filter { $0.pathExtension.lowercased() == "log" }
            .sorted {
                let d0 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let d1 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return d0 > d1
            }
            .first
    }
}

private struct SettingsModelRow: View {
    let info: ModelInfo
    let download: ModelDownload?
    let onDownload: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.label)
                        .font(ConcatType.body.weight(.medium))
                        .foregroundColor(ConcatColors.fg)
                    Text(facts)
                        .font(ConcatType.caption)
                        .foregroundColor(ConcatColors.fgMuted)
                }
                Spacer()
                if let download {
                    Text(download.unpacking ? "Unpacking" : "\(Int(download.fraction * 100))%")
                        .font(ConcatType.label)
                        .foregroundColor(ConcatColors.accent)
                } else if info.downloaded && info.sizeBytes > 0 {
                    Button("Delete", action: onDelete)
                        .font(ConcatType.label)
                        .foregroundColor(ConcatColors.fg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().stroke(ConcatColors.lineStrong, lineWidth: 1))
                } else if info.downloaded {
                    Text("Ready")
                        .font(ConcatType.label)
                        .foregroundColor(ConcatColors.fgMuted)
                } else {
                    Button("Download", action: onDownload)
                        .font(ConcatType.label)
                        .foregroundColor(ConcatColors.fg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().stroke(ConcatColors.lineStrong, lineWidth: 1))
                }
            }
            if let download {
                ProgressView(value: download.unpacking ? nil : download.fraction)
                    .tint(ConcatColors.accent)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchPanel))
    }

    private var facts: String {
        var parts: [String] = []
        if !info.blurb.isEmpty { parts.append(info.blurb) }
        parts.append(sizeLabel(info.sizeBytes))
        if info.englishOnly { parts.append("English only") }
        return parts.joined(separator: " · ")
    }
}

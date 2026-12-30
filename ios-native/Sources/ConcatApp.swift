// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

@MainActor
public final class AppContainer: ObservableObject {
    public let configDir: URL
    public let dataDir: URL
    public let projectsDir: URL
    public let mediaDir: URL
    public let exportsDir: URL
    public let logsDir: URL

    public let engineFailure: Error?
    public let api: ConcatApi?
    public let exports: ExportManager?
    public let models: ModelStore?
    public let mediaCache: MediaCache?

    public init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory

        self.configDir = appSupport.appendingPathComponent("app.concat.editor", isDirectory: true)
        self.dataDir = caches.appendingPathComponent("app.concat.editor", isDirectory: true)
        self.projectsDir = docs.appendingPathComponent("Concat", isDirectory: true)
        self.mediaDir = docs.appendingPathComponent("Imported", isDirectory: true)
        self.exportsDir = docs.appendingPathComponent("Exports", isDirectory: true)
        self.logsDir = self.dataDir.appendingPathComponent("logs", isDirectory: true)

        try? fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: exportsDir, withIntermediateDirectories: true)

        do {
            let bridge = try NativeEngineBridge(configDir: configDir, dataDir: dataDir)
            let api = ConcatApi(engine: bridge)
            self.engineFailure = nil
            self.api = api
            self.exports = ExportManager(api: api, exportsDir: exportsDir)
            self.models = ModelStore(api: api)
            self.mediaCache = MediaCache(api: api)
        } catch {
            self.engineFailure = error
            self.api = nil
            self.exports = nil
            self.models = nil
            self.mediaCache = nil
        }
    }
}

@main
public struct ConcatApp: App {
    @StateObject private var container = AppContainer()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(container)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var container: AppContainer

    @State private var openPath: String? = nil
    @State private var startTool: String? = nil
    @State private var sessionCounter: Int = 0
    @State private var showSettings: Bool = false

    var body: some View {
        ZStack {
            ConcatColors.page.ignoresSafeArea()

            if let failure = container.engineFailure {
                EngineFailedView(error: failure)
            } else if let api = container.api,
                      let exports = container.exports,
                      let models = container.models,
                      let mediaCache = container.mediaCache {
                if let path = openPath {
                    EditorScreen(
                        projectPath: path,
                        sessionId: sessionCounter,
                        startTool: startTool,
                        api: api,
                        exports: exports,
                        models: models,
                        mediaCache: mediaCache,
                        mediaDir: container.mediaDir,
                        onClosed: {
                            openPath = nil
                            startTool = nil
                        }
                    )
                    .id("\(path)-\(sessionCounter)")
                } else if showSettings {
                    SettingsView(
                        api: api,
                        models: models,
                        logsDir: container.logsDir,
                        onBack: { showSettings = false }
                    )
                } else {
                    ProjectsView(
                        api: api,
                        projectsDir: container.projectsDir,
                        mediaDir: container.mediaDir,
                        onOpenProject: { path, tool in
                            sessionCounter += 1
                            startTool = tool
                            openPath = path
                        },
                        onOpenSettings: {
                            showSettings = true
                        }
                    )
                }
            }
        }
    }
}

struct EngineFailedView: View {
    let error: Error

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundColor(ConcatColors.danger)
            Text("Concat could not start")
                .font(ConcatType.title)
                .foregroundColor(ConcatColors.fg)
            Text(error.localizedDescription)
                .font(ConcatType.body)
                .foregroundColor(ConcatColors.fgMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ConcatColors.page.ignoresSafeArea())
    }
}

// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

public enum ProjectAspect: String, CaseIterable, Identifiable {
    case portrait = "9:16"
    case landscape = "16:9"
    case square = "1:1"

    public var id: String { rawValue }
    public var width: Int {
        switch self {
        case .portrait: return 1080
        case .landscape: return 1920
        case .square: return 1080
        }
    }
    public var height: Int {
        switch self {
        case .portrait: return 1920
        case .landscape: return 1080
        case .square: return 1080
        }
    }
}

public struct ProjectCard: Identifiable, Equatable {
    public var id: String { info.path }
    public let info: ProjectInfo
    public let thumbnail: UIImage?
    public let duration: Double?
    public let bytes: Int64
}

@MainActor
public final class ProjectsViewModel: ObservableObject {
    @Published public private(set) var projects: [ProjectCard] = []
    @Published public private(set) var loading: Bool = false
    @Published public var message: String? = nil

    private let api: ConcatApi
    private let projectsDir: URL

    public init(api: ConcatApi, projectsDir: URL) {
        self.api = api
        self.projectsDir = projectsDir
    }

    public func reload() {
        loading = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.loading = false }
            do {
                let raw = try await self.api.listProjects()
                let cards: [ProjectCard] = await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    var result: [ProjectCard] = []
                    for info in raw {
                        var isDir: ObjCBool = false
                        guard fm.fileExists(atPath: info.path, isDirectory: &isDir), isDir.boolValue else {
                            continue
                        }
                        let folder = URL(fileURLWithPath: info.path, isDirectory: true)
                        let thumbURL = folder.appendingPathComponent(".concat-thumb.png")
                        let thumb = UIImage(contentsOfFile: thumbURL.path)

                        var duration: Double? = nil
                        let cardURL = folder.appendingPathComponent(".concat-card.json")
                        if let text = try? String(contentsOf: cardURL, encoding: .utf8),
                           let parsed = try? JSONValue.parse(text),
                           let d = parsed["duration"]?.doubleValue, d > 0 {
                            duration = d
                        }

                        let bytes = Self.folderSize(folder)
                        result.append(ProjectCard(info: info, thumbnail: thumb, duration: duration, bytes: bytes))
                    }
                    return result
                }.value
                self.projects = cards
            } catch {
                self.message = error.localizedDescription
            }
        }
    }

    public func create(name: String, aspect: ProjectAspect, onOpen: @escaping (String) -> Void) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Untitled" : trimmed
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let path = try await self.api.createProject(
                    location: self.projectsDir.path,
                    name: finalName,
                    width: aspect.width,
                    height: aspect.height,
                    fps: 30
                )
                onOpen(path)
            } catch {
                self.message = error.localizedDescription
            }
        }
    }

    public func rename(_ project: ProjectInfo, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.api.openProject(project.path)
                try await self.api.renameProject(project.path, name: trimmed)
                try? await self.api.closeProject(project.path, save: false)
                self.reload()
            } catch {
                self.message = error.localizedDescription
            }
        }
    }

    public func duplicate(_ project: ProjectInfo) {
        let existingNames = Set(projects.map { $0.info.name.lowercased() })
        var candidate = "\(project.name) Copy"
        var n = 2
        while existingNames.contains(candidate.lowercased()) {
            candidate = "\(project.name) Copy \(n)"
            n += 1
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _.-"))
        let safeFolder = String(candidate.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let srcURL = URL(fileURLWithPath: project.path)
        let parent = srcURL.deletingLastPathComponent()
        var dstURL = parent.appendingPathComponent(safeFolder)
        var suffix = 2
        while FileManager.default.fileExists(atPath: dstURL.path) {
            dstURL = parent.appendingPathComponent("\(safeFolder)-\(suffix)")
            suffix += 1
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.copyItem(at: srcURL, to: dstURL)
                }.value
                _ = try await self.api.openProject(dstURL.path)
                try await self.api.renameProject(dstURL.path, name: candidate)
                try? await self.api.closeProject(dstURL.path, save: false)
                self.reload()
            } catch {
                self.message = error.localizedDescription
            }
        }
    }

    public func saveTemplate(_ project: ProjectInfo) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.api.openProject(project.path)
                let saved: TemplateCard
                do {
                    saved = try await self.api.saveTemplate(project.path, name: project.name)
                } catch {
                    try? await self.api.closeProject(project.path, save: false)
                    throw error
                }
                try? await self.api.closeProject(project.path, save: false)
                if saved.slots.isEmpty {
                    self.message = "Saved \"\(saved.name)\" as a template. Tip: mark clips as Template slots in the editor so they can be swapped quickly."
                } else {
                    self.message = "Saved template \"\(saved.name)\" with \(saved.slots.count) slot(s)."
                }
            } catch {
                self.message = error.localizedDescription
            }
        }
    }

    public func delete(_ project: ProjectInfo) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.api.closeProject(project.path, save: false)
            try? FileManager.default.removeItem(atPath: project.path)
            self.reload()
        }
    }

    private nonisolated static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}

public struct ProjectsView: View {
    private let api: ConcatApi
    private let projectsDir: URL
    private let mediaDir: URL
    private let onOpenProject: (String, String?) -> Void
    private let onOpenSettings: () -> Void

    @StateObject private var model: ProjectsViewModel

    @State private var showSearch = false
    @State private var query = ""
    @State private var newProjectTool: String? = nil
    @State private var showNewProject = false
    @State private var newProjectName = ""
    @State private var newProjectAspect: ProjectAspect = .portrait

    @State private var showTemplates = false
    @State private var renaming: ProjectInfo? = nil
    @State private var renameText = ""
    @State private var deleting: ProjectInfo? = nil

    public init(
        api: ConcatApi,
        projectsDir: URL,
        mediaDir: URL,
        onOpenProject: @escaping (String, String?) -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.api = api
        self.projectsDir = projectsDir
        self.mediaDir = mediaDir
        self.onOpenProject = onOpenProject
        self.onOpenSettings = onOpenSettings
        self._model = StateObject(wrappedValue: ProjectsViewModel(api: api, projectsDir: projectsDir))
    }

    private var filtered: [ProjectCard] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return model.projects }
        return model.projects.filter { $0.info.name.localizedCaseInsensitiveContains(q) }
    }

    public var body: some View {
        GeometryReader { geo in
            let cols = max(2, Int(geo.size.width / 200))
            let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: cols)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Header
                    HStack {
                        Text("Concat")
                            .font(ConcatType.display)
                            .foregroundColor(ConcatColors.fg)
                        Spacer()
                        IconAction(systemName: "gearshape", label: "Settings", action: onOpenSettings)
                    }

                    // New Project Hero Card
                    Button {
                        openNewProjectDialog(tool: nil)
                    } label: {
                        HStack(spacing: 16) {
                            ZStack {
                                Circle()
                                    .fill(ConcatColors.accent)
                                    .frame(width: 56, height: 56)
                                Image(systemName: "plus")
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundColor(ConcatColors.onAccent)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("New project")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundColor(ConcatColors.fg)
                                Text("Start editing video, audio, captions and effects")
                                    .font(ConcatType.label)
                                    .foregroundColor(ConcatColors.fgMuted)
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, minHeight: 112)
                        .background(
                            RoundedRectangle(cornerRadius: Radii.xl)
                                .fill(ConcatColors.launchRaised)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Radii.xl)
                                .stroke(ConcatColors.line, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    // Quick Actions Row
                    HStack(spacing: 10) {
                        QuickActionCard(icon: "captions.bubble", title: "Auto Captions") {
                            openNewProjectDialog(tool: "captions")
                        }
                        QuickActionCard(icon: "waveform", title: "Text to Speech") {
                            openNewProjectDialog(tool: "speech")
                        }
                        QuickActionCard(icon: "square.grid.2x2", title: "Templates") {
                            showTemplates = true
                        }
                    }

                    // Projects Section Header
                    HStack(spacing: 8) {
                        Text("Projects")
                            .font(ConcatType.title)
                            .foregroundColor(ConcatColors.fg)
                        if !model.projects.isEmpty {
                            Text("\(model.projects.count)")
                                .font(ConcatType.badge)
                                .foregroundColor(ConcatColors.fgMuted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(ConcatColors.raised))
                        }
                        Spacer()
                        IconAction(
                            systemName: showSearch ? "xmark" : "magnifyingglass",
                            label: showSearch ? "Close search" : "Search projects",
                            size: 18,
                            box: 36
                        ) {
                            showSearch.toggle()
                            if !showSearch { query = "" }
                        }
                    }
                    .padding(.top, 4)

                    if showSearch {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundColor(ConcatColors.fgMuted)
                            TextField("Search projects", text: $query)
                                .font(ConcatType.body)
                                .foregroundColor(ConcatColors.fg)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchField))
                    }

                    if filtered.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "film.stack")
                                .font(.system(size: 32))
                                .foregroundColor(ConcatColors.fgDim)
                            Text(model.projects.isEmpty ? "No projects yet. Tap New project to begin." : "No matching projects.")
                                .font(ConcatType.body)
                                .foregroundColor(ConcatColors.fgMuted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(filtered) { card in
                                ProjectTile(
                                    card: card,
                                    onTap: { onOpenProject(card.info.path, nil) },
                                    onRename: {
                                        renaming = card.info
                                        renameText = card.info.name
                                    },
                                    onDuplicate: { model.duplicate(card.info) },
                                    onSaveTemplate: { model.saveTemplate(card.info) },
                                    onDelete: { deleting = card.info }
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(ConcatColors.page.ignoresSafeArea())
        }
        .onAppear { model.reload() }
        .sheet(isPresented: $showNewProject) {
            NewProjectDialog(
                name: $newProjectName,
                aspect: $newProjectAspect,
                onCancel: { showNewProject = false },
                onCreate: {
                    let tool = newProjectTool
                    showNewProject = false
                    model.create(name: newProjectName, aspect: newProjectAspect) { path in
                        onOpenProject(path, tool)
                    }
                }
            )
            .presentationDetents([.height(290)])
        }
        .sheet(isPresented: $showTemplates) {
            TemplatesSheet(
                api: api,
                projectsDir: projectsDir,
                mediaDir: mediaDir,
                onOpen: { path in
                    showTemplates = false
                    onOpenProject(path, nil)
                }
            )
            .presentationDetents([.medium, .large])
        }
        .alert("Rename project", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("Project name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let p = renaming { model.rename(p, to: renameText) }
                renaming = nil
            }
        }
        .alert("Delete project?", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        )) {
            Button("Cancel", role: .cancel) { deleting = nil }
            Button("Delete", role: .destructive) {
                if let p = deleting { model.delete(p) }
                deleting = nil
            }
        } message: {
            Text("This removes \"\(deleting?.name ?? "")\" and its files from this device.")
        }
        .alert("Concat", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }

    private func openNewProjectDialog(tool: String?) {
        let fmt = DateFormatter()
        fmt.dateFormat = "MMM d HH.mm"
        newProjectName = "Project \(fmt.string(from: Date()))"
        newProjectAspect = .portrait
        newProjectTool = tool
        showNewProject = true
    }
}

private struct QuickActionCard: View {
    let icon: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(ConcatColors.accent)
                Text(title)
                    .font(ConcatType.caption)
                    .foregroundColor(ConcatColors.fg)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 84)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: Radii.lg).fill(ConcatColors.launchPanel))
            .overlay(RoundedRectangle(cornerRadius: Radii.lg).stroke(ConcatColors.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct ProjectTile: View {
    let card: ProjectCard
    let onTap: () -> Void
    let onRename: () -> Void
    let onDuplicate: () -> Void
    let onSaveTemplate: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                if let thumb = card.thumbnail {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                } else {
                    ConcatColors.launchRaised
                    Image(systemName: "film")
                        .font(.system(size: 28))
                        .foregroundColor(ConcatColors.fgDim)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .aspectRatio(0.92, contentMode: .fit)
            .clipped()
            .overlay(alignment: .topLeading) {
                Text(shortFileSize(card.bytes))
                    .font(ConcatType.badge)
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .padding(6)
            }
            .overlay(alignment: .bottomTrailing) {
                if let dur = card.duration {
                    Text(secondsLabel(dur))
                        .font(ConcatType.badge.monospacedDigit())
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.65)))
                        .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button { onRename() } label: { Label("Rename", systemImage: "pencil") }
                    Button { onDuplicate() } label: { Label("Duplicate", systemImage: "doc.on.doc") }
                    Button { onSaveTemplate() } label: { Label("Save as template", systemImage: "square.grid.2x2") }
                    Divider()
                    Button(role: .destructive) { onDelete() } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radii.md))
            .overlay(RoundedRectangle(cornerRadius: Radii.md).stroke(ConcatColors.line, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            Text(card.info.name)
                .font(ConcatType.body.weight(.medium))
                .foregroundColor(ConcatColors.fg)
                .lineLimit(1)

            let rel = relativeOpenedLabel(card.info.openedAt)
            if !rel.isEmpty {
                Text(rel)
                    .font(ConcatType.caption)
                    .foregroundColor(ConcatColors.fgMuted)
                    .lineLimit(1)
            }
        }
    }
}

private struct NewProjectDialog: View {
    @Binding var name: String
    @Binding var aspect: ProjectAspect
    let onCancel: () -> Void
    let onCreate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New project")
                .font(ConcatType.title)
                .foregroundColor(ConcatColors.fg)

            TextField("Project name", text: $name)
                .font(ConcatType.body)
                .foregroundColor(ConcatColors.fg)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchField))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Aspect ratio")
                        .font(ConcatType.label)
                        .foregroundColor(ConcatColors.fgMuted)
                    Spacer()
                    Text("30 fps")
                        .font(ConcatType.caption)
                        .foregroundColor(ConcatColors.fgDim)
                }
                HStack(spacing: 8) {
                    ForEach(ProjectAspect.allCases) { item in
                        ChoiceChip(text: item.rawValue, selected: aspect == item) {
                            aspect = item
                        }
                    }
                }
            }

            Spacer()

            HStack {
                GhostButton(text: "Cancel", action: onCancel)
                Spacer()
                AccentButton(text: "Create", action: onCreate)
            }
        }
        .padding(20)
        .background(ConcatColors.launchPanel.ignoresSafeArea())
    }
}

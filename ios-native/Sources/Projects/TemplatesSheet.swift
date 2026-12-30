// SPDX-License-Identifier: AGPL-3.0-or-later

import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
public final class TemplatesViewModel: ObservableObject {
    @Published public private(set) var templates: [TemplateCard] = []
    @Published public private(set) var loading: Bool = true
    @Published public private(set) var making: String? = nil
    @Published public var message: String? = nil

    private let api: ConcatApi
    private let projectsDir: URL
    private let mediaDir: URL

    public init(api: ConcatApi, projectsDir: URL, mediaDir: URL) {
        self.api = api
        self.projectsDir = projectsDir
        self.mediaDir = mediaDir
    }

    public func reload() {
        loading = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.loading = false }
            do {
                self.templates = try await self.api.listTemplates()
            } catch {
                self.message = error.localizedDescription
            }
        }
    }

    public func use(template: TemplateCard, picked: [URL], onOpen: @escaping (String) -> Void) {
        if !template.slots.isEmpty && picked.count != template.slots.count {
            message = "This template needs \(template.slots.count) file(s); you picked \(picked.count)."
            return
        }
        making = template.path
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.making = nil }
            do {
                let fills: [(String, String)] = zip(template.slots, picked).map { ($0.mediaId, $1.path) }
                let path = try await self.api.useTemplate(
                    template: template.path,
                    location: self.projectsDir.path,
                    name: template.name,
                    fills: fills
                )
                try? await self.api.closeProject(path, save: true)
                onOpen(path)
            } catch {
                self.message = error.localizedDescription
            }
        }
    }
}

public struct TemplatesSheet: View {
    private let api: ConcatApi
    private let projectsDir: URL
    private let mediaDir: URL
    private let onOpen: (String) -> Void

    @StateObject private var model: TemplatesViewModel
    @State private var chosen: TemplateCard? = nil
    @State private var showPhotoPicker = false
    @State private var showDocPicker = false

    public init(api: ConcatApi, projectsDir: URL, mediaDir: URL, onOpen: @escaping (String) -> Void) {
        self.api = api
        self.projectsDir = projectsDir
        self.mediaDir = mediaDir
        self.onOpen = onOpen
        self._model = StateObject(wrappedValue: TemplatesViewModel(api: api, projectsDir: projectsDir, mediaDir: mediaDir))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Templates")
                .font(ConcatType.title)
                .foregroundColor(ConcatColors.fg)

            if model.making != nil {
                ProgressView()
                    .tint(ConcatColors.accent)
            }

            if let msg = model.message {
                Text(msg)
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.warn)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.raised))
                    .onTapGesture { model.message = nil }
            }

            if model.loading {
                Text("Loading...")
                    .font(ConcatType.body)
                    .foregroundColor(ConcatColors.fgMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.templates.isEmpty {
                Text("No templates saved yet. Save a project as a template from its menu.")
                    .font(ConcatType.body)
                    .foregroundColor(ConcatColors.fgMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(model.templates) { tpl in
                            TemplateTile(template: tpl, disabled: model.making != nil) {
                                pickFor(tpl)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(ConcatColors.launchPanel.ignoresSafeArea())
        .onAppear { model.reload() }
        .sheet(isPresented: $showPhotoPicker) {
            if let tpl = chosen {
                PhotoVideoPicker(
                    filter: .any(of: [.videos, .images]),
                    selectionLimit: max(1, tpl.slots.count),
                    mediaDir: mediaDir
                ) { urls in
                    showPhotoPicker = false
                    guard !urls.isEmpty else { return }
                    model.use(template: tpl, picked: urls, onOpen: onOpen)
                }
            }
        }
        .sheet(isPresented: $showDocPicker) {
            if let tpl = chosen {
                DocumentPicker(
                    contentTypes: [.movie, .image, .audio],
                    allowsMultipleSelection: tpl.slots.count > 1
                ) { urls in
                    showDocPicker = false
                    guard !urls.isEmpty else { return }
                    let local = urls.compactMap { try? copyMediaToLocalDir($0, mediaDir: mediaDir) }
                    model.use(template: tpl, picked: local, onOpen: onOpen)
                }
            }
        }
    }

    private func pickFor(_ tpl: TemplateCard) {
        chosen = tpl
        if tpl.slots.isEmpty {
            model.use(template: tpl, picked: [], onOpen: onOpen)
            return
        }
        let allVisual = tpl.slots.allSatisfy { $0.kind == "video" || $0.kind == "image" }
        if allVisual {
            showPhotoPicker = true
        } else {
            showDocPicker = true
        }
    }
}

private struct TemplateTile: View {
    let template: TemplateCard
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        let ratio = min(max(Double(template.width) / Double(max(1, template.height)), 0.5), 1.8)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    if let posterPath = template.poster, let img = UIImage(contentsOfFile: posterPath) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ConcatColors.launchRaised
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 24))
                            .foregroundColor(ConcatColors.fgDim)
                    }
                }
                .aspectRatio(ratio, contentMode: .fit)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: Radii.md))
                .overlay(RoundedRectangle(cornerRadius: Radii.md).stroke(ConcatColors.line, lineWidth: 1))

                Text(template.name)
                    .font(ConcatType.body.weight(.medium))
                    .foregroundColor(ConcatColors.fg)
                    .lineLimit(1)

                Text(template.slots.count == 1 ? "1 slot" : "\(template.slots.count) slots")
                    .font(ConcatType.caption)
                    .foregroundColor(ConcatColors.fgMuted)
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1.0)
    }
}

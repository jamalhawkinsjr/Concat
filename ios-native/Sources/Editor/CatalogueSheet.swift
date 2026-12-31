// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public struct CatalogueSheet: View {
    public let shelf: Shelf
    public let adjustFirst: Bool
    @ObservedObject public var editor: EditorViewModel
    public let onClose: () -> Void

    @State private var tab: Int = 0
    @State private var query: String = ""
    @State private var selectedCategory: String = "All"

    public init(shelf: Shelf, adjustFirst: Bool, editor: EditorViewModel, onClose: @escaping () -> Void) {
        self.shelf = shelf
        self.adjustFirst = adjustFirst
        self.editor = editor
        self.onClose = onClose
        self._tab = State(initialValue: adjustFirst && editor.selectedClip != nil ? 1 : 0)
    }

    public var body: some View {
        let clip = editor.selectedClip
        let allowedKinds = Set(shelf.kinds(for: clip))
        let offered = editor.packages.filter { allowedKinds.contains($0.kind) }

        VStack(spacing: 12) {
            HStack {
                Text(shelf.rawValue)
                    .font(ConcatType.title)
                    .foregroundColor(ConcatColors.fg)
                Spacer()
                IconAction(systemName: "xmark", label: "Close", size: 18, box: 36, action: onClose)
            }

            HStack(spacing: 8) {
                ChoiceChip(text: "Browse", selected: tab == 0) { tab = 0 }
                ChoiceChip(text: "Adjust", selected: tab == 1, enabled: clip != nil) { tab = 1 }
                Spacer()
            }

            if tab == 0 {
                browseTab(offered: offered)
            } else if let clip {
                adjustTab(clip: clip, allowedKinds: allowedKinds)
            }
        }
        .padding(16)
        .background(ConcatColors.launchPanel.ignoresSafeArea())
    }

    @ViewBuilder
    private func browseTab(offered: [PackageInfo]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(ConcatColors.fgMuted)
            TextField("Search \(shelf.rawValue)", text: $query)
                .font(ConcatType.body)
                .foregroundColor(ConcatColors.fg)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.launchField))

        let categories = ["All"] + Array(Set(offered.map(\.category))).sorted()
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.self) { cat in
                    ChoiceChip(text: cat, selected: selectedCategory == cat) {
                        selectedCategory = cat
                    }
                }
            }
        }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = offered.filter { pkg in
            let catOk = selectedCategory == "All" || pkg.category == selectedCategory
            let qOk = q.isEmpty
                || pkg.name.localizedCaseInsensitiveContains(q)
                || pkg.category.localizedCaseInsensitiveContains(q)
                || pkg.description.localizedCaseInsensitiveContains(q)
            return catOk && qOk
        }

        let grouped = Dictionary(grouping: filtered, by: \.category)
        let sortedCats = grouped.keys.sorted()

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(sortedCats, id: \.self) { cat in
                    Text(cat)
                        .font(ConcatType.label.weight(.semibold))
                        .foregroundColor(ConcatColors.fgMuted)
                    let items = grouped[cat] ?? []
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 12) {
                        ForEach(items) { pkg in
                            Button {
                                editor.applyPackage(pkg)
                                if pkg.params.contains(where: \.sliderable) && editor.selectedClip != nil && pkg.kind != "transition" {
                                    tab = 1
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: Radii.md)
                                            .fill(packageTileColor(pkg.id))
                                            .aspectRatio(1, contentMode: .fit)
                                        Text(packageMonogram(pkg.name))
                                            .font(.system(size: 20, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                    Text(pkg.name)
                                        .font(ConcatType.caption)
                                        .foregroundColor(ConcatColors.fg)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func adjustTab(clip: Clip, allowedKinds: Set<String>) -> some View {
        let pkgById = Dictionary(uniqueKeysWithValues: editor.packages.map { ($0.id, $0) })
        let links: [(field: String, index: Int, effect: AppliedEffect)] = {
            var out: [(String, Int, AppliedEffect)] = []
            if allowedKinds.contains("audio") {
                for (i, e) in clip.filters.enumerated() { out.append(("filters", i, e)) }
            }
            if allowedKinds.contains("effect") || allowedKinds.contains("filter") || allowedKinds.contains("transition") {
                for (i, e) in clip.videoEffects.enumerated() {
                    let k = pkgById[e.id]?.kind ?? (clip.kind == .transition ? "transition" : "effect")
                    if allowedKinds.contains(k) {
                        out.append(("videoEffects", i, e))
                    }
                }
            }
            return out.reversed()
        }()

        if links.isEmpty {
            VStack {
                Spacer()
                Text("Nothing applied yet: pick one under Browse.")
                    .font(ConcatType.body)
                    .foregroundColor(ConcatColors.fgMuted)
                Spacer()
            }
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                        let pkg = pkgById[link.effect.id]
                        LinkAdjustCard(
                            clip: clip,
                            field: link.field,
                            index: link.index,
                            effect: link.effect,
                            pkg: pkg,
                            editor: editor
                        )
                    }
                }
            }
        }
    }
}

private struct LinkAdjustCard: View {
    let clip: Clip
    let field: String
    let index: Int
    let effect: AppliedEffect
    let pkg: PackageInfo?
    @ObservedObject var editor: EditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(pkg?.name ?? effect.id)
                    .font(ConcatType.heading)
                    .foregroundColor(ConcatColors.fg)
                Spacer()
                if clip.kind != .transition {
                    Toggle("", isOn: Binding(
                        get: { effect.enabled },
                        set: { on in
                            editor.setLinkLive(
                                clipId: clip.id,
                                field: field,
                                index: index,
                                linkJSON: effect.withEnabled(on)
                            )
                        }
                    ))
                    .labelsHidden()
                    .tint(ConcatColors.accent)

                    Button("Remove") {
                        editor.removeLink(clipId: clip.id, field: field, index: index)
                    }
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.danger)
                }
            }

            if clip.kind == .transition {
                Text(pkg?.description.isEmpty == false ? (pkg?.description ?? "") : "Nothing to adjust.")
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.fgMuted)
            } else {
                let controls = (pkg?.params ?? []).filter(\.sliderable)
                if controls.isEmpty {
                    Text("Nothing to adjust.")
                        .font(ConcatType.label)
                        .foregroundColor(ConcatColors.fgMuted)
                } else {
                    ForEach(controls) { param in
                        paramControl(param)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radii.md).fill(ConcatColors.raised))
    }

    @ViewBuilder
    private func paramControl(_ param: ParamInfo) -> some View {
        let current = effect.params[param.key] ?? param.defaultValue
        if param.type == "bool" {
            HStack {
                Text(param.label)
                    .font(ConcatType.label)
                    .foregroundColor(ConcatColors.fgMuted)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { current >= 0.5 },
                    set: { on in
                        editor.setLinkLive(
                            clipId: clip.id,
                            field: field,
                            index: index,
                            linkJSON: effect.withParam(param.key, on ? 1.0 : 0.0)
                        )
                    }
                ))
                .labelsHidden()
                .tint(ConcatColors.accent)
            }
        } else if param.type == "enum" && !param.values.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                PanelLabel(param.label)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(param.values.enumerated()), id: \.offset) { idx, val in
                            let lbl = param.labels.indices.contains(idx) ? param.labels[idx] : String(format: "%g", val)
                            ChoiceChip(text: lbl, selected: abs(current - val) < 1e-4) {
                                editor.setLinkLive(
                                    clipId: clip.id,
                                    field: field,
                                    index: index,
                                    linkJSON: effect.withParam(param.key, val)
                                )
                            }
                        }
                    }
                }
            }
        } else {
            let maxVal = max(param.min + 0.001, param.max)
            ValueSlider(
                label: param.label,
                value: Binding(
                    get: { min(max(current, param.min), maxVal) },
                    set: { next in
                        let snapped: Double
                        if param.step > 0 {
                            snapped = (next / param.step).rounded() * param.step
                        } else if param.type == "int" {
                            snapped = next.rounded()
                        } else {
                            snapped = next
                        }
                        editor.setLinkLive(
                            clipId: clip.id,
                            field: field,
                            index: index,
                            linkJSON: effect.withParam(param.key, min(max(snapped, param.min), maxVal))
                        )
                    }
                ),
                range: param.min...maxVal,
                step: param.step > 0 ? param.step : (param.type == "int" ? 1.0 : nil),
                describe: { formatParamValue($0, param: param) }
            )
        }
    }
}

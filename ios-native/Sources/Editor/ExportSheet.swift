// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public struct ExportSheet: View {
    public let view: ProjectView
    @ObservedObject public var exports: ExportManager
    public let onStart: (ExportChoice) -> Void
    public let onClose: () -> Void

    @State private var choice: ExportChoice
    @State private var shareURL: URL? = nil

    public init(view: ProjectView, exports: ExportManager, onStart: @escaping (ExportChoice) -> Void, onClose: @escaping () -> Void) {
        self.view = view
        self.exports = exports
        self.onStart = onStart
        self.onClose = onClose
        self._choice = State(initialValue: exports.lastChoice)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch exports.state {
            case .idle:
                idleBody
            case .running(_, let title, let stage, let fraction):
                runningBody(title: title, stage: stage, fraction: fraction)
            case .done(_, let fileURL, let savedToPhotos, let note):
                doneBody(fileURL: fileURL, savedToPhotos: savedToPhotos, note: note)
            case .failed(_, let message, let cancelled):
                failedBody(message: message, cancelled: cancelled)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(ConcatColors.launchPanel.ignoresSafeArea())
        .sheet(isPresented: Binding(
            get: { shareURL != nil },
            set: { if !$0 { shareURL = nil } }
        )) {
            if let url = shareURL {
                ShareSheet(items: [url])
            }
        }
    }

    @ViewBuilder
    private var idleBody: some View {
        HStack {
            Text("Export")
                .font(ConcatType.title)
                .foregroundColor(ConcatColors.fg)
            Spacer()
            IconAction(systemName: "xmark", label: "Close", size: 18, box: 36, action: onClose)
        }

        PanelLabel("Resolution")
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(EXPORT_SIDES, id: \.0) { side, label in
                    ChoiceChip(text: label, selected: choice.shortSide == side) {
                        choice.shortSide = side
                    }
                }
            }
        }

        PanelLabel("Frame rate")
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ChoiceChip(text: "As the timeline", selected: choice.fps == nil) {
                    choice.fps = nil
                }
                ForEach(EXPORT_RATES, id: \.self) { rate in
                    ChoiceChip(text: "\(rate)", selected: choice.fps == rate) {
                        choice.fps = rate
                    }
                }
            }
        }

        PanelLabel("Quality")
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ExportQuality.allCases) { q in
                    ChoiceChip(text: q.label, selected: choice.quality == q) {
                        choice.quality = q
                    }
                }
            }
        }

        let est = choice.estimateBytes(
            width: view.width,
            height: view.height,
            timelineFps: view.fps,
            duration: view.duration
        )
        Text("About \(sizeLabel(est))")
            .font(ConcatType.label)
            .foregroundColor(ConcatColors.fgMuted)

        AccentButton(text: "Export", systemImage: "square.and.arrow.up", height: 44) {
            onStart(choice)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder
    private func runningBody(title: String, stage: String, fraction: Double) -> some View {
        Text("Exporting \(title)")
            .font(ConcatType.title)
            .foregroundColor(ConcatColors.fg)

        ProgressView(value: fraction > 0 ? fraction : nil)
            .tint(ConcatColors.accent)

        Text("\(Int(fraction * 100))% · \(stage)")
            .font(ConcatType.body)
            .foregroundColor(ConcatColors.fgMuted)

        PanelLabel("It carries on if you close this sheet.")

        GhostButton(text: "Cancel") {
            exports.cancel()
        }
    }

    @ViewBuilder
    private func doneBody(fileURL: URL, savedToPhotos: Bool, note: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26))
                .foregroundColor(ConcatColors.green)
            Text("Exported")
                .font(ConcatType.title)
                .foregroundColor(ConcatColors.fg)
        }

        Text(note ?? (savedToPhotos ? "Saved to Photos." : "Saved in Concat › Exports."))
            .font(ConcatType.body)
            .foregroundColor(ConcatColors.fgMuted)

        HStack(spacing: 10) {
            AccentButton(text: "Share", systemImage: "square.and.arrow.up") {
                shareURL = fileURL
            }
            Spacer()
            GhostButton(text: "Done") {
                exports.dismiss()
                onClose()
            }
        }
    }

    @ViewBuilder
    private func failedBody(message: String, cancelled: Bool) -> some View {
        Text(cancelled ? "Export cancelled" : "Export failed")
            .font(ConcatType.title)
            .foregroundColor(cancelled ? ConcatColors.fg : ConcatColors.danger)

        if !cancelled {
            Text(message)
                .font(ConcatType.body)
                .foregroundColor(ConcatColors.fgMuted)
        }

        AccentButton(text: "Back") {
            exports.dismiss()
        }
    }
}

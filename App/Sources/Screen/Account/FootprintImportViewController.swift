import LedgerDomain
import SwiftUI
import UIKit

enum FootprintImportPresenter {
    @MainActor static var isShowing: Bool { shown != nil }
    @MainActor private static weak var shown: UIViewController?

    @MainActor static func present(from host: UIViewController) {
        guard shown == nil else { return }
        let sheet = FootprintImportViewController()
        sheet.onOpenMap = { [weak host] span in
            guard let host else { return }
            host.navigationController?.pushViewController(FootprintBrowserViewController(range: span.map(FootprintRange.custom) ?? .all), animated: true)
        }
        let navigation = NavigationController(rootViewController: sheet)
        navigation.sheetPresentationController?.detents = [.large()]
        navigation.presentationController?.delegate = sheet
        shown = navigation
        host.present(navigation, animated: true)
    }
}

final class FootprintImportViewController: UIHostingController<FootprintImportView> {
    var onOpenMap: (DateInterval?) -> Void = { _ in }

    init() {
        super.init(rootView: FootprintImportView(importer: .shared))
        title = String(localized: "Import")
        navigationItem.largeTitleDisplayMode = .never
        let closeItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.close() })
        closeItem.accessibilityIdentifier = "footprint-import-close"
        navigationItem.rightBarButtonItem = closeItem
        rootView.onOpenMap = { [weak self] span in
            guard let self else { return }
            let open = onOpenMap
            self.close(then: { open(span) })
        }
        rootView.onDone = { [weak self] in self?.close() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
    }

    private func close(then next: @escaping () -> Void = {}) {
        leave()
        dismiss(animated: true, completion: next)
    }

    private func leave() {
        let importer = FootprintImporter.shared
        if !importer.isRunning { importer.outcome = nil }
        else { Toast.show(String(localized: "Importing in the background")) }
    }
}

extension FootprintImportViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        leave()
    }
}

struct FootprintImportView: View {
    var importer: FootprintImporter
    var onOpenMap: (DateInterval?) -> Void = { _ in }
    var onDone: () -> Void = {}

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(importer.fileName ?? String(localized: "Footprint file")).font(.title3.weight(.bold))
                    if let size = importer.fileSize {
                        Text(size.formatted(.byteCount(style: .file))).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l))
            }
            switch importer.outcome {
            case .imported(let summary): FootprintImportResult(importer: importer, summary: summary, onOpenMap: onOpenMap)
            case .failed(let message):
                Section {
                    TileRow(String(localized: "Couldn't import"), subtitle: message, symbol: "info.circle", color: .red)
                        .listRowBackground(Color.cardBackground)
                }
            case nil: steps
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .accessibilityIdentifier("footprint-import")
    }

    private var steps: some View {
        Section {
            step(.read, title: String(localized: "Read File"), detail: readDetail)
            step(.save, title: String(localized: "Save Points"), detail: importer.found.map { String(localized: "\($0.points.formatted()) points") })
            step(.sort, title: String(localized: "Sort Into Daily & Trips"), detail: nil)
        } footer: {
            Text("You can close this page or leave the app. The import keeps going.")
        }
    }

    private var readDetail: String? {
        guard let found = importer.found else { return nil }
        let points = String(localized: "\(found.points.formatted()) points")
        return found.span.map { points + " · " + FootprintFormat.span($0) } ?? points
    }

    private func step(_ step: FootprintImporter.Step, title: String, detail: String?) -> some View {
        let state = importer.step(step)
        let active = !state.done && importer.isRunning && (state.fraction != nil || isCurrent(step))
        return HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: state.done ? "checkmark.circle" : active ? "arrow.down.app" : "clock", color: state.done ? .matcha : active ? .accentColor : .secondary)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(state.done || active ? .primary : .secondary)
                if active {
                    if let fraction = state.fraction {
                        ProgressView(value: fraction).tint(Color.accentColor)
                        Text(FootprintFormat.percent(fraction)).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else if let detail, state.done {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                } else if !state.done {
                    Text("Waiting").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, Spacing.xs)
        .listRowBackground(Color.cardBackground)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("footprint-import-step-\(step.rawValue)")
    }

    private func isCurrent(_ step: FootprintImporter.Step) -> Bool {
        switch (importer.phase, step) {
        case (.reading, .read), (.saving, .save), (.sorting, .sort): true
        default: false
        }
    }
}

private struct FootprintImportResult: View {
    var importer: FootprintImporter
    var summary: FootprintImporter.Summary
    var onOpenMap: (DateInterval?) -> Void

    var body: some View {
        Section {
            Grid(horizontalSpacing: Spacing.s) {
                GridRow {
                    figure(summary.days.formatted(), String(localized: "Days"))
                    figure(summary.points.formatted(.number.notation(.compactName)), String(localized: "New Points"))
                }
            }
            .padding(.vertical, Spacing.s)
            .listRowBackground(Color.cardBackground)
        } footer: {
            Text(([summary.span.map(FootprintFormat.span)] + [summary.skippedPoints > 0 ? String(localized: "\(summary.skippedPoints) duplicates skipped") : nil])
                .compactMap(\.self).joined(separator: " · "))
        }
        if summary.asksTrip && !importer.answeredTrip {
            Section {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Was this file one trip?").font(.body.weight(.semibold))
                        Text("Some stays couldn't be sorted. If you're not sure, answer later from the map.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(spacing: Spacing.s) {
                        Spacer()
                        Button("No") { importer.markTrip(false) }.buttonStyle(.capsule(.neutral)).accessibilityIdentifier("footprint-import-not-trip")
                        Button("Yes, a Trip") { importer.markTrip(true) }.buttonStyle(.capsule(.primary)).accessibilityIdentifier("footprint-import-trip")
                    }
                }
                .padding(.vertical, Spacing.xs)
                .listRowBackground(Color.cardBackground)
            }
        }
        Section {
            Button { onOpenMap(summary.span) } label: {
                Text("Open on Map").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .accessibilityIdentifier("footprint-import-open-map")
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

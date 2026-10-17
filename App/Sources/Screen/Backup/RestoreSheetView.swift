import LedgerPersistence
import SwiftUI
import UIKit

struct RestoreSheetView: View {
    let item: BackupModel.Item
    @State private var model = BackupModel.shared
    var onReplace: () -> Void = {}

    private enum Mark { case done, active, failed, waiting }

    private var step: BackupModel.RestoreStep { model.restoreStep ?? .download }
    private var failed: Bool { model.restoreFailure != nil }

    var body: some View {
        Form {
            if step != .ready || failed { Section { status }.listRowBackground(Color.clear) }
            Section {
                stepRow("Download", mark(for: .download), detail: downloadDetail)
                stepRow("Check", mark(for: .check), detail: step == .ready ? String(localized: "Complete") : nil)
                stepRow("Replace data on this iPhone", model.installing ? .active : .waiting, detail: nil)
            } footer: {
                if failed { Text("Your current data hasn't changed.") } else if step != .ready { Text("Closing now doesn't change your current data.") }
            }
            .listRowBackground(Color.cardBackground)
            if step == .ready, !failed, let prepared = model.prepared {
                Section {
                    ForEach(prepared.ledgers) { ledger in
                        TileRow(ledger.name, subtitle: ledgerDetail(ledger), symbol: "book.closed", color: ledger.completed ? .secondary : .accentColor)
                    }
                } header: {
                    Text("In This Version")
                } footer: {
                    let missing = prepared.summary.missingCloudImages + prepared.summary.omittedFiles
                    if missing > 0 { Text("\(missing) photos are missing from this version. Everything else is complete.") }
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .settingsStyle()
        .safeAreaInset(edge: .bottom) {
            if step == .ready, !failed {
                Button(action: onReplace) {
                    Text("Replace and Restore").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(model.busy)
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
                .accessibilityIdentifier("backup-confirm-restore")
            }
        }
    }

    @ViewBuilder private var status: some View {
        VStack(spacing: Spacing.s) {
            if let failure = model.restoreFailure {
                IconTile(symbol: "xmark.circle", color: .red)
                Text(step == .download ? "Couldn't Download This Backup" : "This Backup Couldn't Be Checked")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                Text(failure).font(.subheadline).foregroundStyle(.secondary)
                Button("Try Again") { model.prepare(item) }.buttonStyle(.capsule(.primary)).padding(.top, Spacing.xs)
            } else {
                ProgressView().controlSize(.large).tint(.accentColor)
                Text(step == .download ? "Downloading from iCloud" : "Checking Backup").font(.system(.title3, design: .rounded, weight: .bold))
                if step == .download, let progress = model.progress {
                    BackupProgressBar(value: progress, label: item.summary.map { bytes(progress, of: $0.byteCount) })
                } else if step == .check {
                    Text("Making sure nothing is missing.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.s)
    }

    private func mark(for target: BackupModel.RestoreStep) -> Mark {
        let order: [BackupModel.RestoreStep] = [.download, .check, .ready]
        guard let current = order.firstIndex(of: step), let index = order.firstIndex(of: target) else { return .waiting }
        if index < current { return .done }
        if index == current { return failed ? .failed : .active }
        return .waiting
    }

    private var downloadDetail: String? {
        guard step != .download, let summary = model.prepared?.summary ?? item.summary else { return nil }
        return summary.byteCount.byteText
    }

    private func bytes(_ progress: Double, of total: Int64) -> String {
        String(localized: "\(Int64(Double(total) * progress).byteText) of \(total.byteText)")
    }

    private func ledgerDetail(_ ledger: BackupLedgerPreview) -> String {
        if ledger.completed { return String(localized: "Completed") }
        return String(localized: "\(ledger.people) people · \(ledger.expenses) expenses")
    }

    private func stepRow(_ title: LocalizedStringKey, _ mark: Mark, detail: String?) -> some View {
        HStack(spacing: Spacing.m) {
            Group {
                switch mark {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.matcha)
                case .active: ProgressView().controlSize(.small)
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .font(.title3)
            .frame(width: 24)
            Text(title).font(.body.weight(mark == .active || mark == .failed ? .semibold : .medium))
                .foregroundStyle(mark == .waiting ? Color(uiColor: .tertiaryLabel) : mark == .failed ? Color.red : Color.primary)
            Spacer()
            if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
        }
    }
}

final class RestoreSheetViewController: UIHostingController<RestoreSheetView>, UIAdaptivePresentationControllerDelegate {
    static func present(item: BackupModel.Item, from presenter: UIViewController) {
        let sheet = RestoreSheetViewController(item: item)
        let navigation = NavigationController(rootViewController: sheet)
        navigation.presentationController?.delegate = sheet
        presenter.present(navigation, animated: true)
    }

    init(item: BackupModel.Item) {
        super.init(rootView: RestoreSheetView(item: item))
        title = item.summary.map { String(localized: "Restore \($0.createdAt.backupLabel)") } ?? String(localized: "Restore")
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.close() })
        rootView.onReplace = { [weak self] in self?.confirm() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool { !BackupModel.shared.installing }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { BackupModel.shared.closeRestore() }

    private func close() {
        guard !BackupModel.shared.installing else { return }
        BackupModel.shared.closeRestore()
        dismiss(animated: true)
    }

    private func confirm() {
        let count = BackupModel.shared.prepared?.ledgers.count ?? 0
        let alert = UIAlertController(title: String(localized: "Replace your current data with this version?"),
                                      message: String(localized: "All ledgers on this iPhone will be replaced with the \(count) in this version. A copy of your current data is kept first."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Replace"), style: .destructive) { _ in BackupModel.shared.restore() })
        present(alert, animated: true)
    }
}

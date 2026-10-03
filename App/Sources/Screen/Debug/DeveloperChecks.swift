import LedgerPersistence
import SwiftUI
import UIKit

struct DeveloperChecksView: View {
    private struct Check: Identifiable {
        var id: String { title }
        var title: String
        var detail: String
        var failures: [String]
    }

    @State private var report: IntegrityReport?
    @State private var error: String?
    @State private var running = false

    var body: some View {
        Form {
            Section {
                ForEach(checks) { check in
                    TileRow(check.title, subtitle: check.failures.isEmpty ? check.detail : check.failures.prefix(5).joined(separator: "\n"),
                            symbol: report == nil ? "clock" : check.failures.isEmpty ? "checkmark" : "exclamationmark.triangle",
                            color: report == nil ? .secondary : check.failures.isEmpty ? .matcha : .orange)
                }
                if let error { Text(error).foregroundStyle(.red) }
            } footer: {
                Text("Sync log compares each entity's latest action with its rows. Discarded ledgers are skipped.")
            }
            .listRowBackground(Color.cardBackground)
            if let report {
                Section {
                    Button("Copy Report") { UIPasteboard.general.string = "\(report)" }
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .settingsStyle()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Run All") { Task { await run() } }
                    .buttonStyle(.glassProminent)
                    .disabled(running)
            }
        }
        .task { await run() }
    }

    private var checks: [Check] {
        [
            Check(title: "SQLite integrity", detail: "PRAGMA integrity_check", failures: report?.sqlite ?? []),
            Check(title: "Foreign keys", detail: "PRAGMA foreign_key_check",
                  failures: report.map { $0.foreignKeys == 0 ? [] : ["\($0.foreignKeys) violations"] } ?? []),
            Check(title: "Balanced journal", detail: "Every transaction sums to 0 per currency",
                  failures: report.map { $0.unbalancedTransactions == 0 ? [] : ["\($0.unbalancedTransactions) unbalanced transactions"] } ?? []),
            Check(title: "Sync log matches tables", detail: "Latest action equals the stored rows", failures: report?.syncDrift ?? []),
        ]
    }

    private func run() async {
        running = true
        defer { running = false }
        let store = AppServices.store
        do {
            report = try await Task.detached { try store.integrityReport() }.value
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

final class DeveloperChecksViewController: UIHostingController<DeveloperChecksView> {
    init() {
        super.init(rootView: DeveloperChecksView())
        title = "Checks"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

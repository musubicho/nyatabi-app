import SwiftUI
import UIKit

enum DataUpdateText {
    static func title(_ state: AppMigrationState) -> String {
        switch state.id {
        case LegacyBackupMigration.live.id: String(localized: "Updating iCloud Backups")
        default: String(localized: "Data Update")
        }
    }

    static func detail(_ state: AppMigrationState) -> String {
        switch state.id {
        case LegacyBackupMigration.live.id:
            String(localized: "Older backups are converted to the new format one at a time. Each old backup is deleted only after its replacement is uploaded and verified as restorable.")
        default: String(localized: "Nyatabi is updating data stored on this iPhone.")
        }
    }

    static func status(_ state: AppMigrationState) -> String {
        switch state.phase {
        case .pending, .running:
            if let completed = state.completed, let total = state.total { String(localized: "\(completed) of \(total) done") } else { String(localized: "In progress") }
        case .waiting:
            switch state.waitReason {
            case .network: String(localized: "Waiting for a connection")
            case .space: String(localized: "Not enough storage space")
            case .account: String(localized: "Waiting for your iCloud account")
            case .iCloud, nil: String(localized: "Waiting for iCloud")
            }
        case .failed: String(localized: "Needs attention")
        case .completed: String(localized: "Done")
        }
    }

    static func needsAttention(_ state: AppMigrationState) -> Bool {
        state.phase == .failed || (state.phase == .waiting && state.waitReason == .space)
    }

    static func summary(_ states: [AppMigrationState]) -> String? {
        let open = states.filter { $0.phase != .completed }
        if open.isEmpty { return nil }
        if open.contains(where: needsAttention) { return String(localized: "Needs attention") }
        if open.allSatisfy({ $0.phase == .waiting }) { return String(localized: "Waiting") }
        return String(localized: "In progress")
    }
}

struct DataUpdatesView: View {
    @State private var coordinator = AppMigrationCoordinator.shared

    var body: some View {
        Form {
            let states = coordinator.states.filter { $0.phase != .completed }
            if states.isEmpty {
                Section { Text("All data updates are complete.").foregroundStyle(.secondary) }
                    .listRowBackground(Color.cardBackground)
            }
            ForEach(states) { state in
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(DataUpdateText.title(state)).font(.body.weight(.medium))
                        Text(DataUpdateText.detail(state)).font(.footnote).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(DataUpdateText.status(state))
                            .foregroundStyle(DataUpdateText.needsAttention(state) ? Color.orange : Color.primary)
                        if let completed = state.completed, let total = state.total, total > 0, state.phase != .failed {
                            ProgressView(value: Double(completed), total: Double(total))
                        }
                        if let message = state.message, state.phase == .failed {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if DataUpdateText.needsAttention(state) {
                        Button("Try Again") { coordinator.retry(id: state.id, scope: state.scope) }
                            .buttonStyle(.capsule(.tint))
                            .controlSize(.small)
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                Text("Your ledgers work as usual while updates run. You can leave this page; updates continue.").font(.footnote).foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
        }
        .settingsStyle()
        .task { coordinator.resume() }
    }
}

final class DataUpdatesViewController: UIHostingController<DataUpdatesView> {
    init() {
        super.init(rootView: DataUpdatesView())
        title = String(localized: "Data Updates")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    static func open() {
        let navigation = UIApplication.shared.connectedScenes.lazy
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController as? UINavigationController }.first
        guard let navigation, !(navigation.topViewController is DataUpdatesViewController) else { return }
        navigation.presentedViewController?.dismiss(animated: false)
        navigation.pushViewController(DataUpdatesViewController(), animated: true)
    }
}

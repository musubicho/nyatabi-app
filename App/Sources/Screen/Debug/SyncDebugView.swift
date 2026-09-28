#if DEBUG
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI

struct SyncDebugView: View {
    struct LedgerState: Identifiable {
        var id: EntityID { sync.ledgerId }
        var sync: SyncLedger
        var name: String
        var pending: Int
    }

    @State private var serverURL = UserDefaults.standard.string(forKey: AppServices.relayURLKey) ?? AppServices.relayBaseURL.absoluteString
    @State private var ledgers: [LedgerState] = []
    @State private var rejected = 0
    @State private var clock = ""
    @State private var status = ""

    var body: some View {
        List {
            Section {
                TextField("服务器地址", text: $serverURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { UserDefaults.standard.set(serverURL, forKey: AppServices.relayURLKey) }
                LabeledContent("当前生效", value: AppServices.relayBaseURL.absoluteString)
                LabeledContent("actorId", value: AppServices.actorId.description)
                LabeledContent("token", value: AppServices.relay.hasToken ? "已注册" : "未注册")
                LabeledContent("状态", value: status)
                LabeledContent("HLC", value: clock)
                LabeledContent("拒收的 action", value: "\(rejected)")
            } header: {
                Text("同步")
            } footer: {
                Text("修改服务器地址后重启 App 生效。")
            }
            Section("共享账本") {
                ForEach(ledgers) { ledger in
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(ledger.name).font(.body.weight(.medium))
                        Text("\(ledger.sync.state.rawValue) · cursor \(ledger.sync.cursor) · 待上传 \(ledger.pending)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Button("立即同步") {
                    Task {
                        await AppServices.sync.syncAll()
                        try? await Task.sleep(for: .milliseconds(800))
                        await reload()
                    }
                }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        status = "\(await AppServices.sync.status)"
        readLocalState()
    }

    private func readLocalState() {
        let store = AppServices.store
        rejected = (try? store.rejectedActionCount()) ?? 0
        ledgers = ((try? store.syncLedgers()) ?? []).map { sync in
            let name = (try? store.writer.read { try Ledger.fetchOne($0, key: sync.ledgerId.description)?.name }) ?? nil
            return LedgerState(sync: sync, name: name ?? sync.ledgerId.description, pending: (try? store.pendingActions(ledgerId: sync.ledgerId, limit: 10_000).count) ?? 0)
        }
        clock = ((try? store.writer.read { db in
            try Row.fetchOne(db, sql: "SELECT physicalMs, counter FROM syncClock").map { "\($0["physicalMs"] as Int64)-\($0["counter"] as Int)" }
        }) ?? nil) ?? "—"
    }
}
#endif

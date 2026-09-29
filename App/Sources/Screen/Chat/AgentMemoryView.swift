import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI

struct AgentMemoryView: View {
    struct Item: Identifiable {
        var id: String
        var text: String
        var ledgerId: EntityID?
        var evidence: String?
    }

    @Environment(\.dismiss) private var dismiss
    @State private var memories: [Item] = []
    @State private var ledgerNames: [EntityID: String] = [:]
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("只保留明确的长期偏好和账本规则。当前对话产生的记忆供后续对话使用，不会改写当前上下文。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
                if memories.isEmpty {
                    ContentUnavailableView {
                        Label {
                            Text("还没有保存的记忆")
                        } icon: {
                            Image("state-memory").resizable().scaledToFit().frame(width: 120, height: 120)
                        }
                    } description: {
                        Text("你可以在聊天时说明希望长期遵循的偏好。")
                    }
                } else {
                    ForEach(memories) { memory in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(memory.text)
                            Text(memory.ledgerId.map { "账本 · \(ledgerNames[$0] ?? "已归档账本")" } ?? "通用偏好")
                                .font(.caption).foregroundStyle(.secondary)
                            if let evidence = memory.evidence {
                                Text("原话：\(evidence)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("忘记", role: .destructive) { Task { await forget(memory) } }
                        }
                    }
                }
            }
            .navigationTitle("记忆")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await reload() }
            .refreshable { await reload() }
        }
    }

    private func reload() async {
        do {
            ledgerNames = try await AppServices.store.writer.read { db in
                Dictionary(uniqueKeysWithValues: try Ledger.fetchAll(db).map { ($0.id, $0.name) })
            }
            if AISource.isCloud {
                guard let token = AISource.sessionToken else { return memories = [] }
                memories = try await AppServices.relay.memories(sessionToken: token).map { Item(id: $0.id, text: $0.text, ledgerId: $0.ledgerId) }
            } else {
                memories = try AppServices.store.memories(allLedgers: true).filter { !$0.deleted }
                    .map { Item(id: $0.id, text: $0.text, ledgerId: $0.ledgerId, evidence: $0.evidence) }
            }
            error = nil
        } catch {
            self.error = AppServices.syncMessage(for: error)
        }
    }

    private func forget(_ memory: Item) async {
        do {
            if AISource.isCloud, let token = AISource.sessionToken {
                try await AppServices.relay.forgetMemory(sessionToken: token, id: memory.id)
            } else {
                try AppServices.store.forgetMemory(id: memory.id)
            }
            await reload()
        } catch {
            self.error = AppServices.syncMessage(for: error)
        }
    }
}

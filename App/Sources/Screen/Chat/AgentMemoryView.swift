import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI

struct AgentMemoryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var memories: [AgentMemory] = []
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
                            Text("原话：\(memory.evidence)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("忘记", role: .destructive) {
                                do { try AppServices.store.forgetMemory(id: memory.id); reload() }
                                catch { self.error = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            .navigationTitle("记忆")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onAppear(perform: reload)
            .refreshable { reload() }
        }
    }

    private func reload() {
        do {
            ledgerNames = try AppServices.store.writer.read { db in
                Dictionary(uniqueKeysWithValues: try Ledger.fetchAll(db).map { ($0.id, $0.name) })
            }
            memories = try AppServices.store.memories(allLedgers: true).filter { !$0.deleted }
            error = nil
        }
        catch { self.error = error.localizedDescription }
    }
}

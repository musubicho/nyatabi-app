import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI

struct AgentMemoryDetailView: View {
    var memory: CloudMemory
    var place: String?
    var onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sources: [CloudMemoryDetail.Source] = []
    @State private var ledgerNames: [EntityID: String] = [:]
    @State private var rewriting = false
    @State private var draft = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(memory.text).font(.system(.title2, weight: .bold))
                        HStack(spacing: 6) {
                            ForEach(MemoryLabels.tags(memory), id: \.self) { tag in
                                Text(tag).font(.footnote)
                                    .foregroundStyle(tag.hasPrefix("推测") ? Color.kin : .primary)
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Color.cardBackground, in: Capsule())
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xs, bottom: 0, trailing: Spacing.xs))
                }
                if !sources.isEmpty {
                    Section("依据") {
                        ForEach(sources, id: \.self) { source in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("「\(source.evidence)」")
                                Text(origin(source)).font(.footnote).foregroundStyle(.secondary)
                            }
                            .listRowBackground(Color.cardBackground)
                        }
                    }
                }
                Section("什么时候用") {
                    Text(MemoryLabels.usage(feature: memory.feature, resident: memory.resident))
                        .font(.subheadline)
                        .listRowBackground(Color.cardBackground)
                }
                if memory.subjectParticipantId != nil {
                    Section("谁能看到") {
                        Text("\(place ?? "这个账本")的成员都能看到，任何人都可以忘记。\(memory.mine ? "你" : memory.writerName ?? "成员") \(Date(timeIntervalSince1970: memory.recordedAt / 1000).formatted(MemoryLabels.monthDay))记下。")
                            .font(.subheadline)
                            .listRowBackground(Color.cardBackground)
                    }
                }
                if let error { Text(error).foregroundStyle(.red).listRowBackground(Color.cardBackground) }
                Section {
                    if memory.source == "inferred" {
                        Button { act { try await $0.confirmMemory(sessionToken: $1, id: memory.id) } } label: {
                            Text("对，是我说的").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.borderedProminent)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    Button("忘记这条", role: .destructive) { act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .listSectionSpacing(Spacing.l)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("改写", systemImage: "square.and.pencil") {
                        draft = memory.text
                        rewriting = true
                    }
                }
            }
            .alert("改写这条记忆", isPresented: $rewriting) {
                TextField("用你自己的话", text: $draft)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let text = draft
                    act { try await $0.rewriteMemory(sessionToken: $1, id: memory.id, text: text) }
                }
            } message: {
                Text("改写后按你说的为准。")
            }
            .task { await load() }
        }
        .presentationDetents([.large])
    }

    private func origin(_ source: CloudMemoryDetail.Source) -> String {
        let when = Date(timeIntervalSince1970: source.at / 1000).formatted(MemoryLabels.monthDay.hour().minute())
        let scope = source.scope == "home" ? "首页对话" : source.ledgerId.map { ledgerNames[$0] ?? "已归档账本" } ?? "对话"
        return "\(scope) · \(when)"
    }

    private func load() async {
        ledgerNames = (try? await AppServices.store.writer.read { db in
            Dictionary(uniqueKeysWithValues: try Ledger.fetchAll(db).map { ($0.id, $0.name) })
        }) ?? [:]
        guard let token = AISource.sessionToken else { return }
        do {
            sources = try await AppServices.relay.memoryDetail(sessionToken: token, id: memory.id).sources.sorted { $0.at > $1.at }
        } catch {
            self.error = AppServices.syncMessage(for: error)
        }
    }

    private func act(_ operation: @escaping (RelayClient, String) async throws -> Void) {
        Task {
            error = await MemoryActions.run(operation)
            guard error == nil else { return }
            onChange()
            dismiss()
        }
    }
}

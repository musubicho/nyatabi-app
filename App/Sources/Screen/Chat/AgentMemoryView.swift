import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI

struct AgentMemoryView: View {
    private enum Tab: Hashable { case mine, people }

    private struct Group: Identifiable {
        var id: String
        var title: String
        var memories: [CloudMemory]
    }

    @Environment(\.dismiss) private var dismiss
    @State private var memories: [CloudMemory] = []
    @State private var ledgerNames: [EntityID: String] = [:]
    @State private var participantNames: [EntityID: String] = [:]
    @State private var tab = Tab.mine
    @State private var selected: CloudMemory?
    @State private var error: String?

    private var mine: [CloudMemory] { memories.filter { $0.subjectParticipantId == nil } }
    private var people: [CloudMemory] { memories.filter { $0.subjectParticipantId != nil } }

    var body: some View {
        NavigationStack {
            List {
                if !AISource.isCloud {
                    emptyState("本地模式下不保存记忆", detail: "切换到 Musubicho Cloud 后，聊天里说过的偏好会被记住。")
                } else {
                    Section {
                        Picker("范围", selection: $tab) {
                            Text("我 · \(mine.count)").tag(Tab.mine)
                            Text("同行人 · \(people.count)").tag(Tab.people)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    if let status = BillingModel.shared.status { quota(status) }
                    if let error { Text(error).foregroundStyle(.red).listRowBackground(Color.cardBackground) }
                    let shown = groups
                    if shown.isEmpty {
                        emptyState(tab == .mine ? "还没有保存的记忆" : "还没有同行人的记忆",
                                   detail: tab == .mine ? "聊天时提到忌口、过敏或旅行习惯，Musubi 会自动记下。" : "在账本里提到同行人的忌口、过敏或身体状况，会记在那个账本里。")
                    }
                    ForEach(shown) { group in
                        Section(group.title) {
                            ForEach(group.memories) { row($0) }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .listSectionSpacing(Spacing.l)
            .navigationTitle("记忆")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await reload() }
            .refreshable { await reload() }
            .sheet(item: $selected) { memory in
                AgentMemoryDetailView(memory: memory, place: place(memory)) { Task { await reload() } }
            }
        }
    }

    private func quota(_ status: BillingStatus) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text("本期记忆额度")
                Spacer()
                Text("\(status.memoryPercentUsed)%").font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
            }
            .font(.subheadline)
            ProgressView(value: Double(min(status.memoryPercentUsed, 100)), total: 100).tint(Color.kin)
            Text(status.memoryPercentUsed >= 100
                 ? "本期记忆额度已用完，\(status.resetsAt.formatted(MemoryLabels.monthDay)) 恢复；聊天照常，只是不再记新的"
                 : "\(status.resetsAt.formatted(MemoryLabels.monthDay))重置 · 用完后聊天照常，只是不再记新的")
                .font(.caption).foregroundStyle(status.memoryPercentUsed >= 100 ? .orange : .secondary)
        }
        .listRowBackground(Color.cardBackground)
    }

    private func emptyState(_ title: String, detail: String) -> some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image("state-memory").resizable().scaledToFit().frame(width: 120, height: 120)
            }
        } description: {
            Text(detail)
        }
        .listRowBackground(Color.clear)
    }

    private func row(_ memory: CloudMemory) -> some View {
        Button { selected = memory } label: {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: MemoryLabels.symbol(memory.dimension), color: .kin)
                VStack(alignment: .leading, spacing: 2) {
                    Text(memory.text).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(subtitle(memory)).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: Spacing.s)
                if memory.source == "inferred" {
                    Text("推测").font(.caption).foregroundStyle(Color.kin)
                        .padding(.horizontal, Spacing.s).padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(Color.kin.opacity(0.4)))
                } else {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.cardBackground)
        .swipeActions(edge: .trailing) {
            Button("忘记", role: .destructive) { act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } }
        }
        .swipeActions(edge: .leading) {
            if memory.source == "inferred" {
                Button("对") { act { try await $0.confirmMemory(sessionToken: $1, id: memory.id) } }.tint(.matcha)
            }
        }
    }

    private func subtitle(_ memory: CloudMemory) -> String {
        var parts = [MemoryLabels.title(memory.dimension)]
        if memory.source == "inferred" { parts.append("见过 \(memory.observations) 次") }
        if memory.lifetime == "trip", let ledger = memory.ledgerId { parts.append(ledgerNames[ledger] ?? "本次行程") }
        if let expiresAt = memory.expiresAt { parts.append("至 \(Date(timeIntervalSince1970: expiresAt / 1000).formatted(MemoryLabels.monthDay))") }
        if memory.subjectParticipantId != nil, let writer = memory.writerName { parts.append("\(memory.mine ? "你" : writer)记下") }
        return parts.joined(separator: " · ")
    }

    private func place(_ memory: CloudMemory) -> String? {
        memory.ledgerId.map { ledgerNames[$0] ?? "已归档账本" }
    }

    private var groups: [Group] {
        let order = { (memory: CloudMemory) in MemoryLabels.dimensions.firstIndex(of: memory.dimension) ?? MemoryLabels.dimensions.count }
        let sorted = (tab == .mine ? mine : people).sorted { (order($0), $0.recordedAt) < (order($1), $1.recordedAt) }
        if tab == .mine {
            return [Group(id: "resident", title: "每次都用 · 饮食、身体、称呼、回复方式", memories: sorted.filter(\.resident)),
                    Group(id: "onDemand", title: "聊到相关的事才用 · 住宿、交通、节奏、口味", memories: sorted.filter { !$0.resident })]
                .filter { !$0.memories.isEmpty }
        }
        var result: [Group] = []
        for memory in sorted {
            let id = "\(memory.ledgerId?.description ?? "")/\(memory.subjectParticipantId?.description ?? "")"
            if let index = result.firstIndex(where: { $0.id == id }) {
                result[index].memories.append(memory)
            } else {
                let name = memory.subjectParticipantId.flatMap { participantNames[$0] } ?? "同行人"
                result.append(Group(id: id, title: "\(name) · \(place(memory) ?? "")", memories: [memory]))
            }
        }
        return result
    }

    private func reload() async {
        do {
            (ledgerNames, participantNames) = try await AppServices.store.writer.read { db in
                (Dictionary(uniqueKeysWithValues: try Ledger.fetchAll(db).map { ($0.id, $0.name) }),
                 Dictionary(uniqueKeysWithValues: try Participant.fetchAll(db).map { ($0.id, $0.name) }))
            }
            guard AISource.isCloud, let token = AISource.sessionToken else { return memories = [] }
            await BillingModel.shared.refresh()
            memories = try await AppServices.relay.memories(sessionToken: token)
            error = nil
        } catch {
            self.error = AppServices.syncMessage(for: error)
        }
    }

    private func act(_ operation: @escaping (RelayClient, String) async throws -> Void) {
        Task {
            error = await MemoryActions.run(operation)
            await reload()
        }
    }
}

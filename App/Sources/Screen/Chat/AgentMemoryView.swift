import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

struct AgentMemoryView: View {
    @State private var memories: [CloudMemory] = []
    @State private var ledgerNames: [EntityID: String] = [:]
    @State private var participantNames: [EntityID: String] = [:]
    @State private var selected: CloudMemory?
    @State private var error: String?
    @State private var account = AccountModel.shared
    @State private var showsLogin = false
    @AppStorage(AISource.choiceKey) private var choice = AISource.cloud.rawValue

    private var mine: [CloudMemory] { sorted(memories.filter { $0.subjectParticipantId == nil }) }
    private var pending: [CloudMemory] { mine.filter { $0.source == "inferred" } }
    private var confirmed: [CloudMemory] { mine.filter { $0.source != "inferred" } }

    var body: some View {
        List {
            if !account.isSignedIn || AISource.sessionToken == nil {
                Section {
                    emptyState("登录后，Musubi 会记住你", detail: "聊天里说过的忌口、过敏和旅行习惯会被记下，推荐和安排时自动照顾到。") {
                        Button("登录") { showsLogin = true }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                    }
                }
            } else if !AISource.isCloud {
                Section {
                    emptyState("当前的 AI 来源不保存记忆", detail: "切换到 Musubicho Cloud 后，聊天里说过的偏好会被记住。") {
                        Button("切换到 Musubicho Cloud") { choice = AISource.cloud.rawValue }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                    }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Musubi 从聊天里记下这些，用来推荐和安排。只有你能看到。").foregroundStyle(.secondary)
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                    .font(.footnote)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xs, bottom: 0, trailing: Spacing.xs))
                }
                if mine.isEmpty {
                    Section { emptyState("还没有保存的记忆", detail: "聊天时提到忌口、过敏或旅行习惯，Musubi 会自动记下。") }
                }
                if !pending.isEmpty {
                    Section {
                        ForEach(pending) { pendingRow($0) }
                    } header: {
                        Label("待你确认 · \(pending.count)", systemImage: "sparkles").foregroundStyle(Color.kin)
                    }
                }
                section("每次都用", footer: "每次聊天都告诉 AI，推荐和安排时一定会避开或照顾到。", confirmed.filter(\.resident))
                section("聊到相关的事才用", footer: "只在那类话题里告诉 AI，平时不占用对话。", confirmed.filter { !$0.resident })
                Section { companionsLink }
                if let status = BillingModel.shared.status { quota(status) }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .navigationTitle("记忆")
        .task(id: account.isSignedIn) { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $showsLogin) { LoginView { showsLogin = false } }
        .sheet(item: $selected) { memory in
            AgentMemoryDetailView(memory: memory, place: place(memory)) { Task { await reload() } }
        }
    }

    @ViewBuilder
    private func section(_ title: String, footer: String, _ rows: [CloudMemory]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row($0) }
            } header: {
                Text(title)
            } footer: {
                Text(footer)
            }
        }
    }

    private var companionsLink: some View {
        let groups = companionGroups
        let count = groups.reduce(0) { $0 + $1.memories.count }
        let people = Set(groups.map(\.name)).count
        return NavigationLink {
            CompanionMemoriesView(groups: groups, select: { selected = $0 }, forget: { memory in act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } })
        } label: {
            HStack(spacing: Spacing.m) {
                HStack(spacing: -10) {
                    ForEach(Array(groups.prefix(2).enumerated()), id: \.offset) { CompanionAvatar(name: $0.element.name) }
                    if groups.isEmpty { IconTile(symbol: "person.2.fill", color: .kin) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("同行人的记忆").font(.body.weight(.medium))
                    Text(groups.isEmpty ? "在账本里提到同行人的忌口、过敏会记在这里" : "\(people) 人 · \(count) 条 · 账本成员都能看到")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .listRowBackground(Color.cardBackground)
    }

    private func quota(_ status: BillingStatus) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(alignment: .firstTextBaseline) {
                    Text("本期记忆额度").font(.subheadline)
                    Spacer()
                    Text("\(status.memoryPercentUsed)%").font(.system(.footnote, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text("· \(status.resetsAt.formatted(MemoryLabels.monthDay))重置").font(.footnote).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(min(status.memoryPercentUsed, 100)), total: 100).tint(Color.kin)
                Text(status.memoryPercentUsed >= 100 ? "本期额度已用完。聊天照常，只是不再记新的。" : "用完后聊天照常，只是不再记新的。")
                    .font(.caption).foregroundStyle(status.memoryPercentUsed >= 100 ? .orange : .secondary)
            }
            .listRowBackground(Color.cardBackground)
        }
    }

    private func emptyState(_ title: String, detail: String) -> some View {
        emptyState(title, detail: detail) { EmptyView() }
    }

    private func emptyState(_ title: String, detail: String, @ViewBuilder actions: () -> some View) -> some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image("state-memory").resizable().scaledToFit().frame(width: 120, height: 120)
            }
        } description: {
            Text(detail)
        } actions: {
            actions()
        }
        .listRowBackground(Color.clear)
    }

    private func pendingRow(_ memory: CloudMemory) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Button { selected = memory } label: {
                HStack(alignment: .top, spacing: Spacing.m) {
                    IconTile(symbol: MemoryLabels.symbol(memory.dimension), color: .kin)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(memory.text).font(.body.weight(.medium)).foregroundStyle(.primary)
                        Text(memory.observations < 2 ? "只见过 1 次，确认或再见到一次才会用" : "见过 \(memory.observations) 次，已在用")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: Spacing.s) {
                Button { act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } } label: {
                    Text("不对，忘记").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.pageBackground, in: Capsule())
                }
                Button { act { try await $0.confirmMemory(sessionToken: $1, id: memory.id) } } label: {
                    Text("对，记住").font(.subheadline.weight(.semibold)).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.accentColor, in: Capsule())
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, Spacing.xs)
        .listRowBackground(Color.cardBackground)
    }

    private func row(_ memory: CloudMemory) -> some View {
        Button { selected = memory } label: {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: MemoryLabels.symbol(memory.dimension), color: .kin)
                VStack(alignment: .leading, spacing: 2) {
                    Text(memory.text).font(.body.weight(.medium)).foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text(memory.resident ? MemoryLabels.featureTitle(memory.feature) : MemoryLabels.moment(memory.feature))
                        if let scope = scope(memory) {
                            Text(scope).font(.caption)
                                .padding(.horizontal, Spacing.s).padding(.vertical, 1)
                                .background(Color.pageBackground, in: Capsule())
                        }
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: Spacing.s)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.cardBackground)
        .swipeActions(edge: .trailing) {
            Button("忘记", role: .destructive) { act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } }
        }
    }

    private func scope(_ memory: CloudMemory) -> String? {
        var parts: [String] = []
        if memory.lifetime == "trip", let ledger = memory.ledgerId { parts.append(ledgerNames[ledger] ?? "本次行程") }
        if let expiresAt = memory.expiresAt { parts.append("至 \(Date(timeIntervalSince1970: expiresAt / 1000).formatted(MemoryLabels.monthDay))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func place(_ memory: CloudMemory) -> String? {
        memory.ledgerId.map { ledgerNames[$0] ?? "已归档账本" }
    }

    private func sorted(_ list: [CloudMemory]) -> [CloudMemory] {
        let order = { (memory: CloudMemory) in MemoryLabels.dimensions.firstIndex(of: memory.dimension) ?? MemoryLabels.dimensions.count }
        return list.sorted { (order($0), $0.recordedAt) < (order($1), $1.recordedAt) }
    }

    private var companionGroups: [CompanionMemoriesView.Group] {
        var result: [CompanionMemoriesView.Group] = []
        for memory in sorted(memories.filter { $0.subjectParticipantId != nil }) {
            let id = "\(memory.ledgerId?.description ?? "")/\(memory.subjectParticipantId?.description ?? "")"
            if let index = result.firstIndex(where: { $0.id == id }) {
                result[index].memories.append(memory)
            } else {
                let name = memory.subjectParticipantId.flatMap { participantNames[$0] } ?? "同行人"
                result.append(.init(id: id, ledger: place(memory) ?? "", name: name, memories: [memory]))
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

final class AgentMemoryViewController: UIHostingController<AgentMemoryView> {
    init() {
        super.init(rootView: AgentMemoryView())
        title = "记忆"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard presentingViewController != nil, navigationController?.viewControllers.first === self else { return }
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }
}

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
            if DeveloperMode.isSandbox {
                Section {
                    emptyState("Sample data doesn't save memories", detail: "Memories are saved only with Nyatabi Cloud, which sample data doesn't use.")
                }
            } else if !account.isSignedIn || AISource.sessionToken == nil {
                Section {
                    emptyState("Sign in and Musubi will remember you", detail: "Food restrictions, allergies, and travel habits you mention in chats are saved and taken into account in recommendations and plans.") {
                        Button("Sign In") { showsLogin = true }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                    }
                }
            } else if !AISource.isCloud {
                Section {
                    emptyState("This AI source doesn't save memories", detail: "Switch to Nyatabi Cloud and preferences you mention in chats will be remembered.") {
                        Button("Switch to Nyatabi Cloud") { choice = AISource.cloud.rawValue }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                    }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Musubi saved these from your chats to use in recommendations and plans. Only you can see them.").foregroundStyle(.secondary)
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                    .font(.footnote)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xs, bottom: 0, trailing: Spacing.xs))
                }
                if mine.isEmpty {
                    Section { emptyState("No saved memories yet", detail: "Mention food restrictions, allergies, or travel habits in a chat and Musubi will save them automatically.") }
                }
                if !pending.isEmpty {
                    Section {
                        ForEach(pending) { pendingRow($0) }
                    } header: {
                        Label("Needs your review · \(pending.count)", musubi: "sparkles", size: 14, monochrome: true).foregroundStyle(Color.kin)
                    }
                }
                section("Always Used", footer: "Shared with Musubi in every chat, so recommendations and plans always take it into account.", confirmed.filter(\.resident))
                section("Used When Relevant", footer: "Shared with Musubi only when that kind of topic comes up; not used otherwise.", confirmed.filter { !$0.resident })
                Section { companionsLink }
                if let status = BillingModel.shared.status { quota(status) }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .navigationTitle("Memories")
        .task(id: account.isSignedIn) { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $showsLogin) { LoginView { showsLogin = false } }
        .sheet(item: $selected) { memory in
            AgentMemoryDetailView(memory: memory, place: place(memory)) { Task { await reload() } }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, footer: LocalizedStringKey, _ rows: [CloudMemory]) -> some View {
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
                    Text("Companion Memories").font(.body.weight(.medium))
                    Text(groups.isEmpty ? String(localized: "Companions' food restrictions and allergies mentioned in a ledger are saved here") : [String(localized: "\(people) people"), String(localized: "\(count) items"), String(localized: "visible to ledger members")].joined(separator: " · "))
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
                    Text("Memory quota this period").font(.subheadline)
                    Spacer()
                    Text(status.memoryPercentUsed, format: .percent).font(.system(.footnote, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text("· resets \(status.resetsAt.formatted(MemoryLabels.monthDay))").font(.footnote).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(min(status.memoryPercentUsed, 100)), total: 100).tint(Color.kin)
                Text(status.memoryPercentUsed >= 100 ? "This period's quota is used up. Chat works as usual; new memories just aren't saved." : "Once it's used up, chat works as usual; new memories just aren't saved.")
                    .font(.caption).foregroundStyle(status.memoryPercentUsed >= 100 ? .orange : .secondary)
            }
            .listRowBackground(Color.cardBackground)
        }
    }

    private func emptyState(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        emptyState(title, detail: detail) { EmptyView() }
    }

    private func emptyState(_ title: LocalizedStringKey, detail: LocalizedStringKey, @ViewBuilder actions: () -> some View) -> some View {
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
                        Text(memory.observations < 2 ? String(localized: "Mentioned once. Used after you confirm or mention it again.") : String(localized: "Mentioned \(memory.observations) times · in use"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: Spacing.s) {
                Spacer()
                Button("No, Forget It") { act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } }
                    .buttonStyle(.bordered)
                    .tint(.secondary)
                Button("Yes, Remember") { act { try await $0.confirmMemory(sessionToken: $1, id: memory.id) } }
                    .buttonStyle(.borderedProminent)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.small)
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
            Button("Forget", role: .destructive) { act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } }
        }
    }

    private func scope(_ memory: CloudMemory) -> String? {
        var parts: [String] = []
        if memory.lifetime == "trip", let ledger = memory.ledgerId { parts.append(ledgerNames[ledger] ?? String(localized: "This trip")) }
        if let expiresAt = memory.expiresAt { parts.append(MemoryLabels.until(expiresAt)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func place(_ memory: CloudMemory) -> String? {
        memory.ledgerId.map { ledgerNames[$0] ?? String(localized: "Deleted ledger") }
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
                let name = memory.subjectParticipantId.flatMap { participantNames[$0] } ?? String(localized: "Companion")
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
        title = String(localized: "Memories")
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

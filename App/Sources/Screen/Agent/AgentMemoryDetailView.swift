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
                                    .foregroundStyle(tag == MemoryLabels.inferredTag(memory) ? Color.kin : .primary)
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Color.cardBackground, in: Capsule())
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xs, bottom: Spacing.s, trailing: Spacing.xs))
                }
                if !sources.isEmpty {
                    Section("Based On") {
                        ForEach(sources, id: \.self) { source in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("“\(source.evidence)”")
                                Text(origin(source)).font(.footnote).foregroundStyle(.secondary)
                            }
                            .listRowBackground(Color.cardBackground)
                        }
                    }
                }
                Section("When It's Used") {
                    Text(MemoryLabels.usage(feature: memory.feature, resident: memory.resident))
                        .font(.subheadline)
                        .listRowBackground(Color.cardBackground)
                }
                if memory.subjectParticipantId != nil {
                    Section("Who Can See It") {
                        Text("Members of \(place ?? String(localized: "this ledger")) can see it, and any member can delete it. \(MemoryLabels.recorded(memory)).")
                            .font(.subheadline)
                            .listRowBackground(Color.cardBackground)
                    }
                }
                if let error { Text(error).foregroundStyle(.red).listRowBackground(Color.cardBackground) }
                if memory.source == "inferred" {
                    Section {
                        Button { act { try await $0.confirmMemory(sessionToken: $1, id: memory.id) } } label: {
                            Text("Yes, Remember").font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity)
                        }
                        .listRowBackground(Color.accentColor)
                    }
                }
                Section {
                    Button("Forget This", role: .destructive) { act { try await $0.forgetMemory(sessionToken: $1, id: memory.id) } }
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
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        draft = memory.text
                        rewriting = true
                    } label: {
                        Label("Rewrite", musubi: "square.and.pencil", size: 22)
                    }
                }
            }
            .alert("Rewrite This Memory", isPresented: $rewriting) {
                TextField("In your own words", text: $draft)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let text = draft
                    act { try await $0.rewriteMemory(sessionToken: $1, id: memory.id, text: text) }
                }
            } message: {
                Text("Your wording will be used from now on.")
            }
            .task { await load() }
        }
        .presentationDetents([.large])
    }

    private func origin(_ source: CloudMemoryDetail.Source) -> String {
        let when = Date(timeIntervalSince1970: source.at / 1000).formatted(MemoryLabels.monthDay.hour().minute())
        let scope = source.scope == "home" ? String(localized: "Home chat") : source.ledgerId.map { ledgerNames[$0] ?? String(localized: "Deleted ledger") } ?? String(localized: "Chat")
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

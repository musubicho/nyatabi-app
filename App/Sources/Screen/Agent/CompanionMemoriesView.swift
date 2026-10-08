import LedgerSync
import SwiftUI

struct CompanionMemoriesView: View {
    struct Group: Identifiable {
        var id: String
        var ledger: String
        var name: String
        var memories: [CloudMemory]
    }

    var groups: [Group]
    var select: (CloudMemory) -> Void
    var forget: (CloudMemory) -> Void

    private var byLedger: [Group] { groups.sorted { $0.ledger < $1.ledger } }

    var body: some View {
        List {
            Text("When you mention a companion's food restrictions, allergies, or health in a ledger, it's saved in that ledger. All members can see it, and any member can delete it.")
                .font(.footnote).foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xs, bottom: 0, trailing: Spacing.xs))
            if groups.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("No companion memories yet")
                    } icon: {
                        Image("state-memory").resizable().scaledToFit().frame(width: 120, height: 120)
                    }
                } description: {
                    Text("When you mention a companion's food restrictions, allergies, or health in a ledger, it's saved in that ledger.")
                }
                .listRowBackground(Color.clear)
            }
            ForEach(Array(byLedger.enumerated()), id: \.element.id) { index, group in
                Section {
                    HStack(spacing: Spacing.m) {
                        CompanionAvatar(name: group.name)
                        Text(group.name).font(.body.weight(.semibold))
                        Spacer()
                        Text("\(group.memories.count) items").font(.footnote).foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.cardBackground)
                    ForEach(group.memories) { row($0) }
                } header: {
                    if index == 0 || byLedger[index - 1].ledger != group.ledger {
                        Label(group.ledger, musubi: "book.closed", size: 14, monochrome: true)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .navigationTitle("Companions")
    }

    private func row(_ memory: CloudMemory) -> some View {
        Button { select(memory) } label: {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(memory.text).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(verbatim: "\(MemoryLabels.featureTitle(memory.feature)) · \(MemoryLabels.recorded(memory))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: Spacing.s)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.leading, 32 + Spacing.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.cardBackground)
        .swipeActions(edge: .trailing) {
            Button("Forget", role: .destructive) { forget(memory) }
        }
    }
}

struct CompanionAvatar: View {
    var name: String

    var body: some View {
        Text(String(name.suffix(1)))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.kin)
            .frame(width: 32, height: 32)
            .background(Color.kin.opacity(0.16), in: Circle())
            .background(Color.cardBackground, in: Circle().inset(by: -2))
            .accessibilityHidden(true)
    }
}

import LedgerDomain
import LedgerPersistence
import SwiftUI

struct PlanProposalCardView: View {
    var state: ProposalState
    var proposal: Result<PlanProposal, Error>
    var addedTitles: Set<String>
    var onAccept: ([Int]) -> Void
    var onDismiss: () -> Void
    var onOpen: () -> Void

    @State private var unselected: Set<Int> = []

    static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch proposal {
            case .success(let proposal):
                let rows = visibleRows(proposal)
                Label(proposal.plans.allSatisfy { $0.startDate == nil } ? "Want to go · \(proposal.plans.count)" : "Plans · \(proposal.plans.count)", systemImage: "star")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(rows, id: \.self) { index in
                        row(proposal.plans[index], index: index)
                        if index != rows.last { Divider().padding(.leading, 44) }
                    }
                }
                footer(count: proposal.plans.count - unselected.count, added: rows.count)
            case .failure(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .chatCard()
        .opacity(state == .dismissed ? 0.55 : 1)
        .padding(.vertical, 4)
    }

    private func visibleRows(_ proposal: PlanProposal) -> [Int] {
        guard state == .accepted else { return Array(proposal.plans.indices) }
        return proposal.plans.indices.filter { addedTitles.contains(Self.key(proposal.plans[$0].title)) }
    }

    private func row(_ item: PlanProposal.Item, index: Int) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            PlanTile(kind: item.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.semibold))
                Text(detail(item)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if state == .pending {
                Button {
                    if unselected.contains(index) { unselected.remove(index) } else { unselected.insert(index) }
                } label: {
                    Image(systemName: unselected.contains(index) ? "circle" : "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(unselected.contains(index) ? Color.secondary : Color.accentColor)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(unselected.contains(index) ? "Select “\(item.title)”" : "Don't add “\(item.title)”")
            }
        }
        .padding(.vertical, 8)
    }

    private func detail(_ item: PlanProposal.Item) -> String {
        var parts: [String] = []
        if let date = item.startDate { parts.append([Self.monthDay(date), item.startTime].compactMap { $0 }.joined(separator: " ")) }
        parts.append(PlanStyle.label(for: item.kind))
        if let area = item.place?.area, !area.isEmpty { parts.append(area) }
        if let note = item.note, !note.isEmpty { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    private static func monthDay(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
    }

    @ViewBuilder
    private func footer(count: Int, added: Int) -> some View {
        switch state {
        case .pending:
            HStack(spacing: Spacing.s) {
                Spacer()
                Button("Not Now", role: .cancel, action: onDismiss).buttonStyle(.glass)
                Button("Add \(count)") {
                    guard case .success(let proposal) = proposal else { return }
                    onAccept(proposal.plans.indices.filter { !unselected.contains($0) })
                }
                .buttonStyle(.glassProminent)
                .disabled(count == 0)
            }
        case .accepted:
            HStack {
                Label("Added \(added)", systemImage: "checkmark.circle.fill").foregroundStyle(Color.matcha)
                Spacer()
                Button("Open Plans", action: onOpen).buttonStyle(.glass)
            }
        case .dismissed:
            Text("Dismissed").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

import LedgerDomain
import LedgerPersistence
import SwiftUI

struct PlanChangesCardView: View {
    var state: ProposalState
    var proposal: Result<PlanChangeProposal, Error>
    var plans: [Plan]
    var onAccept: ([Int]) -> Void
    var onDismiss: () -> Void
    var onOpen: () -> Void

    @State private var unselected: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch proposal {
            case .success(let proposal):
                Label("Plan changes · \(proposal.changes.count)", systemImage: "calendar.badge.clock")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(proposal.changes.indices, id: \.self) { index in
                        row(proposal.changes[index], index: index)
                        if index != proposal.changes.indices.last { Divider().padding(.leading, 44) }
                    }
                }
                footer(count: proposal.changes.count - unselected.count)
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

    private func row(_ change: PlanChangeProposal.Change, index: Int) -> some View {
        let plan = state == .pending ? change.match(in: plans) : nil
        let title = change.plan.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let kind = plan?.kind ?? plans.first { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == title }?.kind
        return HStack(alignment: .top, spacing: Spacing.m) {
            PlanTile(kind: kind ?? .other)
            VStack(alignment: .leading, spacing: 2) {
                Text(change.plan).font(.body.weight(.semibold))
                Text(detail(change, plan: plan)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                .accessibilityLabel(unselected.contains(index) ? "Select the change to “\(change.plan)”" : "Don't change “\(change.plan)”")
            }
        }
        .padding(.vertical, 8)
    }

    private func detail(_ change: PlanChangeProposal.Change, plan: Plan?) -> String {
        switch change.action {
        case .reschedule:
            let after = plan.map { change.applied(to: $0) }
            let from = plan.map { Self.when($0.startDate, $0.startTime) } ?? ""
            let to = Self.when(after?.startDate ?? change.startDate, after?.startTime ?? change.startTime)
            return from.isEmpty ? String(localized: "Move to \(to)") : "\(from) → \(to)"
        case .cancel: return String(localized: "Cancel plan")
        case .restore: return String(localized: "Restore")
        case .editNote:
            let note = (change.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return note.isEmpty ? String(localized: "Clear note") : String(localized: "Note: \(note)")
        case .relocate: return String(localized: "Place: \(change.location ?? "")")
        }
    }

    private static func when(_ date: String?, _ time: String?) -> String {
        let day = date.map { date -> String in
            let parts = date.split(separator: "-").compactMap { Int($0) }
            return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
        }
        return [day, time].compactMap { $0 }.joined(separator: " ")
    }

    @ViewBuilder
    private func footer(count: Int) -> some View {
        switch state {
        case .pending:
            HStack(spacing: Spacing.s) {
                Spacer()
                Button("Not Now", role: .cancel, action: onDismiss).buttonStyle(.glass)
                Button("Apply \(count)") {
                    guard case .success(let proposal) = proposal else { return }
                    onAccept(proposal.changes.indices.filter { !unselected.contains($0) })
                }
                .buttonStyle(.glassProminent)
                .disabled(count == 0)
            }
        case .accepted:
            HStack {
                Label("Updated", systemImage: "checkmark.circle.fill").foregroundStyle(Color.matcha)
                Spacer()
                Button("Open Plans", action: onOpen).buttonStyle(.glass)
            }
        case .dismissed:
            Text("Dismissed").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

import LedgerDomain
import LedgerPersistence
import SwiftUI

struct MoveExpenseSummary: Hashable {
    var merchant: String
    var category: String?
    var total: Money
    var ledgerName: String
    var shareCount: Int
    var carriesExtras: Bool
}

struct MoveExpenseSheet: View {
    let expenseId: EntityID
    let summary: MoveExpenseSummary
    var store: LedgerStore = AppServices.store
    let onMoved: (MovedExpense, Ledger) -> Void
    let onClose: () -> Void

    @State private var targets: [MoveTarget] = []
    @State private var plan: MovePlan?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Spacing.m) {
                        IconTile(symbol: CategoryStyle.symbol(for: summary.category, merchant: summary.merchant),
                                 color: Color(uiColor: CategoryStyle.color(for: summary.category)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.merchant).font(.body.weight(.medium)).lineLimit(1)
                            Text(origin).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: Spacing.s)
                        Text(summary.total.formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                }
                .listRowBackground(Color.cardBackground)
                section("Active", targets.filter { $0.ledger.archivedAt == nil })
                section("Completed", targets.filter { $0.ledger.archivedAt != nil })
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .listSectionSpacing(Spacing.l)
            .navigationTitle("Move to Ledger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onClose) }
            }
            .navigationDestination(item: $plan) { plan in
                MoveExpenseConfirmView(plan: plan, summary: summary) { move(to: plan.target, leavingOut: $0) }
            }
            .alert("Couldn't move", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
        .task {
            do { targets = try store.moveTargets(expenseId: expenseId) }
            catch { self.error = NetworkFailure.message(error) }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ targets: [MoveTarget]) -> some View {
        if !targets.isEmpty {
            Section(title) {
                ForEach(targets) { target in
                    Button { choose(target) } label: { row(target) }
                        .buttonStyle(.plain)
                        .disabled(target.blocked != nil)
                        .listRowBackground(Color.cardBackground)
                }
            }
        }
    }

    private func row(_ target: MoveTarget) -> some View {
        HStack(spacing: Spacing.m) {
            Image("cover-" + LedgerCovers.cover(type: target.ledger.type, name: target.ledger.name))
                .resizable().scaledToFit().frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(target.ledger.name).font(.body.weight(.medium)).lineLimit(1)
                Text(blockReason(target.blocked) ?? facts(target)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: Spacing.s)
            if target.blocked == nil {
                Text(status(target)).font(.footnote).lineLimit(1)
                    .foregroundStyle(target.missingNames.isEmpty && !target.needsRate ? AnyShapeStyle(Color.matcha) : AnyShapeStyle(.secondary))
            }
        }
        .opacity(target.blocked == nil ? 1 : 0.45)
        .contentShape(Rectangle())
    }

    private var origin: String {
        summary.shareCount > 1
            ? String(localized: "In “\(summary.ledgerName)” · split by \(summary.shareCount)")
            : String(localized: "In “\(summary.ledgerName)”")
    }

    private func facts(_ target: MoveTarget) -> String {
        let range = target.ledger.isTrip ? DayFormat.range(target.ledger.startsOn, target.ledger.endsOn) : nil
        return [range, target.ledger.settlementCurrency, String(localized: "\(target.memberCount) people")].compactMap { $0 }.joined(separator: " · ")
    }

    private func status(_ target: MoveTarget) -> String {
        let missing: String? = switch target.missingNames.count {
        case 0: nil
        case 1: String(localized: "\(target.missingNames[0]) isn't in")
        default: String(localized: "\(target.missingNames.count) not in")
        }
        let rate = target.needsRate ? String(localized: "No \(summary.total.currency) rate") : nil
        let parts = [missing, rate].compactMap { $0 }
        return parts.isEmpty ? String(localized: "Everyone's in") : parts.joined(separator: " · ")
    }

    private func blockReason(_ block: MoveBlock?) -> String? {
        switch block {
        case nil: nil
        case .completed: String(localized: "Done; reopen it to add expenses")
        case .readOnly: String(localized: "You can only view this ledger")
        case .ambiguousName(let name): String(localized: "More than one “\(name)” here")
        }
    }

    private func choose(_ target: MoveTarget) {
        do {
            let plan = try store.movePlan(expenseId: expenseId, to: target.ledger.id)
            if plan.needsConfirmation { self.plan = plan } else { move(to: target.ledger, leavingOut: []) }
        } catch { self.error = NetworkFailure.message(error) }
    }

    private func move(to ledger: Ledger, leavingOut: Set<EntityID>) {
        do { onMoved(try store.moveExpense(id: expenseId, to: ledger.id, leavingOut: leavingOut), ledger) }
        catch { self.error = NetworkFailure.message(error) }
    }
}

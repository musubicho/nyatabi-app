import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension LedgerViewController {
    func observeChecklistPeople() {
        let store = AppServices.store
        observations.append(ValueObservation.tracking { [ledger] db in
            try Member.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).fetchAll(db)
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] members in
            guard let self else { return }
            claimedParticipantIds = Set(members.map(\.participantId))
            othersJoined = members.contains { $0.actorId != store.actorId }
            guard ledger.isTrip else { return }
            applyFilter()
        })
    }

    var checklist: TripChecklist? {
        guard !filter.isActive, !isReadOnly, ledger.isTrip else { return nil }
        let unclaimed = participants.filter { !claimedParticipantIds.contains($0.id) }
        let list = TripChecklist(ledger: ledger, plans: Array(plans.values), unclaimed: unclaimed, othersJoined: othersJoined,
                                 dismissed: dismissedChecklist, now: .now)
        return list.items.isEmpty ? nil : list
    }

    private var dismissedKey: String { "checklistDismissed.\(ledger.id)" }

    private var dismissedChecklist: Set<TripChecklistItem> {
        Set((UserDefaults.standard.stringArray(forKey: dismissedKey) ?? []).compactMap(TripChecklistItem.init(rawValue:)))
    }

    func appendChecklist(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        guard let checklist else { return }
        snapshot.appendSections([.checklist])
        snapshot.appendItems(checklist.items.map { .checklist($0) }, toSection: .checklist)
    }

    func configureChecklistCell(_ cell: UICollectionViewListCell, _ item: TripChecklistItem) {
        guard let checklist else { cell.contentConfiguration = nil; return }
        let row: (String, String, String) = switch item {
        case .lodging: ("bed.double", "订住宿", Self.lodgingDetail(checklist.unbookedLodging))
        case .ideas: ("mappin.and.ellipse", "想去哪", AISource.unavailableReason == nil ? "问 AI，或自己加" : "加几个想去的地方")
        case .invite: ("person.badge.plus", "叫上同行的人", Self.inviteDetail(checklist.unclaimedNames))
        }
        cell.contentConfiguration = UIHostingConfiguration {
            TileRow(title: row.1, subtitle: row.2, chevron: true) {
                Image(systemName: row.0)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            } trailing: {
                EmptyView()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("checklist-\(item.rawValue)")
        }
        .margins(.vertical, 10).margins(.leading, Spacing.m)
    }

    func selectChecklistItem(_ item: TripChecklistItem) {
        switch item {
        case .lodging:
            if let first = checklist?.unbookedLodging.first { openPlan(first.id) } else { addPlan(on: ledger.startsOn) }
        case .ideas:
            guard AISource.unavailableReason == nil, let chat = openChat() else { return addPlan(on: nil) }
            chat.composer.text = "\(ledger.name)还有哪些值得去？"
            if let coordinator = navigationController?.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in chat.composer.focusInput(true) }
            } else {
                chat.composer.focusInput(true)
            }
        case .invite:
            navigationController?.pushViewController(InviteViewController(ledger: ledger), animated: true)
        }
    }

    func checklistMenu(_ item: TripChecklistItem) -> UIContextMenuConfiguration {
        UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            UIMenu(children: [UIAction(title: "不需要", image: UIImage(systemName: "eye.slash")) { _ in self?.dismissChecklistItem(item) }])
        })
    }

    private func dismissChecklistItem(_ item: TripChecklistItem) {
        UserDefaults.standard.set(dismissedChecklist.union([item]).map(\.rawValue).sorted(), forKey: dismissedKey)
        applyFilter()
    }

    private static func lodgingDetail(_ plans: [Plan]) -> String {
        guard !plans.isEmpty else { return "还没加住宿" }
        return plans.map { plan in
            let nights = plan.startDate.flatMap { start in plan.endDate.flatMap { LocalClock.days(from: start, to: $0) } }
            return nights.map { "\(plan.title) \($0) 晚" } ?? plan.title
        }.joined(separator: "、") + "还没订"
    }

    private static func inviteDetail(_ names: [String]) -> String {
        names.prefix(3).joined(separator: "、") + (names.count > 3 ? "等 \(names.count) 人" : "") + "还没加入"
    }
}

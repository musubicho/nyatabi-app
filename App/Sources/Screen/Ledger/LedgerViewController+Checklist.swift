import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension LedgerViewController {
    func observeChecklistPeople() {
        let store = AppServices.store
        observations.append(ValueObservation.tracking { [ledger] db in
            try Member.fetchAll(db, sql: """
                SELECT m.* FROM member m JOIN participant p ON p.id = m.participantId
                WHERE m.ledgerId = ? AND m.deletedAt IS NULL AND p.deletedAt IS NULL AND p.isGuest = 0
                """, arguments: [ledger.id])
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
                                 dismissed: dismissedChecklist.union(DeveloperMode.isSandbox ? [.invite] : []), now: .now)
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
        case .lodging: ("bed.double", String(localized: "Book Lodging"), Self.lodgingDetail(checklist.unbookedLodging))
        case .ideas: ("mappin.and.ellipse", String(localized: "Places to Go"), AISource.unavailableReason == nil ? String(localized: "Ask Musubi or add your own") : String(localized: "Add a few places you want to go"))
        case .invite: ("person.badge.plus", String(localized: "Invite Companions"), Self.inviteDetail(checklist.unclaimedNames))
        }
        cell.contentConfiguration = UIHostingConfiguration {
            TileRow(title: row.1, subtitle: row.2, chevron: true) {
                IconTile(symbol: row.0, color: .accentColor)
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
            chat.composer.text = String(localized: "What else is worth visiting on \(ledger.name)?")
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
            UIMenu(children: [UIAction(title: String(localized: "Not Needed"), image: MusubiIcon.uiImage(for: "eye.slash")) { _ in self?.dismissChecklistItem(item) }])
        })
    }

    private func dismissChecklistItem(_ item: TripChecklistItem) {
        UserDefaults.standard.set(dismissedChecklist.union([item]).map(\.rawValue).sorted(), forKey: dismissedKey)
        applyFilter()
    }

    private static func lodgingDetail(_ plans: [Plan]) -> String {
        guard !plans.isEmpty else { return String(localized: "No lodging added yet") }
        let list = plans.map { plan in
            let nights = plan.startDate.flatMap { start in plan.endDate.flatMap { LocalClock.days(from: start, to: $0) } }
            return nights.map { "\(plan.title) \(String(localized: "\($0) nights"))" } ?? plan.title
        }.formatted(.list(type: .and))
        return String(localized: "Not booked yet: \(list)")
    }

    private static func inviteDetail(_ names: [String]) -> String {
        let shown = names.prefix(3).formatted(.list(type: .and))
        return names.count > 3 ? String(localized: "Not joined yet: \(shown) and others, \(names.count) in all") : String(localized: "Not joined yet: \(shown)")
    }
}

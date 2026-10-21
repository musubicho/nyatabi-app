import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension GroupChatViewController {
    func weatherRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, EntityID> {
        UICollectionView.CellRegistration { [weak self] cell, _, id in
            guard let self, let row = rows[id], let message = timeline?.messages.last(where: { $0.id == id }) else { return }
            let state = message.cardState.flatMap { ProposalState(rawValue: $0.rawValue) } ?? .dismissed
            let kinds = WeatherCardText.kinds(row.weather, store: AppServices.store)
            let card = WeatherCardConfiguration(
                notice: row.weather, state: state, readOnly: isReadOnly || people.me == nil, busy: pollBusy.contains(id),
                settledBy: message.resolvedBy.flatMap(people.name(ofParticipant:)), timeZone: (row.weather?.timeZone ?? ledger.timeZone).flatMap(TimeZone.init(identifier:)) ?? .current,
                planKind: kinds.plan, backupKind: kinds.backup,
                onSwitch: { [weak self] in self?.settleWeather(id, applied: true) },
                onDismiss: { [weak self] in self?.settleWeather(id, applied: false) })
            cell.contentConfiguration = GroupAgentCardConfiguration(card: card, showsSender: row.showsSender, invocation: nil, interactive: !isReadOnly)
            cell.backgroundConfiguration = .clear()
        }
    }

    private func settleWeather(_ id: EntityID, applied: Bool) {
        guard let me = people.me, let notice = rows[id]?.weather, !pollBusy.contains(id) else { return }
        let ledgerId = ledger.id
        let senderName = people.participants[me]?.name ?? ""
        pollBusy.insert(id)
        render(reconfiguring: [.message(id)])
        Task { [weak self] in
            do {
                let won = try await AppServices.group.resolveWeather(ledgerId: ledgerId, id: id, participantId: me, state: applied ? .accepted : .dismissed)
                if won, applied {
                    if notice.alternativeId != nil {
                        try AppServices.store.switchForWeather(notice)
                    } else {
                        try await AppServices.group.send(ledgerId: ledgerId, body: "@\(GroupPeople.agentName) \(WeatherCardText.findPrompt(notice))",
                                                   mentions: [GroupMessage.agentParticipantId], replyTo: id, images: [], participantId: me, senderName: senderName)
                    }
                }
            } catch {
                Toast.show(String(localized: "Couldn't switch the plan"), detail: NetworkFailure.message(error), style: .failure)
            }
            self?.pollBusy.remove(id)
            self?.render(reconfiguring: [.message(id)])
        }
    }
}

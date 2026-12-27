import CoreLocation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension GroupChatViewController {
    private static let locator = CLLocationManager()

    func pollRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, EntityID> {
        UICollectionView.CellRegistration { [weak self] cell, _, id in
            guard let self, let row = rows[id], let message = timeline?.messages.last(where: { $0.id == id }), let poll = presentation(message) else { return }
            let card = GroupPollCardConfiguration(poll: poll, author: message.isAgent ? nil : row.sender, busy: pollBusy.contains(id), events: pollEvents(id))
            if message.isAgent {
                cell.contentConfiguration = GroupAgentCardConfiguration(card: card, showsSender: row.showsSender,
                                                                        invocation: row.invocation.flatMap { $0.endsRun ? $0.footnote : nil })
            } else {
                cell.contentConfiguration = GroupAgentCardConfiguration(card: card, showsSender: false, invocation: nil)
            }
            cell.backgroundConfiguration = .clear()
        }
    }

    func openPollComposer() {
        guard !isReadOnly, let participantId = people.me, presentedViewController == nil else { return }
        let senderName = people.participants[participantId]?.name ?? ""
        let ledgerId = ledger.id
        composer.focusInput(false)
        let sheet = GroupPollComposerViewController(ledgerId: ledgerId) { [weak self] draft in
            try await AppServices.group.sendPoll(ledgerId: ledgerId, poll: draft, participantId: participantId, senderName: senderName)
            self?.dismiss(animated: true)
            self?.scrollToBottom(animated: true)
        }
        present(UINavigationController(rootViewController: sheet), animated: true)
    }

    func observePlaceDetails() {
        placeObserving = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: GroupPlaceDetails.changed).map({ _ in () }) {
                self?.reconfigurePolls()
            }
        }
    }

    func reconfigurePolls() {
        let shown = timeline?.messages.filter { $0.poll != nil || $0.card?.kind == .proposal } ?? []
        render(reconfiguring: Set(shown.map(\.id)).filter { rows[$0] != nil }.map { .message($0) })
    }

    func presentation(_ message: GroupMessage) -> GroupPollPresentation? {
        let now = Date()
        let placeIds = message.poll?.options.compactMap(\.place?.placeId) ?? []
        if let poll = message.poll, GroupPollPresentation.fetchesPlaces(poll, now: now) { GroupPlaceDetails.shared.load(placeIds) }
        return GroupPollPresentation(message: message, people: people, now: now, places: GroupPlaceDetails.shared.states(for: placeIds),
                                     here: Self.locator.location, isPro: BillingModel.shared.hasCloudPro)
    }

    private func livePoll(_ id: EntityID) -> GroupPollPresentation? {
        timeline?.messages.last { $0.id == id }.flatMap(presentation)
    }

    private func pollEvents(_ id: EntityID) -> GroupPollEvents {
        GroupPollEvents(
            toggle: { [weak self] option in self?.toggleVote(option, in: id) },
            addOption: { [weak self] in self?.askForOption(in: id) },
            addPlaces: { [weak self] in self?.enrichPoll(id) },
            pick: { [weak self] option in self?.pollRequest(id) { group, ledgerId, me in try await group.pickPollWinner(ledgerId: ledgerId, id: id, participantId: me, optionId: option) } },
            pickRandom: { [weak self] in self?.pollRequest(id) { group, ledgerId, me in try await group.pickPollWinner(ledgerId: ledgerId, id: id, participantId: me, optionId: "random") } },
            openMap: { [weak self] option in self?.openPollPlace(option, in: id) },
            directions: { [weak self] option in self?.pollDirections(option, in: id) },
            route: { [weak self] option in self?.pollRoute(option, in: id) },
            retryPlace: { GroupPlaceDetails.shared.retry($0) },
            menu: { [weak self] option in self?.optionMenu(option, in: id) })
    }

    // Finding places for the poll runs on this phone like a mention; its typing and failures show the same way.
    private func enrichPoll(_ id: EntityID) {
        guard let me = people.me else { return }
        GroupAgentRunner.shared.enrich(ledgerId: ledger.id, title: ledger.name, pollId: id, participantId: me)
    }

    private func toggleVote(_ option: String, in id: EntityID) {
        guard let poll = livePoll(id) else { return }
        let next: Set<String> = poll.multi ? poll.myChoice.symmetricDifference([option]) : poll.myChoice == [option] ? [] : [option]
        pollRequest(id) { group, ledgerId, me in try await group.vote(ledgerId: ledgerId, id: id, participantId: me, optionIds: next.sorted()) }
    }

    private func vote(for proxy: GroupPollPresentation.Proxy, toggling option: String, in id: EntityID, multi: Bool) {
        let next: Set<String> = multi ? proxy.choice.symmetricDifference([option]) : proxy.choice == [option] ? [] : [option]
        pollRequest(id) { group, ledgerId, me in try await group.vote(ledgerId: ledgerId, id: id, participantId: me, optionIds: next.sorted(), onBehalfOf: proxy.id) }
    }

    private func optionMenu(_ option: String, in id: EntityID) -> UIMenu? {
        guard let poll = livePoll(id), poll.isOwner, poll.phase == .open else { return nil }
        let proxies = poll.proxyTargets.map { proxy in
            let title = proxy.choice.contains(option) ? String(localized: "Remove \(proxy.name)’s Vote") : String(localized: "Vote for \(proxy.name)")
            return UIAction(title: title, musubi: "person.2.fill") { [weak self] _ in self?.vote(for: proxy, toggling: option, in: id, multi: poll.multi) }
        }
        let remove = UIAction(title: String(localized: "Remove Option"), musubi: "trash", attributes: .destructive) { [weak self] _ in
            self?.pollRequest(id) { group, ledgerId, me in try await group.removePollOption(ledgerId: ledgerId, id: id, participantId: me, optionId: option) }
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: proxies), remove])
    }

    private func askForOption(in id: EntityID) {
        let alert = UIAlertController(title: String(localized: "Add Option"), message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = String(localized: "Option") }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Add"), style: .default) { [weak self, weak alert] _ in
            let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            self?.pollRequest(id) { group, ledgerId, me in try await group.addPollOption(ledgerId: ledgerId, id: id, participantId: me, text: String(text.prefix(100))) }
        })
        present(alert, animated: true)
    }

    private func openPollPlace(_ option: String, in id: EntityID) {
        guard let shown = livePoll(id)?.options.first(where: { $0.id == option }) else { return }
        if let point = shown.point {
            navigationController?.pushViewController(GroupPlaceMapViewController(point: point, ledgerId: ledger.id), animated: true)
        } else if let url = shown.mapsURL {
            UIApplication.shared.open(url)
        }
    }

    private func pollRoute(_ option: String, in id: EntityID) -> MapsDirections? {
        guard let shown = livePoll(id)?.options.first(where: { $0.id == option }), let point = shown.point else { return nil }
        let now = Date()
        return MapsDirections(destination: Place(id: EntityID(), ledgerId: ledger.id, name: point.name ?? shown.title, address: point.address,
                                                 latitude: point.lat, longitude: point.lng, provider: point.provider ?? "group", providerId: point.providerId,
                                                 createdAt: now, updatedAt: now))
    }

    private func pollDirections(_ option: String, in id: EntityID) {
        guard let url = livePoll(id)?.options.first(where: { $0.id == option })?.directionsURL else { return }
        UIApplication.shared.open(url)
    }

    private func pollRequest(_ id: EntityID, _ run: @escaping (GroupSync, EntityID, String) async throws -> Void) {
        guard let me = people.me, !pollBusy.contains(id) else { return }
        let ledgerId = ledger.id
        pollBusy.insert(id)
        render(reconfiguring: [.message(id)])
        Task { [weak self] in
            do {
                try await run(AppServices.group, ledgerId, me)
            } catch {
                Toast.show(GroupPollError.message(error), detail: (error as? ServerCodedError)?.serverCode.map(ServerErrorCode.codeLine), style: .failure)
            }
            self?.pollBusy.remove(id)
            self?.render(reconfiguring: [.message(id)])
        }
    }
}

enum GroupPollError {
    // A refusal reads from the server-code catalog (POLL_CLOSED, POLL_LIMIT, …) with its code; anything else is a plain failure.
    static func message(_ error: Error) -> String {
        if let code = (error as? ServerCodedError)?.serverCode { return ServerErrorCode.message(for: code) }
        return String(localized: "Couldn’t update the poll")
    }
}

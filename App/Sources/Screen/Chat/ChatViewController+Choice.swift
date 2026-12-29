import GRDB
import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

extension ChatViewController {
    func choiceConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            guard var phase = ChoiceCard.phase(message) else {
                cell.contentConfiguration = nil
                return
            }
            // An answer still waiting on the consent check folds the card on the tap, as the stored answer will.
            if case .pending(let card) = phase, let answer = pendingTaps.choices[message.id] {
                phase = .answered(card, ChoiceCard.Chosen(values: answer.values, label: answer.label, place: answer.place))
            }
            let scene: ChoiceAnswer.Scene = switch phase {
            case .pending(let card), .answered(let card, _): card.scene
            case .dismissed: ChoiceCard.decode(message.payload)?.scene ?? .place
            }
            switch scene {
            case .place: cell.contentConfiguration = placeChoice(message, phase)
            case .date: cell.contentConfiguration = dateChoice(message, phase)
            case .people: cell.contentConfiguration = peopleChoice(message, phase)
            // A pick card never carries the card scene: that answer belongs to a show_card card.
            case .card: cell.contentConfiguration = nil
            }
        }
    }

    private func placeChoice(_ message: Message, _ phase: ChoiceCard.Phase) -> ChoicePlaceCardConfiguration {
        let nearest: Int? = if case .pending(let card) = phase { card.nearestRef } else { nil }
        return ChoicePlaceCardConfiguration(
            phase: phase, selected: choiceSelections[message.id] ?? nearest,
            onSelect: { [weak self] ref in self?.selectChoicePlace(ref, in: message.id) },
            onAnswer: { [weak self] place in
                guard let card = ChoiceCard.decode(message.payload), let answer = try? card.answer(messageId: message.id, place: place) else { return }
                self?.sendChoice(answer)
            },
            onPickOnMap: { [weak self] in self?.pickChoicePlaceOnMap(message) })
    }

    private func dateChoice(_ message: Message, _ phase: ChoiceCard.Phase) -> ChoiceDateCardConfiguration {
        let ledger = session.scope.ledger
        let card = ChoiceCard.decode(message.payload)
        let dates = card.map { card in card.dates + (card.answer?.values ?? []).filter { !card.dates.contains($0) } } ?? []
        let zone = ledger?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        let today = Date().formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day().dateSeparator(.dash))
        let range = ledger.flatMap { DayFormat.range($0.startsOn, $0.endsOn) }
        return ChoiceDateCardConfiguration(
            phase: phase, context: [ledger?.name, range].compactMap { $0 }.joined(separator: " · "),
            days: ChoiceCard.days(dates, startsOn: ledger?.startsOn, endsOn: ledger?.endsOn, today: today),
            onPick: { [weak self] date in
                guard let answer = try? card?.answer(messageId: message.id, date: date) else { return }
                self?.sendChoice(answer)
            },
            onOther: { [weak self] in self?.pickChoiceDate(message) })
    }

    private func peopleChoice(_ message: Message, _ phase: ChoiceCard.Phase) -> ChoicePeopleCardConfiguration {
        let card = ChoiceCard.decode(message.payload)
        let ids = card?.people.compactMap { EntityID($0.id) } ?? []
        let avatars = (try? session.store.writer.read { db in
            try Participant.filter(ids.map(\.description).contains(Column("id"))).fetchAll(db)
        }).map { Dictionary($0.map { ($0.id.description, $0.avatar) }, uniquingKeysWith: { first, _ in first }) } ?? [:]
        let me = session.scope.ledger.flatMap { try? session.store.myParticipantId(ledgerId: $0.id) }?.description
        let selected = choicePeople[message.id] ?? Set(card?.preselected ?? [])
        return ChoicePeopleCardConfiguration(
            phase: phase, people: (card?.people ?? []).map { .init(id: $0.id, name: $0.name, avatar: avatars[$0.id] ?? nil) },
            selected: selected, me: me,
            onToggle: { [weak self] id in
                guard let self else { return }
                var next = choicePeople[message.id] ?? selected
                if next.contains(id) { next.remove(id) } else { next.insert(id) }
                choicePeople[message.id] = next
                reconfigureChoice(message.id)
            },
            onJustMe: { [weak self] in
                guard let me, let answer = try? card?.answer(messageId: message.id, people: [me]) else { return }
                self?.sendChoice(answer, text: String(localized: "Just me"))
            },
            onDone: { [weak self] in
                guard let self, let answer = try? card?.answer(messageId: message.id, people: choicePeople[message.id] ?? selected) else { return }
                sendChoice(answer)
            })
    }

    private func pickChoiceDate(_ message: Message) {
        guard let card = ChoiceCard.decode(message.payload) else { return }
        let picker = ChoiceDatePickerController(initial: card.dates.first) { [weak self] date in
            self?.dismiss(animated: true) {
                guard let answer = try? card.answer(messageId: message.id, date: date) else { return }
                self?.sendChoice(answer)
            }
        } onCancel: { [weak self] in self?.dismiss(animated: true) }
        let navigation = NavigationController(rootViewController: picker)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        present(navigation, animated: true)
    }

    private func reconfigureChoice(_ messageId: EntityID) {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(Item(id: messageId)) != nil else { return }
        snapshot.reconfigureItems([Item(id: messageId)])
        dataSource.apply(snapshot, animatingDifferences: true)
    }

    private func selectChoicePlace(_ ref: Int, in messageId: EntityID) {
        guard choiceSelections[messageId] != ref else { return }
        choiceSelections[messageId] = ref
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(Item(id: messageId)) != nil else { return }
        snapshot.reconfigureItems([Item(id: messageId)])
        dataSource.apply(snapshot, animatingDifferences: true)
    }

    func sendChoice(_ answer: ChoiceAnswer, text custom: String? = nil) {
        let fallback = switch answer.scene {
        case .place: String(localized: "I'm here")
        case .date: answer.label
        case .people: String(localized: "Split with \(answer.label)")
        case .card: answer.label
        }
        let text = custom ?? fallback
        // A second tap can land before the card folds; the first one already answered it.
        guard answeringChoice != answer.messageId else { return }
        answeringChoice = answer.messageId
        pendingTaps.choices[answer.messageId] = answer
        refreshPlaceRow(for: answer.messageId)
        withAIConsent { [weak self] in
            guard let self else { return }
            let sent = send(text, answer: answer)
            pendingTaps.choices[answer.messageId] = nil
            if !sent { endChoice(answer.messageId) }
        } declined: { [weak self] in
            self?.pendingTaps.choices[answer.messageId] = nil
            self?.endChoice(answer.messageId)
        }
    }

    private func endChoice(_ messageId: EntityID) {
        answeringChoice = nil
        refreshPlaceRow(for: messageId)
    }

    private func pickChoicePlaceOnMap(_ message: Message) {
        guard let card = ChoiceCard.decode(message.payload) else { return }
        let center = card.center.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        weak var chooser: PlaceChooserViewController?
        let controller = PlaceChooserViewController(query: "", coordinate: center, region: nil, ledgerId: session.scope.ledger?.id, startRegion: nil, search: { hint in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = hint.name
            request.resultTypes = [.pointOfInterest, .address]
            if let region = chooser?.visibleRegion { request.region = region }
            let items = try? await MKLocalSearch(request: request).start().mapItems
            return (items ?? []).compactMap(PlaceSearch.makeCandidate)
        }, onSelect: { [weak self] picked in
            self?.dismiss(animated: true) {
                guard let answer = try? card.answer(messageId: message.id, picked: picked) else { return }
                self?.sendChoice(answer)
            }
        }, onCancel: { [weak self] in self?.dismiss(animated: true) }, requiresConfirmation: true)
        chooser = controller
        let navigation = NavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.large()]
        present(navigation, animated: true)
    }
}

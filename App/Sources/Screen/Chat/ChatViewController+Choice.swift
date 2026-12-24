import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

extension ChatViewController {
    func choiceConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            guard let phase = ChoiceCard.phase(message) else {
                cell.contentConfiguration = nil
                return
            }
            let scene: ChoiceAnswer.Scene = switch phase {
            case .pending(let card), .answered(let card, _): card.scene
            case .dismissed: ChoiceCard.decode(message.payload)?.scene ?? .place
            }
            switch scene {
            case .place: cell.contentConfiguration = placeChoice(message, phase)
            case .date, .people: cell.contentConfiguration = nil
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

    private func selectChoicePlace(_ ref: Int, in messageId: EntityID) {
        guard choiceSelections[messageId] != ref else { return }
        choiceSelections[messageId] = ref
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(Item(id: messageId)) != nil else { return }
        snapshot.reconfigureItems([Item(id: messageId)])
        dataSource.apply(snapshot, animatingDifferences: true)
    }

    func sendChoice(_ answer: ChoiceAnswer) {
        let text = switch answer.scene {
        case .place: String(localized: "I'm here")
        case .date, .people: answer.label
        }
        withAIConsent { [weak self] in _ = self?.send(text, answer: answer) }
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

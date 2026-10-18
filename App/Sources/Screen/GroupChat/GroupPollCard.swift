import LedgerDomain
import LedgerPersistence
import UIKit

struct GroupPollEvents {
    var toggle: (String) -> Void = { _ in }
    var addOption: () -> Void = {}
    var addPlaces: () -> Void = {}
    var pick: (String) -> Void = { _ in }
    var pickRandom: () -> Void = {}
    var openMap: (String) -> Void = { _ in }
    var directions: (String) -> Void = { _ in }
    var route: (String) -> MapsDirections? = { _ in nil }
    var retryPlace: (String) -> Void = { _ in }
    var menu: (String) -> UIMenu? = { _ in nil }
}

struct GroupPollCardConfiguration: UIContentConfiguration {
    var poll: GroupPollPresentation
    var author: String?
    var busy = false
    var events = GroupPollEvents()

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { GroupPollCardView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> GroupPollCardConfiguration { self }
}

extension GroupPollCardConfiguration: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.poll == rhs.poll && lhs.author == rhs.author && lhs.busy == rhs.busy }
}

final class GroupPollCardView: ChatCardContentView<GroupPollCardConfiguration>, UIContextMenuInteractionDelegate {
    private let header = CardHeaderView()
    private let question = UILabel()
    private let rule = UILabel()
    private let options = UIStackView()
    private let attribution = UILabel()
    private let footer = UIStackView()
    private var shown: GroupPollCardConfiguration?

    override init(configuration: GroupPollCardConfiguration) {
        super.init(configuration: configuration)
        question.font = .preferredFont(.headline, weight: .semibold)
        question.numberOfLines = 0
        question.adjustsFontForContentSizeCategory = true
        rule.font = .preferredFont(forTextStyle: .footnote)
        rule.textColor = .secondaryLabel
        rule.adjustsFontForContentSizeCategory = true
        rule.numberOfLines = 0
        options.axis = .vertical
        options.spacing = Spacing.s
        attribution.text = "Google Maps"
        attribution.font = .preferredFont(forTextStyle: .caption2)
        attribution.textColor = .secondaryLabel
        footer.alignment = .center
        footer.spacing = Spacing.s
        for view in [header, question, rule, options, footer, attribution] { card.stack.addArrangedSubview(view) }
        card.stack.setCustomSpacing(Spacing.s, after: header)
        card.stack.setCustomSpacing(Spacing.xs, after: question)
        card.stack.setCustomSpacing(Spacing.m, after: rule)
        card.stack.setCustomSpacing(Spacing.m, after: options)
        accessibilityIdentifier = "group-poll-card"
        apply()
    }

    override func apply() {
        guard shown != current else { return }
        shown = current
        let poll = current.poll
        let deadline = poll.phase == .open ? String(localized: "Closes \(poll.closesAt.formatted(date: .omitted, time: .shortened))") : nil
        header.show([current.author.map { String(localized: "Poll by \($0)") } ?? String(localized: "Poll"), deadline].compactMap { $0 }.joined(separator: " · "),
                    symbol: "chart.bar.xaxis")
        question.text = poll.question
        rule.text = [poll.multi ? String(localized: "Multiple choice") : String(localized: "Single choice"), poll.progress].joined(separator: " · ")
        options.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for option in poll.options { options.addArrangedSubview(row(option, poll: poll)) }
        attribution.isHidden = !poll.showsGoogleAttribution
        footer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let buttons = buttons(poll)
        footer.isHidden = buttons.isEmpty
        footer.addArrangedSubview(UIView())
        for button in buttons { footer.addArrangedSubview(button) }
        resizeCell()
    }

    private func row(_ option: GroupPollPresentation.Option, poll: GroupPollPresentation) -> UIView {
        let row = GroupPollOptionRow()
        let events = current.events
        let busy = current.busy
        let tap: (() -> Void)? = switch poll.phase {
        case .open where poll.canVote && !busy: { events.toggle(option.id) }
        case .tied where option.pickable && !busy: { events.pick(option.id) }
        case .closed where option.winner && option.hasMap: { events.openMap(option.id) }
        default: option.unavailable ? { option.placeId.map(events.retryPlace) } : nil
        }
        row.show(option, checkable: poll.phase == .open, onTap: tap)
        row.accessibilityIdentifier = "group-poll-option-\(option.id)"
        if poll.isOwner, poll.phase == .open { row.addInteraction(UIContextMenuInteraction(delegate: self)) }
        return row
    }

    private func buttons(_ poll: GroupPollPresentation) -> [UIView] {
        let events = current.events
        switch poll.phase {
        case .open:
            var buttons: [UIView] = []
            if poll.canAddPlaces { buttons.append(capsule(String(localized: "Add Places"), kind: .tint, id: "group-poll-add-places", action: events.addPlaces)) }
            if poll.canAddOption { buttons.append(capsule(String(localized: "Add Option"), kind: .neutral, id: "group-poll-add-option", action: events.addOption)) }
            return buttons
        case .tied:
            guard poll.isOwner else { return [] }
            let random = ChatCardParts.button(String(localized: "Pick at Random"), identifier: "group-poll-random") { events.pickRandom() }
            Self.keepWhole(random)
            return [random]
        case .closed:
            guard let winner = poll.winner, winner.hasMap else { return [] }
            let map = ChatCardParts.button(String(localized: "Open in Maps"), identifier: "group-poll-map") { events.openMap(winner.id) }
            Self.keepWhole(map)
            let route = UIButton(configuration: .prominentGlass())
            route.configuration?.title = String(localized: "Directions")
            route.accessibilityIdentifier = "group-poll-directions"
            if winner.point != nil {
                route.showDirections { events.route(winner.id) }
            } else {
                route.addAction(UIAction { _ in events.directions(winner.id) }, for: .primaryActionTriggered)
            }
            Self.keepWhole(route)
            return [map, route]
        case .noVotes:
            return []
        }
    }

    private func capsule(_ title: String, kind: CapsuleKind, id: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton.capsule(kind)
        button.configuration?.title = title
        button.accessibilityIdentifier = id
        button.isEnabled = !current.busy
        Self.keepWhole(button)
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        return button
    }

    private static func keepWhole(_ button: UIButton) {
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let row = interaction.view, let index = options.arrangedSubviews.firstIndex(of: row), current.poll.options.indices.contains(index) else { return nil }
        let id = current.poll.options[index].id
        guard let menu = current.events.menu(id) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in menu })
    }
}

import LedgerDomain
import LedgerPersistence
import UIKit

struct PlanProposalCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var readOnly = false
    var footnote: String?
    var accepting = false
    var state: ProposalState
    var proposal: Result<PlanProposal, Error>
    var addedTitles: Set<String>
    var route: PlanRouteModel?
    var onAccept: @MainActor ([Int]) -> Void
    var onDismiss: @MainActor () -> Void
    var onOpen: @MainActor () -> Void
    var onExpandMap: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { PlanProposalCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> PlanProposalCardConfiguration { self }

    static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

final class PlanProposalCardContentView: ChatCardContentView<PlanProposalCardConfiguration> {
    private let mapSlot = UIView()
    private let body = UIStackView()
    private let rowsStack = UIStackView()
    private let footerSlot = UIStackView()
    private var header = UIView()
    private var rows: [PlanProposalRowView] = []
    private var mappedRoute: ObjectIdentifier?
    private var unselected: Set<Int> = []
    private var shownId: EntityID?
    private var footerKey: String?

    var mapView: UIView? { mapSlot.isHidden ? nil : mapSlot }

    override init(configuration: PlanProposalCardConfiguration) {
        super.init(configuration: configuration)
        card.inset = 0
        card.stack.spacing = 0
        body.axis = .vertical
        body.spacing = Spacing.m
        body.isLayoutMarginsRelativeArrangement = true
        body.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.l, leading: Spacing.l, bottom: Spacing.l, trailing: Spacing.l)
        rowsStack.axis = .vertical
        footerSlot.axis = .vertical
        mapSlot.clipsToBounds = true
        card.stack.addArrangedSubview(mapSlot)
        card.stack.addArrangedSubview(body)
        body.addArrangedSubview(header)
        body.addArrangedSubview(rowsStack)
        body.addArrangedSubview(footerSlot)
        apply()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { current.route?.start() }
    }

    override func apply() {
        if shownId != current.id {
            shownId = current.id
            unselected = []
        }
        setDrafting(current.state == .drafting)
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    override func updateProperties() {
        super.updateProperties()
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.accepting
        let hadMap = !mapSlot.isHidden
        updateMap()
        switch current.proposal {
        case .success(let proposal):
            render(proposal)
        case .failure(let error):
            replace(&header, with: ChatCardParts.warning(NetworkFailure.message(error)))
            rowsStack.isHidden = true
            footerSlot.isHidden = true
        }
        if hadMap != !mapSlot.isHidden { hadMap ? resizeCell() : revealMap() }
    }

    // Places resolve after the card is on screen; open the map like a curtain instead of pushing the rows down in one frame.
    private func revealMap() {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return resizeCell() }
        mapSlot.isHidden = true
        mapSlot.alpha = 0
        layoutIfNeeded()
        UIView.animate(springDuration: 0.45, bounce: 0, options: [.allowUserInteraction]) {
            self.mapSlot.isHidden = false
            self.mapSlot.alpha = 1
            self.resizeCell()
            self.layoutIfNeeded()
        }
    }

    private func render(_ proposal: PlanProposal) {
        let visible = current.state == .accepted
            ? proposal.plans.indices.filter { current.addedTitles.contains(PlanProposalCardConfiguration.key(proposal.plans[$0].title)) }
            : Array(proposal.plans.indices)
        let dated = proposal.plans.contains { $0.startDate != nil }
        // Models write a plan's date after its title, so a lone drafting row can't tell an idea from a dated plan yet.
        let known = dated || current.state != .drafting || proposal.plans.count > 1
        let title = !known ? nil : dated ? String(localized: "Plans · \(proposal.plans.count)") : String(localized: "Want to go · \(proposal.plans.count)")
        if let existing = header as? CardHeaderView { existing.show(title, symbol: "star") } else { replace(&header, with: ChatCardParts.header(title, symbol: "star")) }
        rowsStack.isHidden = false
        footerSlot.isHidden = false
        while rows.count < visible.count {
            let row = PlanProposalRowView()
            row.onToggle = { [weak self] index in self?.toggle(index) }
            rows.append(row)
        }
        let shown = rowsStack.arrangedSubviews.filter { $0 is PlanProposalRowView }.count
        if visible.count < shown {
            rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
        let kept = rowsStack.arrangedSubviews.filter { $0 is PlanProposalRowView }.count
        for position in kept..<max(kept, visible.count) {
            if position > 0 { rowsStack.addArrangedSubview(ChatCardParts.divider(inset: 44)) }
            rowsStack.addArrangedSubview(rows[position])
            if current.state == .drafting, position >= shown, window != nil { fadeIn(rows[position]) } else { rows[position].alpha = 1 }
        }
        let numbered = current.route?.numbered ?? []
        for (position, index) in visible.enumerated() {
            rows[position].streams = current.state == .drafting
            rows[position].show(proposal.plans[index], index: index, number: numbered.firstIndex(of: index).map { $0 + 1 },
                                selectable: !current.readOnly && (current.state == .pending || current.state == .drafting), selected: !unselected.contains(index))
        }
        renderFooter(count: proposal.plans.count - unselected.count, added: visible.count)
    }

    private func renderFooter(count: Int, added: Int) {
        let key = "\(current.readOnly)-\(current.state)-\(count)-\(added)-\(current.footnote ?? "")-\(current.accepting)"
        guard key != footerKey else { return }
        footerKey = key
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            ChatCardParts.note(current.footnote ?? String(localized: "Read-only"))
        case .pending, .drafting:
            ChatCardParts.trailing([
                ChatCardParts.button(String(localized: "Not Now")) { [weak self] in self?.current.onDismiss() },
                {
                    let add = ChatCardParts.button(String(localized: "Add \(count)"), prominent: true) { [weak self] in
                        guard let self, case .success(let proposal) = current.proposal else { return }
                        current.onAccept(proposal.plans.indices.filter { !self.unselected.contains($0) })
                    }
                    add.isEnabled = count > 0
                    return add
                }(),
            ])
        case .accepted:
            ChatCardParts.noted(ChatCardParts.done(String(localized: "Added \(added)"), trailing: ChatCardParts.button(String(localized: "Open Plans")) { [weak self] in self?.current.onOpen() }),
                                current.footnote)
        case .dismissed:
            ChatCardParts.note(current.footnote ?? String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.accepting { ChatCardParts.disableButtons(in: footer) }
        footerSlot.addArrangedSubview(footer)
    }

    private func toggle(_ index: Int) {
        if unselected.contains(index) { unselected.remove(index) } else { unselected.insert(index) }
        setNeedsUpdateProperties()
    }

    private func updateMap() {
        guard let route = current.route, route.showsMap else {
            mapSlot.isHidden = true
            return
        }
        mapSlot.isHidden = false
        if mappedRoute != ObjectIdentifier(route) {
            mappedRoute = ObjectIdentifier(route)
            mapSlot.subviews.forEach { $0.removeFromSuperview() }
            let map = PlanRouteMapUIView(model: route, interactive: false)
            map.fitInsets = UIEdgeInsets(top: 52, left: 28, bottom: 28, right: 28)
            pin(map, in: mapSlot)
            var glass = UIButton.Configuration.glass()
            glass.image = UIImage(resource: .expand)
            glass.baseForegroundColor = .label
            glass.contentInsets = NSDirectionalEdgeInsets(top: Spacing.s, leading: Spacing.s, bottom: Spacing.s, trailing: Spacing.s)
            let expand = UIButton(configuration: glass, primaryAction: UIAction { [weak self] _ in self?.current.onExpandMap() })
            expand.accessibilityLabel = String(localized: "Expand Map")
            expand.translatesAutoresizingMaskIntoConstraints = false
            mapSlot.addSubview(expand)
            let summary = SummaryLabel()
            summary.tag = 1
            summary.translatesAutoresizingMaskIntoConstraints = false
            mapSlot.addSubview(summary)
            NSLayoutConstraint.activate([
                mapSlot.heightAnchor.constraint(equalToConstant: 196),
                expand.topAnchor.constraint(equalTo: mapSlot.topAnchor, constant: Spacing.s),
                expand.trailingAnchor.constraint(equalTo: mapSlot.trailingAnchor, constant: -Spacing.s),
                summary.topAnchor.constraint(equalTo: mapSlot.topAnchor, constant: 10),
                summary.leadingAnchor.constraint(equalTo: mapSlot.leadingAnchor, constant: 10),
            ])
        }
        (mapSlot.viewWithTag(1) as? SummaryLabel)?.text = Self.summary(route)
    }

    private func pin(_ view: UIView, in container: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    private func replace(_ view: inout UIView, with next: UIView) {
        guard let index = body.arrangedSubviews.firstIndex(of: view) else { return }
        view.removeFromSuperview()
        body.insertArrangedSubview(next, at: index)
        view = next
    }

    static func summary(_ route: PlanRouteModel) -> String {
        let order = route.order
        var parts: [String] = []
        let days = Set(order.map { route.items[$0].startDate })
        if days.count == 1, let day = days.first ?? nil, let date = LocalClock.instant(day, "12:00", "UTC") {
            parts.append(date.formatted(Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day()))
        }
        parts.append(String(localized: "\(order.count) stops"))
        let legs = route.route.legs
        let times = legs.compactMap { leg in leg.mode.flatMap { leg.times[$0] } }
        if !legs.isEmpty, times.count == legs.count {
            parts.append(String(localized: "\(TravelModeStyle.duration(times.reduce(0, +))) on the road"))
        }
        return parts.joined(separator: " · ")
    }
}

private final class SummaryLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .preferredFont(.caption1, weight: .semibold)
        backgroundColor = UIColor.cardBackground.withAlphaComponent(0.92)
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 20, height: size.height + 10)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: 10, dy: 5))
    }
}

final class PlanProposalRowView: UIView {
    var onToggle: ((Int) -> Void)?
    var streams = false {
        didSet { title.streams = streams; detail.streams = streams }
    }
    private let tile = IconTileView()
    private let title = StreamingLabel(.body, weight: .semibold)
    private let detail = StreamingLabel(.footnote, color: .secondaryLabel)
    private let check: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .title3, scale: .medium)
        configuration.contentInsets = .zero
        return UIButton(configuration: configuration)
    }()
    private var index = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 2
        check.addAction(UIAction { [weak self] _ in self.map { $0.onToggle?($0.index) } }, for: .primaryActionTriggered)
        check.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([check.widthAnchor.constraint(equalToConstant: 44), check.heightAnchor.constraint(equalToConstant: 44)])
        let row = UIStackView(arrangedSubviews: [tile, text, check])
        row.alignment = .top
        row.spacing = Spacing.m
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ item: PlanProposal.Item, index: Int, number: Int?, selectable: Bool, selected: Bool) {
        self.index = index
        if let number { tile.show(number: number) } else { tile.show(plan: item.kind) }
        title.setText(item.title)
        detail.setText(Self.detail(item))
        check.isHidden = !selectable
        check.alpha = streams ? 0 : 1
        check.isUserInteractionEnabled = !streams
        check.configuration?.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        check.configuration?.baseForegroundColor = selected ? .tintColor : .secondaryLabel
        check.accessibilityLabel = selected ? String(localized: "Don't add “\(item.title)”") : String(localized: "Select “\(item.title)”")
    }

    private static func detail(_ item: PlanProposal.Item) -> String {
        var parts: [String] = []
        if let date = item.startDate { parts.append([monthDay(date), item.startTime].compactMap { $0 }.joined(separator: " ")) }
        parts.append(PlanStyle.label(for: item.kind))
        if let area = item.place?.area, !area.isEmpty { parts.append(area) }
        if let note = item.note, !note.isEmpty { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    private static func monthDay(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
    }
}

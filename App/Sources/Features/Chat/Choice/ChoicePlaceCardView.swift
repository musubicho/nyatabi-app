import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

struct ChoicePlaceCardConfiguration: UIContentConfiguration {
    var phase: ChoiceCard.Phase
    var selected: Int?
    var enabled = true
    var onSelect: @MainActor (Int) -> Void
    var onAnswer: @MainActor (ChoiceCard.Place) -> Void
    var onPickOnMap: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ChoicePlaceCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ChoicePlaceCardConfiguration { self }
}

enum ChoiceText {
    static func distance(_ meters: Double?) -> String? {
        meters.map { Measurement(value: $0, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)) }
    }

    static func placeDetail(distance: Double?, address: String?) -> String {
        [ChoiceText.distance(distance), address].compactMap { $0 }.joined(separator: " · ")
    }

    // "12:10 – 13:05 · Stayed 55 min · Dotonbori"; days other than today carry their date.
    static func stay(_ stay: ChoiceCard.Stay, now: Date = .now) -> String {
        let interval = stay.interval
        let style: Date.IntervalFormatStyle = Calendar.current.isDate(interval.start, inSameDayAs: now)
            ? .interval.hour().minute() : .interval.month(.abbreviated).day().hour().minute()
        let minutes = Duration.seconds(max(60, (interval.duration / 60).rounded() * 60))
        let stayed = String(localized: "Stayed \(minutes.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))")
        return [(interval.start..<interval.end).formatted(style), stayed, stay.area].compactMap { $0 }.joined(separator: " · ")
    }
}

private final class ChoiceStayHeader: UILabel {
    init(_ text: String) {
        super.init(frame: .zero)
        self.text = text
        font = .preferredFont(.footnote, weight: .semibold)
        textColor = .secondaryLabel
        numberOfLines = 0
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width, height: size.height + Spacing.m)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: UIEdgeInsets(top: Spacing.m, left: 0, bottom: 0, right: 0)))
    }
}

final class ChoicePlaceCardContentView: ChatCardContentView<ChoicePlaceCardConfiguration> {
    private let tile = IconTileView(side: 32)
    private let title = UILabel()
    private let subtitle = UILabel()
    private let map = ChoiceMapView()
    private lazy var mapHeight = map.heightAnchor.constraint(equalToConstant: 150)
    private let rows = UIStackView()
    private let footnote = ChatCardParts.note("")
    private weak var header: UIView?

    override init(configuration: ChoicePlaceCardConfiguration) {
        super.init(configuration: configuration)
        title.font = .appPreferredFont(forTextStyle: .headline)
        title.numberOfLines = 0
        subtitle.font = .appPreferredFont(forTextStyle: .footnote)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let texts = UIStackView(arrangedSubviews: [title, subtitle])
        texts.axis = .vertical
        texts.spacing = 2
        let header = UIStackView(arrangedSubviews: [tile, texts])
        header.spacing = Spacing.m
        header.alignment = .center
        header.isAccessibilityElement = true
        header.accessibilityTraits = .header
        self.header = header
        mapHeight.isActive = true
        rows.axis = .vertical
        footnote.font = .appPreferredFont(forTextStyle: .footnote)
        for view in [header, map, rows, footnote] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        defer { header?.accessibilityLabel = [title.text, subtitle.isHidden ? nil : subtitle.text].compactMap { $0 }.joined(separator: ", ") }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch current.phase {
        case .pending(let choice): showPending(choice)
        case .answered(let choice, let chosen): showAnswered(choice, chosen)
        case .dismissed(let question): showDismissed(question)
        }
        resizeCell()
    }

    private func showPending(_ choice: ChoiceCard) {
        tile.show(symbol: "mappin.and.ellipse")
        tile.isHidden = false
        title.text = choice.question
        title.font = .appPreferredFont(forTextStyle: .headline)
        title.textColor = .label
        subtitle.text = choice.stays.isEmpty ? String(localized: "Apple Maps · Tap a pin or a row") : String(localized: "Your footprint · Apple Maps · Tap a pin or a row")
        subtitle.isHidden = false
        map.isHidden = false
        mapHeight.constant = 150
        map.onTap = current.enabled ? { [weak self] ref in self?.current.onSelect(ref) } : nil
        map.show(pins: choice.places.map { .init(ref: $0.ref, latitude: $0.latitude, longitude: $0.longitude) },
                 user: choice.center.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }, selected: current.selected, sealed: false)
        if choice.stays.isEmpty {
            for place in choice.places {
                if rows.arrangedSubviews.isEmpty == false { rows.addArrangedSubview(ChatCardParts.divider(inset: 38)) }
                rows.addArrangedSubview(row(place, expanded: place.ref == current.selected))
            }
        } else {
            for stay in choice.stays {
                rows.addArrangedSubview(ChoiceStayHeader(ChoiceText.stay(stay)))
                for (index, place) in stay.refs.compactMap({ ref in choice.places.first { $0.ref == ref } }).enumerated() {
                    if index > 0 { rows.addArrangedSubview(ChatCardParts.divider(inset: 38)) }
                    rows.addArrangedSubview(row(place, expanded: place.ref == current.selected))
                }
            }
        }
        rows.addArrangedSubview(ChatCardParts.divider(inset: 38))
        rows.addArrangedSubview(otherRow())
        rows.isHidden = false
        footnote.isHidden = true
    }

    private func showAnswered(_ choice: ChoiceCard, _ chosen: ChoiceCard.Chosen) {
        tile.showDone()
        tile.isHidden = false
        title.text = chosen.label
        title.font = .appPreferredFont(forTextStyle: .headline)
        title.textColor = .label
        let picked = choice.places.first { chosen.values.contains($0.placeId) }
        subtitle.text = ChoiceText.placeDetail(distance: picked?.distanceM, address: picked?.address ?? chosen.place?.address)
        subtitle.isHidden = subtitle.text?.isEmpty != false
        map.onTap = nil
        if let place = chosen.place {
            map.isHidden = false
            mapHeight.constant = 96
            let ref = picked?.ref ?? 0
            map.show(pins: [.init(ref: ref, latitude: place.latitude, longitude: place.longitude)], user: nil, selected: ref, sealed: true)
        } else {
            map.isHidden = true
        }
        rows.isHidden = true
        let hidden = choice.hiddenCount(answered: chosen)
        footnote.text = String(localized: "\(hidden) other places hidden")
        footnote.isHidden = hidden == 0
    }

    private func showDismissed(_ question: String) {
        tile.isHidden = true
        title.text = String(localized: "\(question) · Not answered")
        title.font = .appPreferredFont(forTextStyle: .subheadline)
        title.textColor = .secondaryLabel
        subtitle.isHidden = true
        map.isHidden = true
        rows.isHidden = true
        footnote.isHidden = true
    }

    private var isFootprint: Bool {
        if case .pending(let choice) = current.phase { return !choice.stays.isEmpty }
        return false
    }

    private func row(_ place: ChoiceCard.Place, expanded: Bool) -> UIView {
        let number = ChoiceNumberView(ref: place.ref, on: expanded)
        let name = UILabel()
        name.text = place.name
        name.font = .preferredFont(.body, weight: .medium)
        name.numberOfLines = expanded ? 0 : 1
        let detail = UILabel()
        detail.text = ChoiceText.distance(place.distanceM)
        detail.font = .appPreferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.isHidden = detail.text == nil
        let texts = UIStackView(arrangedSubviews: [name, detail])
        texts.axis = .vertical
        texts.spacing = 2
        if expanded {
            let address = UILabel()
            address.text = place.address
            address.font = .appPreferredFont(forTextStyle: .footnote)
            address.textColor = .secondaryLabel
            address.numberOfLines = 0
            address.isHidden = place.address == nil
            let here = UIButton.capsule(.primary)
            here.configuration?.title = isFootprint ? String(localized: "I Was Here") : String(localized: "I'm Here")
            here.configuration?.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small))
            here.configuration?.imagePadding = Spacing.xs
            here.accessibilityIdentifier = "choice-place-here"
            here.isEnabled = current.enabled
            here.addAction(UIAction { [weak self] _ in self?.current.onAnswer(place) }, for: .primaryActionTriggered)
            texts.addArrangedSubview(address)
            texts.setCustomSpacing(Spacing.s, after: detail)
            texts.addArrangedSubview(ChatCardParts.trailing([here]))
        }
        let chevron = UIImageView(image: UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)))
        chevron.tintColor = .tertiaryLabel
        chevron.isHidden = expanded
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [number, texts, chevron])
        line.spacing = Spacing.m
        line.alignment = expanded ? .top : .center
        let control = ChoiceRowControl(content: line) { [weak self] in self?.current.onSelect(place.ref) }
        control.isEnabled = current.enabled
        // The expanded row reads its texts and its button one by one; a folded row is a single button.
        control.isAccessibilityElement = !expanded
        control.accessibilityLabel = [place.name, detail.text].compactMap { $0 }.joined(separator: ", ")
        control.accessibilityTraits = .button
        return control
    }

    private func otherRow() -> UIView {
        let tile = IconTileView(side: 26)
        tile.show(symbol: "map")
        let label = UILabel()
        label.text = String(localized: "None of These — Pick on the Map")
        label.font = .preferredFont(.subheadline, weight: .semibold)
        label.textColor = .tintColor
        label.numberOfLines = 0
        let line = UIStackView(arrangedSubviews: [tile, label])
        line.spacing = Spacing.m
        line.alignment = .center
        let control = ChoiceRowControl(content: line) { [weak self] in self?.current.onPickOnMap() }
        control.isEnabled = current.enabled
        control.accessibilityLabel = label.text
        control.accessibilityTraits = .button
        control.accessibilityIdentifier = "choice-place-map"
        return control
    }
}

// A tappable row that dims while pressed, like a list cell.
final class ChoiceRowControl: UIControl {
    private let action: @MainActor () -> Void

    init(content: UIView, vertical: CGFloat = Spacing.s + 2, horizontal: CGFloat = 0, action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontal),
        ])
        isAccessibilityElement = true
        // A plain UIControl never sends primaryActionTriggered; only UIButton does.
        addAction(UIAction { [weak self] _ in self?.action() }, for: .touchUpInside)
    }

    override func accessibilityActivate() -> Bool {
        guard isEnabled else { return false }
        action()
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.5 : 1 }
    }

    // Labels and stacks inside the row must not swallow the tap; a button inside it (the expanded row's) keeps its own.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if hit !== self, hit is UIControl { return hit }
        return isEnabled ? self : nil
    }
}

final class ChoiceNumberView: UILabel {
    init(ref: Int, on: Bool) {
        super.init(frame: .zero)
        text = "\(ref)"
        font = .monospacedDigitSystemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .footnote).pointSize, weight: .bold)
        textAlignment = .center
        textColor = on ? .onAccent : .label
        backgroundColor = on ? .tintColor : UIColor.label.withAlphaComponent(0.07)
        layer.cornerRadius = 13
        layer.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 26), heightAnchor.constraint(equalToConstant: 26)])
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension IconTileView {
    func showDone() {
        show(symbol: "checkmark", color: .matcha)
        backgroundColor = UIColor.matcha.withAlphaComponent(0.16)
    }
}

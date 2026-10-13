import LedgerDomain
import UIKit

struct NearbyCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var payload: String?
    var drafting: Bool
    var isPro: Bool
    var onOpen: @MainActor (URL) -> Void
    var onSend: @MainActor (String) -> Void
    var onUpgrade: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { NearbyCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> NearbyCardConfiguration { self }
}

final class NearbyCardContentView: ChatCardContentView<NearbyCardConfiguration> {
    private var shownKey: String?

    override func apply() {
        setDrafting(current.drafting)
        let key = "\(current.drafting)-\(current.isPro)-\(current.payload ?? "")"
        guard key != shownKey else { return }
        shownKey = key
        card.stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let views = current.drafting ? draft() : NearbyCard.decode(current.payload).map(result) ?? [ChatCardParts.note(String(localized: "Couldn't show these places"))]
        views.forEach(card.stack.addArrangedSubview)
        resizeCell()
    }

    private func draft() -> [UIView] {
        let query = (current.payload?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["query"] as? String
        let cost = NearbyCard.draftCost(current.payload)
        let note = switch cost {
        case 0: String(localized: "Apple Maps")
        case let points?: String(localized: "Uses \(points) AI points")
        case nil: ""
        }
        return [header(query), skeleton(), ChatCardParts.note(note)]
    }

    private func result(_ card: NearbyCard) -> [UIView] {
        switch card.status {
        case .ok where card.isEmpty: return empty(card)
        case .ok where card.backend == "lite":
            return (card.summary.map { [text($0)] } ?? []) + [attribution()] + rows(card, detailed: false) + footer(card)
        case .ok: return [header(card.query), chips(card)].compactMap { $0 } + rows(card, detailed: true) + [attribution()] + footer(card)
        case .proRequired:
            return [header(card.query), text(String(localized: "Filtering by rating, reviews or opening hours needs Nyatabi Pro.")),
                    actions(String(localized: "Skip filters · 7 points"), message: String(localized: "Just recommend some nearby without the filters."))]
        case .quotaExceeded:
            let notice = card.resetsAt.map { String(localized: "Not enough AI points for this search. They refill on \(Date(timeIntervalSince1970: $0 / 1000).formatted(.dateTime.month().day())).") }
                ?? String(localized: "Not enough AI points for this search.")
            return [header(card.query), text(notice),
                    actions(String(localized: "Names and distance only"), message: String(localized: "Just look up names and distances nearby."))]
        case .unavailable: return [ChatCardParts.note(String(localized: "Place search is unavailable right now"))]
        case .failed: return [ChatCardParts.note(String(localized: "The place search didn't go through"))]
        case .expired: return expired(card)
        }
    }

    private func empty(_ card: NearbyCard) -> [UIView] {
        var views: [UIView] = [header(card.query), text(String(localized: "This search returned no places that match."))]
        if card.backend == "places" {
            let counts = card.conditionCounts.map { "\($0.label): \($0.count)" }.joined(separator: "\n")
            let label = ChatCardParts.note(counts)
            label.numberOfLines = 0
            views.append(label)
            if current.isPro {
                let loosen = button(String(localized: "Loosen and search again · 35"), kind: .tint) { [weak self] in
                    self?.current.onSend(String(localized: "Loosen the filters a little and search again."))
                }
                views.append(ChatCardParts.trailing([loosen]))
            }
        }
        if card.isGoogle { views.append(attribution()) }
        return views
    }

    private func expired(_ card: NearbyCard) -> [UIView] {
        let note = ChatCardParts.note(String(localized: "The Google Maps results this reply used have expired."))
        note.numberOfLines = 0
        let links = card.shown.compactMap { place -> UIView? in
            guard let url = Self.placeURL(place.placeId) else { return nil }
            let row = NearbyPlaceRow(number: place.ref, title: String(localized: "Open in Google Maps"), detail: nil)
            row.addAction(UIAction { [weak self] _ in self?.current.onOpen(url) }, for: .touchUpInside)
            return row
        }
        return [note] + links + [attribution()]
    }

    static func placeURL(_ placeId: String) -> URL? {
        var components = URLComponents(string: "https://www.google.com/maps/search/")
        components?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: "place"), URLQueryItem(name: "query_place_id", value: placeId)]
        return components?.url
    }

    private func header(_ query: String?) -> UIView {
        ChatCardParts.header(query.map { String(localized: "Nearby \($0)") } ?? String(localized: "Nearby places"), symbol: "mappin")
    }

    private func text(_ value: String) -> UILabel {
        let label = UILabel()
        label.text = value
        label.font = .preferredFont(forTextStyle: .body)
        label.numberOfLines = 0
        return label
    }

    private func chips(_ card: NearbyCard) -> UIView? {
        let labels = card.conditionLabels
        guard !labels.isEmpty else { return nil }
        let check = NSTextAttachment(image: (UIImage(systemName: "checkmark") ?? UIImage()).withTintColor(.matcha))
        let text = NSMutableAttributedString()
        for (index, label) in labels.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: "   ")) }
            text.append(NSAttributedString(attachment: check))
            text.append(NSAttributedString(string: "\u{00A0}" + label.replacingOccurrences(of: " ", with: "\u{00A0}")))
        }
        let view = UILabel()
        view.attributedText = text
        view.font = .preferredFont(forTextStyle: .footnote)
        view.textColor = .secondaryLabel
        view.numberOfLines = 0
        return view
    }

    private func rows(_ card: NearbyCard, detailed: Bool) -> [UIView] {
        card.shown.map { place in
            let row = NearbyPlaceRow(number: place.ref, title: place.name ?? "", detail: detailed ? NearbyCard.detail(place) : nil)
            if let url = place.url.flatMap(URL.init(string:)) ?? Self.placeURL(place.placeId) {
                row.addAction(UIAction { [weak self] _ in self?.current.onOpen(url) }, for: .touchUpInside)
            }
            return row
        }
    }

    private func footer(_ card: NearbyCard) -> [UIView] {
        guard let points = card.points else { return [] }
        return [ChatCardParts.note(String(localized: "Used \(points.charged) AI points, \(points.remaining) left"))]
    }

    private func actions(_ fallback: String, message: String) -> UIView {
        let alternative = button(fallback, kind: .neutral) { [weak self] in self?.current.onSend(message) }
        guard !current.isPro else { return ChatCardParts.trailing([alternative]) }
        let upgrade = button(String(localized: "Upgrade to Pro"), kind: .primary) { [weak self] in self?.current.onUpgrade() }
        return ChatCardParts.trailing([alternative, upgrade])
    }

    private func button(_ title: String, kind: CapsuleKind, action: @escaping @MainActor () -> Void) -> UIButton {
        let button = UIButton.capsule(kind)
        button.configuration?.title = title
        button.configuration?.titleLineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(kind == .primary ? .required : .defaultHigh + 1, for: .horizontal)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func skeleton() -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = Spacing.s
        for fraction in [0.7, 0.5, 0.6] {
            let bar = UIView()
            bar.backgroundColor = UIColor.label.withAlphaComponent(0.07)
            bar.layer.cornerRadius = 6
            bar.translatesAutoresizingMaskIntoConstraints = false
            let holder = UIView()
            holder.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.heightAnchor.constraint(equalToConstant: 12),
                bar.topAnchor.constraint(equalTo: holder.topAnchor),
                bar.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
                bar.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                bar.widthAnchor.constraint(equalTo: holder.widthAnchor, multiplier: fraction),
            ])
            stack.addArrangedSubview(holder)
        }
        return stack
    }

    // Google's attribution rules: the words "Google Maps" untranslated, 12–16 pt, regular weight, #5E5E5E on light and white on dark.
    private func attribution() -> UILabel {
        let label = UILabel()
        label.text = "Google Maps"
        label.font = .systemFont(ofSize: 12, weight: .regular)
        label.textColor = UIColor { $0.userInterfaceStyle == .dark ? .white : UIColor(red: 0x5E / 255, green: 0x5E / 255, blue: 0x5E / 255, alpha: 1) }
        label.accessibilityLanguage = "en"
        return label
    }
}

final class NearbyPlaceRow: UIControl {
    init(number: Int, title: String, detail: String?) {
        super.init(frame: .zero)
        let tile = IconTileView(side: 24)
        tile.show(number: number)
        let name = UILabel()
        name.text = title
        name.font = .preferredFont(.subheadline, weight: .medium)
        name.numberOfLines = 2
        let texts = UIStackView(arrangedSubviews: [name])
        texts.axis = .vertical
        texts.spacing = 2
        if let detail, !detail.isEmpty {
            let label = UILabel()
            label.text = detail
            label.font = .preferredFont(forTextStyle: .caption1)
            label.textColor = .secondaryLabel
            label.numberOfLines = 0
            texts.addArrangedSubview(label)
        }
        let chevron = UIImageView(image: MusubiIcon.uiImage(for: "chevron.right"))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [tile, texts, chevron])
        row.spacing = Spacing.m
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        accessibilityLabel = [title, detail].compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = .link
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.5 : 1 }
    }
}

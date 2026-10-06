import LedgerDomain
import MapKit
import UIKit

final class JourneyMarkerAnnotation: NSObject, MKAnnotation {
    let marker: JourneyMapMarker
    let key: String
    var coordinate: CLLocationCoordinate2D { marker.place.mapCoordinate }
    var title: String? { marker.place.name }

    init(marker: JourneyMapMarker, overview: Bool) {
        self.marker = marker
        key = "\(marker.id)|\(overview)|\(marker.selections.map { "\($0)" }.joined(separator: ","))|\(marker.numbers)"
    }
}

final class JourneyLegAnnotation: NSObject, MKAnnotation {
    let leg: JourneyMapDay.Leg
    let key: String
    let coordinate: CLLocationCoordinate2D
    let text: String
    let symbol: String

    init(leg: JourneyMapDay.Leg, coordinate: CLLocationCoordinate2D, text: String, symbol: String) {
        self.leg = leg
        self.coordinate = coordinate
        self.text = text
        self.symbol = symbol
        key = "\(leg.cacheKey)|\(text)|\(symbol)"
    }
}

final class JourneyLegLine: MKPolyline {
    var isTransport = false
    var key = ""
}

enum JourneyPinContent: Equatable {
    case number(Int)
    case text(String)
    case symbol(String, UIColor, count: Int)
}

final class JourneyPinBubble: UIView {
    private let label = UILabel()
    private let icon = UIImageView()
    private let badge = UILabel()
    private var last: (content: JourneyPinContent, selected: Bool)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (bubble: JourneyPinBubble, _: UITraitCollection) in
            if let last = bubble.last { bubble.apply(last.content, selected: last.selected) }
        }
        layer.borderWidth = 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 1.5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        label.textAlignment = .center
        label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .bold), maximumPointSize: 17)
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.layer.masksToBounds = true
        [label, icon, badge].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @discardableResult
    func apply(_ content: JourneyPinContent, selected: Bool) -> CGSize {
        last = (content, selected)
        let accent = UIColor.accent
        var size = CGSize(width: 26, height: 26)
        label.isHidden = true; icon.isHidden = true; badge.isHidden = true
        switch content {
        case .number(let number):
            label.text = "\(number)"
            if selected { size = CGSize(width: 32, height: 32) }
            paint(fill: selected ? .white : accent, foreground: selected ? accent : .white, border: selected ? accent : .white)
            label.isHidden = false
        case .text(let text):
            label.text = text
            size.width = max(26, ceil(label.intrinsicContentSize.width) + Spacing.l)
            paint(fill: selected ? .white : accent, foreground: selected ? accent : .white, border: selected ? accent : .white)
            label.isHidden = false
        case .symbol(let symbol, let tint, let count):
            size = CGSize(width: 28, height: 28)
            icon.image = MusubiIcon.uiImage(for: symbol)?.withRenderingMode(.alwaysTemplate)
            paint(fill: selected ? tint : .cardBackground, foreground: selected ? .white : tint, border: tint)
            icon.isHidden = false
            if count > 1 {
                badge.text = "\(count)"
                badge.backgroundColor = tint
                badge.isHidden = false
            }
        }
        bounds = CGRect(origin: .zero, size: size)
        layer.cornerRadius = size.height / 2
        label.frame = bounds
        icon.frame = bounds.insetBy(dx: 7, dy: 7)
        let badgeWidth = max(16, ceil(badge.intrinsicContentSize.width) + Spacing.s)
        badge.frame = CGRect(x: size.width - badgeWidth + 6, y: -6, width: badgeWidth, height: 16)
        badge.layer.cornerRadius = 8
        return size
    }

    private func paint(fill: UIColor, foreground: UIColor, border: UIColor) {
        backgroundColor = fill
        label.textColor = foreground
        icon.tintColor = foreground
        layer.borderColor = border.resolvedColor(with: traitCollection).cgColor
    }
}

final class JourneyPinView: MKAnnotationView {
    static let reuseIdentifier = "journey-pin"
    private let bubble = JourneyPinBubble()
    private let titleLabel = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        collisionMode = .circle
        titleLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .semibold), maximumPointSize: 15)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.layer.shadowColor = UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor
        titleLabel.layer.shadowOpacity = 1
        titleLabel.layer.shadowRadius = 1.5
        titleLabel.layer.shadowOffset = .zero
        addSubview(bubble)
        addSubview(titleLabel)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: JourneyPinView, _: UITraitCollection) in
            view.titleLabel.layer.shadowColor = UIColor.systemBackground.resolvedColor(with: view.traitCollection).cgColor
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var exposesAccessibility = true

    // MapKit keeps clustered member views around but hides them.
    override var isAccessibilityElement: Bool {
        get { exposesAccessibility && !isHidden && alpha > 0.01 && window != nil }
        set { exposesAccessibility = newValue }
    }

    func configure(_ content: JourneyPinContent, selected: Bool, title: String?) {
        let size = bubble.apply(content, selected: selected)
        titleLabel.text = title
        titleLabel.isHidden = title == nil
        let titleSize = title == nil ? .zero : titleLabel.sizeThatFits(CGSize(width: 140, height: 40))
        let width = max(size.width, min(140, ceil(titleSize.width)))
        let height = size.height + (title == nil ? 0 : 2 + ceil(titleSize.height))
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        bubble.center = CGPoint(x: width / 2, y: size.height / 2)
        titleLabel.frame = CGRect(x: 0, y: size.height + 2, width: width, height: ceil(titleSize.height))
        centerOffset = CGPoint(x: 0, y: (height - size.height) / 2)
        zPriority = selected ? .max : .defaultUnselected
    }
}

final class JourneyLegChipView: MKAnnotationView {
    static let reuseIdentifier = "journey-leg"
    private let button = UIButton(configuration: .plain())

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        collisionMode = .rectangle
        displayPriority = .defaultHigh
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.12
        button.layer.shadowRadius = 2
        button.layer.shadowOffset = .zero
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(text: String, symbol: String, menu: UIMenu?) {
        var configuration = UIButton.Configuration.plain()
        configuration.title = text
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        configuration.imagePadding = 3
        configuration.baseForegroundColor = .label
        configuration.background.backgroundColor = .cardBackground
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: Spacing.s, bottom: 5, trailing: Spacing.s)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .semibold), maximumPointSize: 15)
            return attributes
        }
        button.configuration = configuration
        button.menu = menu
        button.showsMenuAsPrimaryAction = menu != nil
        button.isUserInteractionEnabled = menu != nil
        // sizeToFit measures against the reused view's old width and wraps a longer chip onto two lines.
        bounds = CGRect(origin: .zero, size: button.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)))
        button.frame = bounds
    }
}

extension JourneyLegMenu {
    static func uiMenu(model: JourneyMapModel, leg: JourneyMapDay.Leg) -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { completion in
            let estimate = model.estimate(leg)
            let mode = model.mode(leg)
            var modes: [UIMenuElement] = []
            for option in [TravelMode.walk, .transit, .car] {
                if let seconds = estimate?.times[option] {
                    modes.append(UIAction(title: TravelModeStyle.name(option), subtitle: TravelModeStyle.duration(seconds),
                                          image: MusubiIcon.uiImage(for: TravelModeStyle.symbol(option)), state: option == mode ? .on : .off) { _ in
                        model.choose(option, for: leg)
                    })
                } else if estimate?.noRoute.contains(option) == true {
                    modes.append(UIAction(title: TravelModeStyle.name(option), subtitle: String(localized: "No route"),
                                          image: MusubiIcon.uiImage(for: TravelModeStyle.symbol(option)), attributes: .disabled) { _ in })
                }
            }
            var notes: [String] = []
            if let estimate {
                notes.append(String(localized: "Updated \(estimate.updatedAt.formatted(date: .abbreviated, time: .shortened))"))
                if !estimate.isFresh() { notes.append(String(localized: "Previous estimate — refresh when online")) }
            }
            if let instant = leg.to.instant, instant <= .now { notes.append(String(localized: "General estimate, not historical travel time")) }
            let info = notes.map { UIAction(title: $0, attributes: .disabled) { _ in } }
            let refresh = UIAction(title: String(localized: "Refresh Estimates"), image: MusubiIcon.uiImage(for: "arrow.clockwise")) { _ in
                model.refresh(leg.from.date)
            }
            let navigate = leg.directions(mode).map { [UIMenu(title: String(localized: "Navigate This Leg"), options: .displayInline, children: MapsApp.actions($0))] } ?? []
            completion([UIMenu(options: .displayInline, children: modes)] + navigate + [UIMenu(options: .displayInline, children: info), refresh])
        }])
    }
}

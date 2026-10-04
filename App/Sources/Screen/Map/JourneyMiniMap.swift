import LedgerDomain
import UIKit

struct JourneyMiniMapConfiguration: UIContentConfiguration {
    var model: JourneyMapModel
    var date: String
    var onOpen: () -> Void

    func makeContentView() -> UIView & UIContentView { JourneyMiniMapContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> JourneyMiniMapConfiguration { self }
}

final class JourneyMiniMapContentView: UIView, UIContentView {
    private let map: JourneyMapView
    private var leased: String?
    private var current: JourneyMiniMapConfiguration

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let next = newValue as? JourneyMiniMapConfiguration else { return }
            current = next
            apply()
        }
    }

    init(configuration: JourneyMiniMapConfiguration) {
        current = configuration
        map = JourneyMapView(model: configuration.model, interactive: false)
        super.init(frame: .zero)
        map.translatesAutoresizingMaskIntoConstraints = false
        map.layer.cornerRadius = Spacing.radius
        map.layer.cornerCurve = .continuous
        map.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        map.clipsToBounds = true
        addSubview(map)
        NSLayoutConstraint.activate([
            map.topAnchor.constraint(equalTo: topAnchor),
            map.leadingAnchor.constraint(equalTo: leadingAnchor),
            map.trailingAnchor.constraint(equalTo: trailingAnchor),
            map.bottomAnchor.constraint(equalTo: bottomAnchor),
            map.heightAnchor.constraint(equalToConstant: 176),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(open)))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Open day map")
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        lease()
    }

    override func accessibilityActivate() -> Bool {
        open()
        return true
    }

    private func apply() {
        map.date = current.date
        accessibilityIdentifier = "journey-mini-open-\(current.date)"
        lease()
    }

    private func lease() {
        let wanted = window == nil ? nil : current.date
        guard wanted != leased else { return }
        release()
        if let wanted { map.model.acquire(wanted); leased = wanted }
    }

    private func release() {
        if let leased { map.model.release(leased) }
        leased = nil
    }

    @objc private func open() { current.onOpen() }
}

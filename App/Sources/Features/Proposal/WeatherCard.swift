import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

struct WeatherCardConfiguration: UIContentConfiguration {
    var notice: WeatherNotice?
    var state: ProposalState
    var readOnly = false
    var busy = false
    var settledBy: String?
    var timeZone: TimeZone
    var planKind: PlanKind?
    var backupKind: PlanKind?
    var onSwitch: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { WeatherCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> WeatherCardConfiguration { self }
}

enum WeatherCardText {
    static func sentence(_ notice: WeatherNotice, timeZone: TimeZone) -> String {
        let time = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone).format(notice.windowStart)
        if let backup = notice.alternativeTitle {
            return String(format: String(localized: "Rain likely at %1$@ around %2$@. Switch to your backup %3$@?"), notice.planTitle, time, backup)
        }
        return String(format: String(localized: "Rain likely at %1$@ around %2$@. Want an indoor backup?"), notice.planTitle, time)
    }

    static func day(_ notice: WeatherNotice) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: notice.localDate) else { return notice.localDate }
        return date.formatted(Date.FormatStyle(timeZone: TimeZone(identifier: "UTC") ?? .current).month(.abbreviated).day())
    }

    static func title(_ notice: WeatherNotice) -> String {
        notice.severity >= 2 ? String(localized: "Heavy rain likely at \(notice.planTitle)") : String(localized: "Rain likely at \(notice.planTitle)")
    }

    static func when(_ notice: WeatherNotice, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = Date()
        let iso = { (date: Date) in
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let day = switch notice.localDate {
        case iso(today): String(localized: "Today")
        case iso(calendar.date(byAdding: .day, value: 1, to: today) ?? today): String(localized: "Tomorrow")
        default: Self.day(notice)
        }
        let time = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        return "\(day) · \(time.format(notice.planStart ?? notice.windowStart)) – \(time.format(notice.windowEnd))"
    }

    static func kinds(_ notice: WeatherNotice?, store: LedgerStore) -> (plan: PlanKind?, backup: PlanKind?) {
        guard let notice else { return (nil, nil) }
        return (try? store.writer.read { db in
            let plan = try Plan.fetchOne(db, key: notice.planId.description)?.kind
            let backup = try notice.alternativeId.flatMap { try PlanAlternative.fetchOne(db, key: $0.description) }?.kind
            return (plan, backup)
        }) ?? (nil, nil)
    }

    static func findPrompt(_ notice: WeatherNotice) -> String {
        String(localized: "It may rain at \(notice.planTitle) on \(day(notice)). Find me an indoor backup nearby.")
    }

    static func preview(_ notice: WeatherNotice?) -> String {
        guard let notice else { return String(localized: "[Weather]") }
        return String(localized: "[Weather] Rain likely at \(notice.planTitle)")
    }
}


final class WeatherCardContentView: ChatCardContentView<WeatherCardConfiguration> {
    private let tile = IconTileView(side: 36)
    private let title = UILabel()
    private let subtitle = UILabel()
    private let headerRow = UIStackView()
    private let strip = WeatherRainStrip()
    private let divider = ChatCardParts.divider(inset: 0)
    private let original = WeatherPlanRow(label: String(localized: "Original"), emphasized: false)
    private let replacement = WeatherPlanRow(label: String(localized: "Switch to"), emphasized: true)
    private let rows = UIStackView()
    private let footerSlot = UIStackView()
    private let attribution = UILabel()
    private var footerKey: String?

    override init(configuration: WeatherCardConfiguration) {
        super.init(configuration: configuration)
        tile.show(symbol: "cloud.rain")
        title.font = .appPreferredFont(forTextStyle: .headline)
        title.numberOfLines = 0
        subtitle.font = .appPreferredFont(forTextStyle: .subheadline)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let texts = UIStackView(arrangedSubviews: [title, subtitle])
        texts.axis = .vertical
        texts.spacing = 2
        headerRow.addArrangedSubview(tile)
        headerRow.addArrangedSubview(texts)
        headerRow.spacing = Spacing.m
        headerRow.alignment = .center
        headerRow.isAccessibilityElement = true
        headerRow.accessibilityTraits = .header
        rows.axis = .vertical
        rows.spacing = Spacing.s
        rows.addArrangedSubview(original)
        rows.addArrangedSubview(replacement)
        footerSlot.axis = .vertical
        attribution.font = .appPreferredFont(forTextStyle: .caption2)
        attribution.textColor = .secondaryLabel
        attribution.isUserInteractionEnabled = true
        attribution.accessibilityTraits = .link
        attribution.setContentHuggingPriority(.required, for: .horizontal)
        attribution.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openAttribution)))
        for view in [headerRow, strip, divider, rows, footerSlot] { card.stack.addArrangedSubview(view) }
        card.stack.setCustomSpacing(Spacing.l, after: headerRow)
        apply()
    }

    override func apply() {
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    override func updateProperties() {
        super.updateProperties()
        card.alpha = current.state == .dismissed ? 0.55 : 1
        guard let notice = current.notice else {
            title.text = String(localized: "Weather")
            subtitle.text = String(localized: "This reminder can't be shown.")
            headerRow.accessibilityLabel = subtitle.text
            for view in [strip, divider, rows, footerSlot] { view.isHidden = true }
            return
        }
        title.text = WeatherCardText.title(notice)
        subtitle.text = WeatherCardText.when(notice, timeZone: current.timeZone)
        headerRow.accessibilityLabel = WeatherCardText.sentence(notice, timeZone: current.timeZone)
        let pending = current.state == .pending
        strip.isHidden = notice.hours.isEmpty || !pending
        strip.show(notice.hours, planStart: notice.planStart ?? notice.windowStart, planEnd: notice.windowEnd, timeZone: current.timeZone)
        rows.isHidden = !pending
        divider.isHidden = !pending || strip.isHidden
        if let backup = notice.alternativeTitle {
            original.show(notice.planTitle, kind: current.planKind, labelled: true)
            replacement.show(backup, kind: current.backupKind ?? current.planKind, labelled: true)
            replacement.isHidden = false
        } else {
            original.show(notice.planTitle, kind: current.planKind, labelled: false)
            replacement.isHidden = true
        }
        attribution.text = notice.source == .qweather ? String(localized: "QWeather") : String(localized: "Apple Weather")
        footerSlot.isHidden = false
        renderFooter(notice)
    }

    private func renderFooter(_ notice: WeatherNotice) {
        let backup = notice.alternativeTitle
        let key = "\(current.readOnly)-\(current.state)-\(current.busy)-\(current.settledBy ?? "")-\(backup ?? "")"
        guard key != footerKey else { return }
        footerKey = key
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        attribution.removeFromSuperview()
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting:
            ChatCardParts.note(String(localized: "Read-only"))
        case .pending:
            ChatCardParts.trailing([
                attribution,
                ChatCardParts.button(backup == nil ? String(localized: "No Thanks") : String(localized: "Not Now")) { [weak self] in self?.current.onDismiss() },
                ChatCardParts.button(backup == nil ? String(localized: "Find One") : String(localized: "Switch"), prominent: true,
                                     identifier: "weather-card-primary") { [weak self] in self?.current.onSwitch() },
            ])
        case .accepted:
            ChatCardParts.noted(ChatCardParts.done(backup.map { String(localized: "Switched to \($0)") } ?? String(localized: "Asked \(GroupPeople.agentName) for a backup")),
                                current.settledBy.map { String(localized: "By \($0)") })
        case .dismissed:
            ChatCardParts.note(current.settledBy.map { String(localized: "Kept the plan · \($0)") } ?? String(localized: "Kept the plan"))
        }
        if let row = footer as? UIStackView, row.arrangedSubviews.contains(attribution), let spacer = row.arrangedSubviews.first {
            row.removeArrangedSubview(attribution)
            row.insertArrangedSubview(attribution, at: 0)
            row.setCustomSpacing(Spacing.s, after: attribution)
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        if current.busy { ChatCardParts.disableButtons(in: footer) }
        footerSlot.addArrangedSubview(footer)
    }

    @objc private func openAttribution() {
        let link = current.notice?.source == .qweather ? "https://www.qweather.com" : "https://weatherkit.apple.com/legal-attribution.html"
        if let url = URL(string: link) { UIApplication.shared.open(url) }
    }
}

final class WeatherPlanRow: UIStackView {
    private let label = UILabel()
    private let tile = IconTileView(side: 28)
    private let name = UILabel()
    private let emphasized: Bool

    init(label text: String, emphasized: Bool) {
        self.emphasized = emphasized
        super.init(frame: .zero)
        label.text = text
        label.font = .preferredFont(.footnote, weight: .semibold)
        label.textColor = emphasized ? .accent : .secondaryLabel
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.font = .preferredFont(.body, weight: emphasized ? .semibold : .regular)
        name.numberOfLines = 2
        for view in [label, tile, name] { addArrangedSubview(view) }
        spacing = Spacing.s + 2
        alignment = .center
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ title: String, kind: PlanKind?, labelled: Bool) {
        name.text = title
        label.isHidden = !labelled
        alpha = labelled && !emphasized ? 0.55 : 1
        tile.show(symbol: kind.map(PlanStyle.symbol(for:)) ?? "calendar")
        accessibilityLabel = labelled ? "\(label.text ?? ""): \(title)" : title
    }
}

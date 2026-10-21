import LedgerDomain
import UIKit

final class WeatherRainStrip: UIView {
    static let rain = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.50, green: 0.64, blue: 0.78, alpha: 1) : UIColor(red: 0.31, green: 0.44, blue: 0.59, alpha: 1) }
    private static let barHeight: CGFloat = 38
    private static let likely = 0.5

    private let columns = UIStackView()
    private let caption = UILabel()

    init() {
        super.init(frame: .zero)
        columns.distribution = .fillEqually
        columns.alignment = .bottom
        columns.spacing = Spacing.xs + 2
        caption.font = .appPreferredFont(forTextStyle: .caption2)
        caption.textColor = .secondaryLabel
        caption.numberOfLines = 0
        caption.text = String(localized: "Chance of rain. The red line marks your plan.")
        let stack = UIStackView(arrangedSubviews: [columns, caption])
        stack.axis = .vertical
        stack.spacing = Spacing.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ hours: [WeatherHour], planStart: Date, planEnd: Date, timeZone: TimeZone) {
        columns.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let hourStyle = Date.FormatStyle(timeZone: timeZone).hour(.defaultDigits(amPM: .narrow))
        let firstPlanHour = planStart.addingTimeInterval(-planStart.timeIntervalSince1970.truncatingRemainder(dividingBy: 3600))
        var spoken: [String] = []
        for hour in hours {
            let inPlan = hour.start >= firstPlanHour && hour.start < planEnd
            let percent = Int((min(max(hour.chance, 0), 1) * 100).rounded())
            columns.addArrangedSubview(column(hour: hourStyle.format(hour.start), percent: percent, chance: hour.chance, inPlan: inPlan))
            spoken.append(String(localized: "\(hourStyle.format(hour.start)) \(percent)%"))
        }
        accessibilityLabel = String(localized: "Chance of rain: \(spoken.joined(separator: ", "))")
    }

    private func column(hour: String, percent: Int, chance: Double, inPlan: Bool) -> UIView {
        let value = UILabel()
        value.text = "\(percent)%"
        value.font = .monospacedDigitSystemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .caption2).pointSize, weight: chance >= Self.likely ? .semibold : .regular)
        value.textColor = chance >= Self.likely ? .label : .secondaryLabel
        value.textAlignment = .center
        value.adjustsFontSizeToFitWidth = true
        value.minimumScaleFactor = 0.7
        let bar = UIView()
        bar.backgroundColor = chance >= Self.likely ? Self.rain : UIColor.iconInk.withAlphaComponent(0.14)
        bar.layer.cornerRadius = 3
        bar.layer.cornerCurve = .continuous
        bar.heightAnchor.constraint(equalToConstant: max(4, Self.barHeight * min(max(chance, 0), 1))).isActive = true
        let label = UILabel()
        label.text = hour
        label.font = .preferredFont(.caption2, weight: inPlan ? .semibold : .regular)
        label.textColor = inPlan ? .label : .secondaryLabel
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        let line = UIView()
        line.backgroundColor = inPlan ? .accent : .clear
        line.layer.cornerRadius = 1.5
        line.heightAnchor.constraint(equalToConstant: 3).isActive = true
        let column = UIStackView(arrangedSubviews: [value, bar, label, line])
        column.axis = .vertical
        column.spacing = 3
        column.setCustomSpacing(Spacing.xs, after: bar)
        return column
    }
}

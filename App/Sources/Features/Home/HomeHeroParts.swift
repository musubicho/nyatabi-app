import LedgerDomain
import UIKit

final class HeroShareBar: UIView {
    var parts: [(UIColor, CGFloat)] = [] { didSet { setNeedsLayout() } }
    private let row = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 8) }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let gaps = CGFloat(max(parts.count - 1, 0)) * 2
        for (color, fraction) in parts {
            let piece = UIView()
            piece.backgroundColor = color
            piece.widthAnchor.constraint(equalToConstant: max(0, (bounds.width - gaps) * fraction)).isActive = true
            row.addArrangedSubview(piece)
        }
    }
}

final class HeroProgressGrid: UIView {
    private var captions: [UILabel] = []
    private var values: [UILabel] = []
    private var boxes: [UIView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = Spacing.s
        for _ in 0..<2 {
            let row = UIStackView()
            row.spacing = Spacing.s
            row.distribution = .fillEqually
            for _ in 0..<2 { row.addArrangedSubview(cell()) }
            rows.addArrangedSubview(row)
        }
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: topAnchor),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ progress: TripProgress) {
        let entries: [(String, String, UIColor)] = [
            (String(localized: "Dates"), String(localized: "Confirmed"), .matcha),
            (String(localized: "Want to Go"), String(localized: "\(progress.ideas) places"), .label),
            (String(localized: "Flights · Hotels"), progress.unbooked == 0 ? String(localized: "Booked") : String(localized: "\(progress.unbooked) not booked"), progress.unbooked == 0 ? .matcha : .accent),
            (String(localized: "Daily Plans"), String(localized: "\(progress.scheduledDays) / \(progress.totalDays) days"), .label),
        ]
        for (index, entry) in entries.enumerated() {
            captions[index].font = .appPreferredFont(forTextStyle: .caption1)
            captions[index].text = entry.0
            values[index].font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
            values[index].text = entry.1
            values[index].textColor = entry.2
            boxes[index].accessibilityLabel = "\(entry.0), \(entry.1)"
        }
    }

    private func cell() -> UIView {
        let caption = UILabel()
        caption.textColor = .secondaryLabel
        let value = UILabel()
        value.numberOfLines = 1
        captions.append(caption)
        values.append(value)
        let box = UIStackView(arrangedSubviews: [caption, value])
        box.axis = .vertical
        box.alignment = .leading
        box.spacing = 2
        box.isLayoutMarginsRelativeArrangement = true
        box.layoutMargins = UIEdgeInsets(top: Spacing.s + 2, left: Spacing.m, bottom: Spacing.s + 2, right: Spacing.m)
        box.backgroundColor = .pageBackground
        box.layer.cornerRadius = 12
        box.layer.cornerCurve = .continuous
        box.clipsToBounds = true
        box.isAccessibilityElement = true
        boxes.append(box)
        return box
    }
}

final class HeroFitRow: UIStackView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let first = arrangedSubviews.first, let last = arrangedSubviews.last, first !== last else { return }
        // A long caption at large text sizes squeezes the trailing label to nothing; hide it instead of showing a truncated count.
        last.alpha = first.intrinsicContentSize.width + spacing + last.intrinsicContentSize.width <= bounds.width ? 1 : 0
    }
}

final class HeroDayLineView: UIView {
    var day = TripDay(index: 1, count: 1) { didSet { setNeedsLayout() } }
    let fill = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        fill.backgroundColor = .accent
        fill.layer.cornerRadius = 1
        let track = UIView(frame: CGRect(x: 0, y: 0.5, width: 0, height: 1))
        track.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        track.autoresizingMask = .flexibleWidth
        addSubview(track)
        addSubview(fill)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 2) }

    override func layoutSubviews() {
        super.layoutSubviews()
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * TripDayText.fraction(day), height: 2)
    }
}

final class HeroUpNextRow: UIView {
    var directions: () -> MapsDirections? = { nil } {
        didSet { directionsButton.showDirections(directions) }
    }
    private let tile = UIImageView()
    private let when = UILabel()
    let title = UILabel()
    private let directionsButton = UIButton.capsule(.kin, small: false)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .pageBackground
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        clipsToBounds = true
        let plate = UIView()
        plate.backgroundColor = UIColor.iconInk.withAlphaComponent(0.06)
        plate.layer.cornerRadius = Spacing.s
        plate.layer.cornerCurve = .continuous
        plate.translatesAutoresizingMaskIntoConstraints = false
        tile.contentMode = .scaleAspectFit
        tile.translatesAutoresizingMaskIntoConstraints = false
        plate.addSubview(tile)
        when.textColor = .secondaryLabel
        title.numberOfLines = 1
        let text = UIStackView(arrangedSubviews: [when, title])
        text.axis = .vertical
        text.spacing = 2
        directionsButton.configuration?.image = MusubiIcon.uiImage(for: "arrow.triangle.turn.up.right.diamond.fill")
        directionsButton.configuration?.contentInsets = .zero
        directionsButton.translatesAutoresizingMaskIntoConstraints = false
        let row = UIStackView(arrangedSubviews: [plate, text, directionsButton])
        row.alignment = .center
        row.spacing = Spacing.m
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: Spacing.m, left: Spacing.m, bottom: Spacing.m, right: Spacing.m)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            plate.widthAnchor.constraint(equalToConstant: 32),
            plate.heightAnchor.constraint(equalToConstant: 32),
            tile.centerXAnchor.constraint(equalTo: plate.centerXAnchor),
            tile.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            tile.widthAnchor.constraint(equalToConstant: 24),
            tile.heightAnchor.constraint(equalToConstant: 24),
            directionsButton.widthAnchor.constraint(equalToConstant: 44),
            directionsButton.heightAnchor.constraint(equalToConstant: 44),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ plan: Plan) {
        when.font = .appPreferredFont(forTextStyle: .caption1)
        title.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .body).pointSize, weight: .semibold)
        when.text = String(localized: "Up next · \(plan.startTime ?? "")")
        title.text = plan.title
        tile.image = MusubiIcon.uiImage(for: PlanStyle.symbol(for: plan.kind))
        directionsButton.isHidden = plan.placeId == nil
        directionsButton.accessibilityLabel = String(localized: "Directions to \(plan.title)")
    }
}

final class HeroStatsRow: UIView {
    let todayTitle = UILabel()
    private let todayValue = UILabel()
    private let todayDetail = UILabel()
    private let balanceTitle = UILabel()
    let balanceValue = UILabel()
    let todayColumn = UIStackView()
    private let balanceColumn = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let line = UIView()
        line.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        line.translatesAutoresizingMaskIntoConstraints = false
        let rule = UIView()
        rule.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        rule.translatesAutoresizingMaskIntoConstraints = false
        todayTitle.textColor = .secondaryLabel
        balanceTitle.textColor = .secondaryLabel
        todayDetail.textColor = .secondaryLabel
        fill(todayColumn, todayTitle, todayValue, todayDetail)
        fill(balanceColumn, balanceTitle, balanceValue, nil)
        let row = UIStackView(arrangedSubviews: [todayColumn, rule, balanceColumn])
        row.alignment = .center
        row.spacing = Spacing.l
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        addSubview(row)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
            todayColumn.widthAnchor.constraint(equalTo: balanceColumn.widthAnchor),
            rule.widthAnchor.constraint(equalToConstant: 1),
            rule.heightAnchor.constraint(equalToConstant: 36),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.m),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(today: String, count: Int, balance: String, amount: String, tint: UIColor) {
        todayTitle.font = .appPreferredFont(forTextStyle: .caption1)
        todayTitle.text = String(localized: "Today")
        todayValue.font = HomeHeroView.rounded(.title3, .semibold, digits: true)
        todayValue.text = today
        todayDetail.font = .appPreferredFont(forTextStyle: .caption1)
        todayDetail.text = count > 0 ? String(localized: "\(count) expenses") : nil
        todayDetail.isHidden = count == 0
        balanceTitle.font = .appPreferredFont(forTextStyle: .caption1)
        balanceTitle.text = balance
        balanceValue.font = HomeHeroView.rounded(.title3, .semibold, digits: true)
        balanceValue.text = amount
        balanceValue.textColor = tint
        todayColumn.accessibilityLabel = [String(localized: "Today"), today, todayDetail.text].compactMap { $0 }.joined(separator: ", ")
        balanceColumn.accessibilityLabel = "\(balance), \(amount)"
    }

    func fill(_ column: UIStackView, _ title: UILabel, _ value: UILabel, _ detail: UILabel?) {
        value.adjustsFontSizeToFitWidth = true
        value.minimumScaleFactor = 0.7
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let numbers = UIStackView(arrangedSubviews: detail.map { [value, $0] } ?? [value])
        numbers.alignment = .firstBaseline
        numbers.spacing = Spacing.xs
        column.axis = .vertical
        column.alignment = .leading
        column.spacing = 2
        column.isAccessibilityElement = true
        column.addArrangedSubview(title)
        column.addArrangedSubview(numbers)
    }
}

final class HeroAvatarDisc: UIView {
    init(name: String, avatar: String?) {
        super.init(frame: .zero)
        let size: CGFloat = 28
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        layer.cornerRadius = size / 2
        layer.borderWidth = 2
        layer.borderColor = UIColor.cardBackground.cgColor
        clipsToBounds = true
        isAccessibilityElement = false
        if let avatar, let image = UIImage(named: "avatar-" + avatar) {
            backgroundColor = UIColor.kin.withAlphaComponent(0.14)
            let view = UIImageView(image: image)
            view.contentMode = .scaleAspectFit
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: topAnchor, constant: size * 0.06),
                view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: size * 0.06),
                view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -size * 0.06),
                view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -size * 0.06),
            ])
        } else {
            let palette: [UIColor] = [.systemIndigo, .systemGreen, .systemOrange, .systemPink, .systemTeal, .systemPurple, .systemBlue, .systemBrown]
            backgroundColor = palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
            let letter = UILabel()
            letter.text = String(name.prefix(1)).uppercased()
            letter.font = .systemFont(ofSize: size * 0.46, weight: .semibold)
            letter.textColor = .white
            letter.translatesAutoresizingMaskIntoConstraints = false
            addSubview(letter)
            NSLayoutConstraint.activate([
                letter.centerXAnchor.constraint(equalTo: centerXAnchor),
                letter.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

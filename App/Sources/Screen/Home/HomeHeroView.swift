import LedgerDomain
import UIKit

/// The home card. One vertical stack; the action row is a fill-aligned stack so every capsule matches the tallest.
final class HomeHeroView: UIView, UIContentView {
    struct Configuration: UIContentConfiguration {
        var row: HomeRow
        var day: TripDay?
        var stage: TripStage?
        var returned = false
        var next: Plan?
        var onScan: (ReceiptSource) -> Void
        var onWrite: () -> Void
        var onOpen: () -> Void
        var onSettle: () -> Void
        var onFinish: () -> Void
        var onNavigate: (Plan) -> Void

        func makeContentView() -> UIView & UIContentView { HomeHeroView(self) }
        func updated(for state: UIConfigurationState) -> Configuration { self }
    }

    var configuration: UIContentConfiguration { didSet { render() } }

    private let card = UIView()
    private let column = UIStackView()
    private let caption = UILabel()
    private let name = UILabel()
    private let meta = UILabel()
    private let cover = UIImageView()

    private let ledger = UIStackView()
    private let monthTitle = UILabel()
    private let monthAmount = UILabel()
    private let oweTitle = UILabel()
    private let oweAmount = UILabel()
    private let oweBlock = UIStackView()
    private let shares = ShareBar()
    private let legend = UILabel()
    private let shareBlock = UIStackView()
    private let hint = UILabel()
    private let todayTitle = UILabel()
    private let todayRows = UIStackView()
    private let todayBlock = UIView()

    private let progress = ProgressGrid()
    private let cord = KnotCordView()
    private let upNext = UpNextRow()
    private let stats = StatsRow()
    private let balanceCaption = UILabel()
    private let balanceValue = UILabel()
    private let balanceBlock = UIStackView()
    private let openItems = UILabel()

    private let faces = UIStackView()
    private let tools = UIStackView()
    private let midSpacer = UIView()
    private let endSpacer = UIView()
    private let write = UIButton(configuration: .glass())
    private let scan = UIButton(configuration: .glass())
    private let primary = UIButton(configuration: .borderedProminent())
    private let actions = UIStackView()

    private var onScan: (ReceiptSource) -> Void = { _ in }
    private var onWrite: () -> Void = {}
    private var onPrimary: () -> Void = {}
    private var onNavigate: (Plan) -> Void = { _ in }
    private var navigatePlan: Plan?

    init(_ configuration: Configuration) {
        self.configuration = configuration
        super.init(frame: .zero)
        build()
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        render()
    }

    private func build() {
        backgroundColor = .clear
        card.backgroundColor = .cardBackground
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        column.axis = .vertical
        column.spacing = Spacing.l
        column.isLayoutMarginsRelativeArrangement = true
        column.layoutMargins = UIEdgeInsets(top: 18 + Spacing.xs, left: 18, bottom: 18, right: 18)
        column.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(column)

        caption.accessibilityIdentifier = "hero-caption"
        name.numberOfLines = 2
        meta.numberOfLines = 2
        let titles = UIStackView(arrangedSubviews: [caption, name, meta])
        titles.axis = .vertical
        titles.alignment = .leading
        titles.spacing = Spacing.xs
        titles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let gap = UIView()
        gap.widthAnchor.constraint(equalToConstant: Self.coverSide).isActive = true
        let header = UIStackView(arrangedSubviews: [titles, gap])
        header.alignment = .top
        header.spacing = Spacing.m
        column.addArrangedSubview(header)

        monthTitle.textColor = .secondaryLabel
        monthAmount.adjustsFontSizeToFitWidth = true
        monthAmount.minimumScaleFactor = 0.6
        let month = UIStackView(arrangedSubviews: [monthTitle, monthAmount])
        month.axis = .vertical
        month.alignment = .leading
        month.spacing = 2
        month.isAccessibilityElement = true
        month.accessibilityIdentifier = "hero-month"
        oweTitle.textColor = .secondaryLabel
        oweBlock.axis = .vertical
        oweBlock.alignment = .leading
        oweBlock.spacing = 2
        oweBlock.addArrangedSubview(oweTitle)
        oweBlock.addArrangedSubview(oweAmount)
        oweBlock.setContentHuggingPriority(.required, for: .horizontal)
        let monthRow = UIStackView(arrangedSubviews: [month, oweBlock])
        monthRow.alignment = .bottom
        monthRow.spacing = Spacing.l
        ledger.axis = .vertical
        ledger.spacing = Spacing.s
        ledger.addArrangedSubview(monthRow)
        legend.textColor = .secondaryLabel
        legend.numberOfLines = 1
        legend.adjustsFontSizeToFitWidth = true
        legend.minimumScaleFactor = 0.8
        shareBlock.axis = .vertical
        shareBlock.spacing = Spacing.s
        shareBlock.addArrangedSubview(shares)
        shareBlock.addArrangedSubview(legend)
        shares.isAccessibilityElement = false
        ledger.addArrangedSubview(shareBlock)
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0
        ledger.addArrangedSubview(hint)
        todayTitle.textColor = .secondaryLabel
        todayRows.axis = .vertical
        todayRows.spacing = Spacing.s
        let todayColumn = UIStackView(arrangedSubviews: [todayTitle, todayRows])
        todayColumn.axis = .vertical
        todayColumn.spacing = Spacing.s
        todayColumn.translatesAutoresizingMaskIntoConstraints = false
        let hairline = UIView()
        hairline.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        hairline.translatesAutoresizingMaskIntoConstraints = false
        todayBlock.addSubview(hairline)
        todayBlock.addSubview(todayColumn)
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: todayBlock.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: todayBlock.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: todayBlock.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            todayColumn.topAnchor.constraint(equalTo: todayBlock.topAnchor, constant: Spacing.m),
            todayColumn.leadingAnchor.constraint(equalTo: todayBlock.leadingAnchor),
            todayColumn.trailingAnchor.constraint(equalTo: todayBlock.trailingAnchor),
            todayColumn.bottomAnchor.constraint(equalTo: todayBlock.bottomAnchor),
        ])
        ledger.addArrangedSubview(todayBlock)
        column.addArrangedSubview(ledger)
        column.addArrangedSubview(progress)
        column.addArrangedSubview(cord)
        column.addArrangedSubview(upNext)
        column.addArrangedSubview(stats)

        balanceCaption.textColor = .secondaryLabel
        balanceValue.adjustsFontSizeToFitWidth = true
        balanceValue.minimumScaleFactor = 0.6
        balanceBlock.axis = .vertical
        balanceBlock.alignment = .leading
        balanceBlock.spacing = 2
        balanceBlock.addArrangedSubview(balanceCaption)
        balanceBlock.addArrangedSubview(balanceValue)
        balanceBlock.isAccessibilityElement = true
        balanceBlock.accessibilityIdentifier = "hero-balance"
        column.addArrangedSubview(balanceBlock)
        openItems.textColor = .secondaryLabel
        openItems.numberOfLines = 0
        column.addArrangedSubview(openItems)

        faces.spacing = -8
        faces.alignment = .center
        [midSpacer, endSpacer].forEach {
            $0.setContentHuggingPriority(.init(1), for: .horizontal)
            $0.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            $0.widthAnchor.constraint(greaterThanOrEqualToConstant: Spacing.s).isActive = true
        }
        tools.alignment = .fill
        tools.spacing = Spacing.s
        tools.distribution = .fillProportionally
        [write, scan].forEach(tools.addArrangedSubview)
        tools.setContentHuggingPriority(.required, for: .horizontal)
        tools.setContentCompressionResistancePriority(UILayoutPriority(749), for: .horizontal)
        actions.alignment = .fill
        actions.spacing = Spacing.s
        // Ledger and live expand midSpacer so the pair trails. Upcoming and back expand endSpacer so the primary trails.
        [faces, midSpacer, tools, endSpacer, primary].forEach(actions.addArrangedSubview)
        faces.setContentHuggingPriority(.required, for: .horizontal)
        faces.setContentCompressionResistancePriority(.required, for: .horizontal)
        primary.setContentHuggingPriority(.required, for: .horizontal)
        primary.setContentCompressionResistancePriority(.required, for: .horizontal)
        column.addArrangedSubview(actions)

        write.accessibilityIdentifier = "hero-write"
        scan.accessibilityIdentifier = "hero-scan"
        write.addAction(UIAction { [weak self] _ in self?.onWrite() }, for: .primaryActionTriggered)
        scan.addAction(UIAction { [weak self] _ in self?.onScan(.camera) }, for: .primaryActionTriggered)
        scan.menu = UIMenu(children: [
            UIAction(title: String(localized: "Take Photo"), image: UIImage(systemName: "camera")) { [weak self] _ in self?.onScan(.camera) },
            UIAction(title: String(localized: "Photo Library"), image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.onScan(.library) },
        ])
        scan.showsMenuAsPrimaryAction = false
        primary.addAction(UIAction { [weak self] _ in self?.onPrimary() }, for: .primaryActionTriggered)
        upNext.onDirections = { [weak self] in
            guard let plan = self?.navigatePlan else { return }
            self?.onNavigate(plan)
        }

        cover.contentMode = .scaleAspectFit
        cover.isAccessibilityElement = false
        cover.layer.shadowColor = UIColor.black.cgColor
        cover.layer.shadowOpacity = 0.12
        cover.layer.shadowRadius = 8
        cover.layer.shadowOffset = CGSize(width: 0, height: 6)
        cover.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cover)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: Self.coverLift),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.topAnchor.constraint(equalTo: card.topAnchor),
            column.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            column.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            cover.topAnchor.constraint(equalTo: topAnchor),
            cover.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            cover.widthAnchor.constraint(equalToConstant: Self.coverSide),
            cover.heightAnchor.constraint(equalToConstant: Self.coverSide),
        ])
    }

    private func render() {
        guard let model = configuration as? Configuration else { return }
        let row = model.row
        onScan = model.onScan
        onWrite = model.onWrite
        onNavigate = model.onNavigate
        navigatePlan = model.next

        applyFonts()
        caption.text = Self.caption(row, stage: model.stage, returned: model.returned, day: model.day)
        caption.textColor = row.ledger.isTrip ? .accent : .kin
        name.text = row.ledger.name
        meta.text = Self.meta(row, returned: model.returned)
        cover.image = UIImage(named: "cover-" + LedgerCovers.cover(type: row.ledger.type, name: row.ledger.name))

        let upcoming = row.ledger.isTrip && row.ledger.startsOn != nil && row.ledger.endsOn != nil && { if case .upcoming = model.stage { true } else { false } }()
        let mode: Mode = !row.ledger.isTrip ? .ledger : upcoming ? .upcoming : model.returned ? .back : .live
        ledger.isHidden = mode != .ledger
        progress.isHidden = mode != .upcoming
        cord.isHidden = mode != .live || model.day == nil
        upNext.isHidden = mode != .live || model.day == nil || model.next == nil
        stats.isHidden = mode != .live
        balanceBlock.isHidden = mode != .back
        openItems.isHidden = mode != .back || row.openItems == 0

        if mode == .ledger { renderLedger(row) }
        if mode == .upcoming, let start = row.ledger.startsOn, let end = row.ledger.endsOn {
            progress.set(TripProgress(plans: row.plans, startsOn: start, endsOn: end))
        }
        if let day = model.day { cord.day = day }
        if let next = model.next { upNext.set(next) }
        if mode == .live { stats.set(today: row.today.formatted, count: row.todayCount, balance: Self.balanceLabel(row.tone), amount: Self.balanceAmount(row), tint: row.tone.uiColor) }
        if mode == .back {
            balanceCaption.text = Self.balanceLabel(row.tone)
            balanceValue.text = row.tone == .neutral ? String(localized: "Settled up") : Self.balanceAmount(row)
            balanceValue.textColor = row.tone.uiColor
            balanceBlock.accessibilityLabel = "\(balanceCaption.text ?? "") \(balanceValue.text ?? "")"
            openItems.text = String(localized: "\(row.openItems) receipts still to process")
        }

        let writes = !row.isReadOnly
        let primaryTitle: String?
        let primaryID: String?
        switch mode {
        case .upcoming:
            primaryTitle = String(localized: "Open Trip")
            primaryID = "hero-open"
            onPrimary = model.onOpen
        case .back where writes && (row.net?.minor ?? 0) == 0:
            primaryTitle = String(localized: "Mark as Done")
            primaryID = "hero-finish"
            onPrimary = model.onFinish
        case .back where writes:
            primaryTitle = String(localized: "Settle Up")
            primaryID = "hero-settle"
            onPrimary = model.onSettle
        default:
            primaryTitle = nil
            primaryID = nil
        }
        let split = primaryTitle != nil
        faces.isHidden = mode != .live
        if mode == .live { setFaces(row.faces) }
        midSpacer.isHidden = split
        endSpacer.isHidden = !split
        write.isHidden = !writes
        scan.isHidden = !writes
        tools.isHidden = !writes
        primary.isHidden = primaryTitle == nil
        primary.accessibilityIdentifier = primary.isHidden ? nil : primaryID
        actions.isHidden = faces.isHidden && write.isHidden && primary.isHidden
        Self.style(write, title: String(localized: "Add Expense"), kind: .glass)
        Self.style(scan, title: String(localized: "Scan Receipt"), kind: mode == .ledger || mode == .live ? .prominent : .glass, image: Self.receipt)
        Self.style(primary, title: primaryTitle ?? "", kind: .filled)
    }

    private func renderLedger(_ row: HomeRow) {
        monthTitle.text = String(localized: "Spent this month")
        monthAmount.text = row.month.formatted
        monthAmount.superview?.accessibilityLabel = "\(monthTitle.text ?? ""), \(monthAmount.text ?? "")"
        if let net = row.net, net.minor != 0 {
            oweTitle.text = net.minor > 0 ? String(localized: "You're owed") : String(localized: "You owe")
            oweAmount.text = Money(minor: abs(net.minor), currency: net.currency).formatted
            oweAmount.textColor = row.tone.uiColor
            oweBlock.isHidden = false
        } else {
            oweBlock.isHidden = true
        }
        let showShares = row.month.minor > 0 && !row.monthShares.isEmpty
        shareBlock.isHidden = !showShares
        hint.isHidden = showShares
        if showShares {
            let total = row.monthShares.reduce(Int64(0)) { $0 + $1.amount.minor }
            shares.parts = row.monthShares.map {
                let fraction = total > 0 ? CGFloat($0.amount.minor) / CGFloat(total) : 0
                let color: UIColor = $0.isRest ? .tertiaryLabel : CategoryStyle.color(for: $0.category)
                return (color, fraction)
            }
            legend.text = row.monthShares.map {
                let fraction = total > 0 ? Double($0.amount.minor) / Double(total) : 0
                let name = CategoryPresets.displayName(for: $0.category) ?? $0.category
                return "\(name) \(fraction.formatted(.percent.precision(.fractionLength(0))))"
            }.joined(separator: " · ")
        } else {
            hint.text = String(localized: "Say an expense below, like “lunch 35”, or snap a receipt.")
        }
        todayRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in row.todayItems {
            let merchant = UILabel()
            merchant.font = .preferredFont(forTextStyle: .subheadline)
            merchant.text = item.merchant
            merchant.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let amount = UILabel()
            amount.font = Self.rounded(.subheadline, .semibold, digits: true)
            amount.text = item.amount.formatted
            amount.setContentHuggingPriority(.required, for: .horizontal)
            let line = UIStackView(arrangedSubviews: [merchant, amount])
            line.spacing = Spacing.s
            todayRows.addArrangedSubview(line)
        }
        todayBlock.isHidden = row.todayItems.isEmpty
        todayTitle.text = String(localized: "Today")
    }

    private func setFaces(_ people: [HomeRow.Face]) {
        faces.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for face in people.prefix(5) {
            let avatar = AvatarDisc(name: face.name, avatar: face.avatar)
            faces.addArrangedSubview(avatar)
        }
    }

    private func applyFonts() {
        caption.font = Self.mincho(13)
        name.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .title2).pointSize, weight: .bold)
        meta.font = .preferredFont(forTextStyle: .footnote)
        monthTitle.font = .preferredFont(forTextStyle: .caption1)
        monthAmount.font = Self.rounded(.largeTitle, .semibold, digits: true)
        oweTitle.font = .preferredFont(forTextStyle: .caption1)
        oweAmount.font = Self.rounded(.title3, .semibold, digits: true)
        legend.font = .preferredFont(forTextStyle: .footnote)
        hint.font = .preferredFont(forTextStyle: .footnote)
        todayTitle.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .semibold)
        balanceCaption.font = .preferredFont(forTextStyle: .caption1)
        balanceValue.font = Self.rounded(.largeTitle, .semibold, digits: true)
        openItems.font = .preferredFont(forTextStyle: .footnote)
        meta.textColor = .secondaryLabel
    }

    /// How far the cover sits above the card. The rest of the artwork hangs inside, over the empty corner.
    private static let coverLift: CGFloat = 16
    private static let coverSide: CGFloat = 112

    private enum Mode { case ledger, upcoming, live, back }

    private static func caption(_ row: HomeRow, stage: TripStage?, returned: Bool, day: TripDay?) -> String {
        guard row.ledger.isTrip else { return String(localized: "This month · \(Date().formatted(.dateTime.month(.abbreviated)))") }
        if case .upcoming(let days) = stage { return String(localized: "Before the trip · \(days) days to go") }
        if returned, let end = row.ledger.endsOn { return String(localized: "Back · ended \(DayFormat.monthDay(end) ?? end)") }
        guard let day else { return String(localized: "Recent") }
        return "\(TripDayText.day(day.index)) · \(TripDayText.length(day.count))"
    }

    private static func meta(_ row: HomeRow, returned: Bool) -> String {
        var parts = [String(localized: "\(row.members) people")]
        guard let start = row.ledger.startsOn, let end = row.ledger.endsOn else { return parts[0] }
        if returned {
            parts.append(String(localized: "\((LocalClock.days(from: start, to: end) ?? 0) + 1) days"))
            parts.append(String(localized: "Total \(row.total.formatted)"))
        } else {
            parts.append(DayFormat.range(start, end) ?? "")
            parts.append(String(localized: "Settle in \(row.ledger.settlementCurrency)"))
        }
        return parts.joined(separator: " · ")
    }

    private static func balanceLabel(_ tone: HomeRow.Tone) -> String {
        switch tone {
        case .owe: String(localized: "You owe")
        case .receive: String(localized: "You're owed")
        case .warning, .neutral: String(localized: "Balance")
        }
    }

    private static func balanceAmount(_ row: HomeRow) -> String {
        switch row.tone {
        case .owe, .receive: row.net.map { Money(minor: abs($0.minor), currency: $0.currency).formatted } ?? ""
        case .warning, .neutral: row.status
        }
    }

    private static func mincho(_ size: CGFloat) -> UIFont {
        let font = UIFont(name: "Hiragino Mincho ProN", size: size) ?? .systemFont(ofSize: size, weight: .heavy)
        let descriptor = font.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.heavy]])
        return UIFont(descriptor: descriptor, size: size)
    }

    fileprivate static func rounded(_ style: UIFont.TextStyle, _ weight: UIFont.Weight, digits: Bool) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: style).pointSize
        var descriptor = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.rounded) ?? UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        if digits {
            descriptor = descriptor.addingAttributes([.featureSettings: [[
                UIFontDescriptor.FeatureKey.featureIdentifier: kNumberSpacingType,
                UIFontDescriptor.FeatureKey.typeIdentifier: kMonospacedNumbersSelector,
            ]]])
        }
        return UIFont(descriptor: descriptor, size: size)
    }

    private enum Kind { case glass, prominent, filled }
    private static let receipt = MusubiIcon.uiImage(for: "camera.fill")?.preparingThumbnail(of: CGSize(width: 18, height: 18))?.withRenderingMode(.alwaysTemplate)

    private static func style(_ button: UIButton, title: String, kind: Kind, image: UIImage? = nil) {
        var config: UIButton.Configuration = switch kind {
        case .glass: .glass()
        case .prominent: .prominentGlass()
        case .filled: .borderedProminent()
        }
        config.cornerStyle = .capsule
        config.buttonSize = .small
        config.indicator = .none
        config.title = title
        config.image = image
        config.imagePadding = image == nil ? 0 : Spacing.xs
        config.titleLineBreakMode = .byTruncatingTail
        if kind == .glass { config.baseForegroundColor = .label }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            let size = UIFont.preferredFont(forTextStyle: .subheadline).pointSize
            attributes.font = .systemFont(ofSize: size, weight: .semibold)
            return attributes
        }
        button.configuration = config
        fitTitle(button)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        [write, scan, primary].forEach(Self.fitTitle)
    }

    /// Capsule titles shrink instead of turning into “Add E…”.
    private static func fitTitle(_ button: UIButton) {
        func walk(_ view: UIView) {
            if let label = view as? UILabel {
                label.adjustsFontSizeToFitWidth = true
                label.minimumScaleFactor = 0.7
                label.allowsDefaultTighteningForTruncation = true
            }
            view.subviews.forEach(walk)
        }
        walk(button)
    }
}

private final class ShareBar: UIView {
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

private final class ProgressGrid: UIView {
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
            captions[index].font = .preferredFont(forTextStyle: .caption1)
            captions[index].text = entry.0
            values[index].font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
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

private final class KnotCordView: UIView {
    var day = TripDay(index: 1, count: 1) { didSet { setNeedsDisplay(); accessibilityLabel = Self.label(day) } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 28) }

    override func draw(_ rect: CGRect) {
        let size = bounds.size
        let y = size.height / 2
        let inset: CGFloat = 9
        let width = size.width - inset * 2
        func x(_ index: Int) -> CGFloat { inset + (day.count == 1 ? width / 2 : width * CGFloat(index - 1) / CGFloat(max(day.count - 1, 1))) }
        let tied = min(day.index, day.count + 1)
        let today = tied > day.count ? size.width - inset : tied < 1 ? inset : x(tied)
        let base = UIBezierPath()
        base.move(to: CGPoint(x: inset, y: y))
        base.addLine(to: CGPoint(x: size.width - inset, y: y))
        UIColor.label.withAlphaComponent(0.1).setStroke()
        base.lineWidth = 3
        base.stroke()
        for (offset, color) in [(-1.3, UIColor.accent), (1.3, UIColor.kin)] {
            let strand = UIBezierPath()
            strand.move(to: CGPoint(x: inset, y: y + offset))
            strand.addLine(to: CGPoint(x: today, y: y + offset))
            color.setStroke()
            strand.lineWidth = 2.2
            strand.stroke()
        }
        if day.count <= 14 {
            for index in stride(from: 1, to: tied, by: 1) { knot(at: x(index), y: y, done: true) }
            for index in stride(from: max(tied, 0) + 1, through: day.count, by: 1) { knot(at: x(index), y: y, done: false) }
        } else {
            knot(at: size.width - inset, y: y, done: false)
        }
        guard (1...day.count).contains(tied) else { return }
        UIColor.accent.setFill()
        UIBezierPath(ovalIn: CGRect(x: today - 9, y: y - 9, width: 18, height: 18)).fill()
        let mark = "今" as NSString // verbatim: knot mark, same glyph as KnotCord
        let font = UIFont(name: "Hiragino Mincho ProN", size: 11).map {
            UIFont(descriptor: $0.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.heavy]]), size: 11)
        } ?? .systemFont(ofSize: 11, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.cardBackground]
        let markSize = mark.size(withAttributes: attrs)
        mark.draw(at: CGPoint(x: today - markSize.width / 2, y: y - markSize.height / 2), withAttributes: attrs)
    }

    private func knot(at x: CGFloat, y: CGFloat, done: Bool) {
        if done {
            UIColor.accent.setStroke()
            let outer = UIBezierPath(ovalIn: CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9))
            outer.lineWidth = 2
            outer.stroke()
            UIColor.kin.setStroke()
            let inner = UIBezierPath(ovalIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4))
            inner.lineWidth = 1.6
            inner.stroke()
        } else {
            let dot = UIBezierPath(ovalIn: CGRect(x: x - 3.2, y: y - 3.2, width: 6.4, height: 6.4))
            UIColor.cardBackground.setFill()
            dot.fill()
            UIColor.secondaryLabel.withAlphaComponent(0.6).setStroke()
            dot.lineWidth = 1.4
            dot.stroke()
        }
    }

    private static func label(_ day: TripDay) -> String {
        day.index > day.count ? "\(day.count)-day trip, finished" : day.index < 1 ? "\(day.count)-day trip, not started" : "Day \(day.index) of \(day.count)"
    }
}

private final class UpNextRow: UIView {
    var onDirections: () -> Void = {}
    private let tile = UIImageView()
    private let when = UILabel()
    private let title = UILabel()
    private let directions = UIButton(type: .system)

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
        directions.setImage(UIImage(systemName: "arrow.triangle.turn.up.right.diamond.fill"), for: .normal)
        directions.tintColor = .accent
        directions.backgroundColor = .tertiarySystemFill
        directions.layer.cornerRadius = 22
        directions.clipsToBounds = true
        directions.translatesAutoresizingMaskIntoConstraints = false
        directions.addAction(UIAction { [weak self] _ in self?.onDirections() }, for: .primaryActionTriggered)
        let row = UIStackView(arrangedSubviews: [plate, text, directions])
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
            directions.widthAnchor.constraint(equalToConstant: 44),
            directions.heightAnchor.constraint(equalToConstant: 44),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ plan: Plan) {
        when.font = .preferredFont(forTextStyle: .caption1)
        title.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .semibold)
        when.text = String(localized: "Up next · \(plan.startTime ?? "")")
        title.text = plan.title
        tile.image = MusubiIcon.uiImage(for: PlanStyle.symbol(for: plan.kind))
        directions.isHidden = plan.placeId == nil
        directions.accessibilityLabel = String(localized: "Directions to \(plan.title)")
    }
}

private final class StatsRow: UIView {
    private let todayTitle = UILabel()
    private let todayValue = UILabel()
    private let todayDetail = UILabel()
    private let balanceTitle = UILabel()
    private let balanceValue = UILabel()
    private let todayColumn = UIStackView()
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
        todayTitle.font = .preferredFont(forTextStyle: .caption1)
        todayTitle.text = String(localized: "Today")
        todayValue.font = HomeHeroView.rounded(.title3, .semibold, digits: true)
        todayValue.text = today
        todayDetail.font = .preferredFont(forTextStyle: .caption1)
        todayDetail.text = count > 0 ? String(localized: "\(count) expenses") : nil
        todayDetail.isHidden = count == 0
        balanceTitle.font = .preferredFont(forTextStyle: .caption1)
        balanceTitle.text = balance
        balanceValue.font = HomeHeroView.rounded(.title3, .semibold, digits: true)
        balanceValue.text = amount
        balanceValue.textColor = tint
        todayColumn.accessibilityLabel = [String(localized: "Today"), today, todayDetail.text].compactMap { $0 }.joined(separator: ", ")
        balanceColumn.accessibilityLabel = "\(balance), \(amount)"
    }

    private func fill(_ column: UIStackView, _ title: UILabel, _ value: UILabel, _ detail: UILabel?) {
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

private final class AvatarDisc: UIView {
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

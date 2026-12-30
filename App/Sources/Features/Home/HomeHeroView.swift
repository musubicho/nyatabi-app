import LedgerDomain
import UIKit

// The home card. One vertical stack; the action row is a fill-aligned stack so every capsule matches the tallest.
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
        var directions: (Plan) -> MapsDirections?
        var unread: Int64 = 0

        func makeContentView() -> UIView & UIContentView { HomeHeroView(self) }
        func updated(for state: UIConfigurationState) -> Configuration { self }
    }

    var configuration: UIContentConfiguration { didSet { render() } }

    let card = UIView()
    let column = UIStackView()
    let caption = UILabel()
    let name = UILabel()
    let meta = UILabel()
    let cover = UIImageView()
    let chatBadge = UILabel()

    let ledger = UIStackView()
    let monthTitle = UILabel()
    let monthAmount = UILabel()
    let oweTitle = UILabel()
    let oweAmount = UILabel()
    let oweBlock = UIStackView()
    let shares = HeroShareBar()
    let legend = UILabel()
    let shareBlock = UIStackView()
    let hint = UILabel()
    let todayTitle = UILabel()
    let todayRows = UIStackView()
    let todayBlock = UIView()

    let progress = HeroProgressGrid()
    let dayLine = HeroDayLineView()
    let daysLeft = UILabel()
    let captionRow = HeroFitRow()
    let upNext = HeroUpNextRow()
    let stats = HeroStatsRow()
    let balanceCaption = UILabel()
    let balanceValue = UILabel()
    let balanceBlock = UIStackView()
    let mineCaption = UILabel()
    let mineValue = UILabel()
    let mineBlock = UIStackView()
    let backRow = UIStackView()
    let backStatus = UILabel()
    let openItems = UILabel()

    let faces = UIStackView()
    let tools = UIStackView()
    let midSpacer = UIView()
    let endSpacer = UIView()
    let write = UIButton(configuration: .glass())
    let scan = UIButton(configuration: .glass())
    let primary = UIButton(configuration: .prominentGlass())
    let actions = UIStackView()

    var onScan: (ReceiptSource) -> Void = { _ in }
    var onWrite: () -> Void = {}
    var onPrimary: () -> Void = {}

    init(_ configuration: Configuration) {
        self.configuration = configuration
        super.init(frame: .zero)
        build()
        render()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self, UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (self: Self, _) in
            self.render()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        buildCard()
        buildHeader()
        buildLedger()
        buildBalance()
        buildActions()
        buildCover()
    }

    private func render() {
        guard let model = configuration as? Configuration else { return }
        let row = model.row
        onScan = model.onScan
        onWrite = model.onWrite
        upNext.directions = { model.next.flatMap(model.directions) }

        applyFonts()
        caption.text = Self.caption(row, stage: model.stage, returned: model.returned, day: model.day)
        caption.textColor = row.ledger.isTrip ? .accent : .kin
        name.text = row.ledger.name
        meta.text = Self.meta(row, returned: model.returned)
        cover.image = UIImage(named: "cover-" + LedgerCovers.cover(type: row.ledger.type, name: row.ledger.name))
        chatBadge.isHidden = model.unread == 0
        chatBadge.text = model.unread > 99 ? " 99+ " : " \(model.unread) "
        chatBadge.accessibilityLabel = String(localized: "\(model.unread) unread group messages")

        let upcoming = row.ledger.isTrip && row.ledger.startsOn != nil && row.ledger.endsOn != nil && { if case .upcoming = model.stage { true } else { false } }()
        let mode: Mode = !row.ledger.isTrip ? .ledger : upcoming ? .upcoming : model.returned ? .back : .live
        ledger.isHidden = mode != .ledger
        progress.isHidden = mode != .upcoming
        dayLine.isHidden = mode != .live || model.day == nil
        daysLeft.isHidden = dayLine.isHidden
        upNext.isHidden = mode != .live || model.day == nil || model.next == nil
        stats.isHidden = mode != .live
        backRow.isHidden = mode != .back
        openItems.isHidden = mode != .back || row.openItems == 0

        if mode == .ledger { renderLedger(row) }
        if mode == .upcoming, let start = row.ledger.startsOn, let end = row.ledger.endsOn {
            progress.set(TripProgress(plans: row.plans, startsOn: start, endsOn: end))
        }
        if let day = model.day {
            dayLine.day = day
            daysLeft.text = TripDayText.left(day)
        }
        if let next = model.next { upNext.set(next) }
        if mode == .live { stats.set(today: row.today.formatted, count: row.todayCount, balance: Self.balanceLabel(row.tone), amount: Self.balanceAmount(row), tint: row.tone.uiColor) }
        if mode == .back { renderBack(row) }

        let writes = !row.isReadOnly
        let primaryTitle: String?
        let primaryID: String?
        switch mode {
        case .upcoming, .back where writes && (row.net?.minor ?? 0) == 0 && !row.isOwner:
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
        scan.isHidden = !writes || !AISource.isEnabled
        tools.isHidden = !writes
        primary.isHidden = primaryTitle == nil
        primary.accessibilityIdentifier = primary.isHidden ? nil : primaryID
        actions.isHidden = faces.isHidden && write.isHidden && primary.isHidden
        let leadsWithScan = mode == .ledger || mode == .live
        Self.style(write, title: String(localized: "Add Expense"), kind: leadsWithScan && !AISource.isEnabled ? .prominent : .glass)
        Self.style(scan, title: String(localized: "Scan Receipt"), kind: leadsWithScan ? .prominent : .glass, image: Self.receipt)
        Self.style(primary, title: primaryTitle ?? "", kind: .prominent)
    }

    // Back from a trip: what the trip cost leads, your share sits beside it, the balance follows on its own line.
    private func renderBack(_ row: HomeRow) {
        balanceCaption.text = String(localized: "This trip")
        balanceValue.text = row.total.formatted
        balanceBlock.accessibilityLabel = "\(balanceCaption.text ?? "") \(balanceValue.text ?? "")"
        let mine = row.members > 1 ? row.myShare : nil
        mineBlock.isHidden = mine == nil
        mineCaption.text = String(localized: "Your share")
        mineValue.text = mine?.formatted
        mineBlock.accessibilityLabel = "\(mineCaption.text ?? "") \(mineValue.text ?? "")"
        backStatus.text = row.tone == .neutral ? String(localized: "You're settled up") : row.status
        backStatus.textColor = row.tone.uiColor
        backStatus.isHidden = row.tone == .neutral && row.members < 2
        openItems.text = String(localized: "\(row.openItems) receipts still to process")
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
        } else if row.month.minor == 0, row.year.minor > 0 {
            oweTitle.text = String(localized: "This year")
            oweAmount.text = row.year.formatted
            oweAmount.textColor = .label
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
            hint.text = AISource.isEnabled ? String(localized: "Say an expense below, like “lunch 35”, or snap a receipt.")
                : String(localized: "Tap Add Expense to record one.")
        }
        todayRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in row.todayItems {
            let merchant = UILabel()
            merchant.font = .appPreferredFont(forTextStyle: .subheadline)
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
            let avatar = HeroAvatarDisc(name: face.name, avatar: face.avatar)
            faces.addArrangedSubview(avatar)
        }
    }

    private func applyFonts() {
        caption.font = Self.mincho(13)
        daysLeft.font = .appPreferredFont(forTextStyle: .caption2)
        daysLeft.textColor = .secondaryLabel
        name.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .title2).pointSize, weight: .bold)
        meta.font = .appPreferredFont(forTextStyle: .footnote)
        monthTitle.font = .appPreferredFont(forTextStyle: .caption1)
        monthAmount.font = Self.rounded(.largeTitle, .semibold, digits: true)
        oweTitle.font = .appPreferredFont(forTextStyle: .caption1)
        oweAmount.font = Self.rounded(.title3, .semibold, digits: true)
        legend.font = .appPreferredFont(forTextStyle: .footnote)
        hint.font = .appPreferredFont(forTextStyle: .footnote)
        todayTitle.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .caption1).pointSize, weight: .semibold)
        balanceCaption.font = .appPreferredFont(forTextStyle: .caption1)
        balanceValue.font = Self.rounded(.largeTitle, .semibold, digits: true)
        mineCaption.font = .appPreferredFont(forTextStyle: .caption1)
        mineValue.font = Self.rounded(.title3, .semibold, digits: true)
        backStatus.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        openItems.font = .appPreferredFont(forTextStyle: .footnote)
        meta.textColor = .secondaryLabel
    }

    // How far the cover sits above the card. The rest of the artwork hangs inside, over the empty corner.
    static let coverLift: CGFloat = 16
    static let coverSide: CGFloat = 112

    private enum Mode { case ledger, upcoming, live, back }

    static func caption(_ row: HomeRow, stage: TripStage?, returned: Bool, day: TripDay?) -> String {
        guard row.ledger.isTrip else { return String(localized: "This month · \(Date().formatted(.dateTime.month(.abbreviated)))") }
        if case .upcoming(let days) = stage { return String(localized: "Before the trip · \(days) days to go") }
        if returned, let end = row.ledger.endsOn { return String(localized: "Back · ended \(DayFormat.monthDay(end) ?? end)") }
        guard let day else { return String(localized: "Recent") }
        return "\(TripDayText.day(day.index)) · \(TripDayText.length(day.count))"
    }

    static func meta(_ row: HomeRow, returned: Bool) -> String {
        var parts = [String(localized: "\(row.members) people")]
        guard let start = row.ledger.startsOn, let end = row.ledger.endsOn else { return parts[0] }
        if returned {
            parts.append(DayFormat.range(start, end) ?? "")
            parts.append(String(localized: "\((LocalClock.days(from: start, to: end) ?? 0) + 1) days"))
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

    static func rounded(_ style: UIFont.TextStyle, _ weight: UIFont.Weight, digits: Bool) -> UIFont {
        let size = UIFont.appPreferredFont(forTextStyle: style).pointSize
        var descriptor = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.rounded) ?? UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        if digits {
            descriptor = descriptor.addingAttributes([.featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
            ]]])
        }
        return UIFont(descriptor: descriptor, size: size)
    }

    private enum Kind { case glass, prominent }
    private static let receipt = MusubiIcon.uiImage(for: "camera.fill")?.preparingThumbnail(of: CGSize(width: 18, height: 18))?.withRenderingMode(.alwaysTemplate)

    private static func style(_ button: UIButton, title: String, kind: Kind, image: UIImage? = nil) {
        var config: UIButton.Configuration = switch kind {
        case .glass: .glass()
        case .prominent: .prominentGlass()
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
            let size = UIFont.appPreferredFont(forTextStyle: .subheadline).pointSize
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

    // Capsule titles shrink instead of turning into “Add E…”.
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

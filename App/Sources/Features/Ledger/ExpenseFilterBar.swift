import LedgerDomain
import LedgerPersistence
import UIKit

struct JourneyLayers: OptionSet, Hashable {
    let rawValue: Int

    static let maps = JourneyLayers(rawValue: 1 << 0)
    static let transport = JourneyLayers(rawValue: 1 << 1)
    static let places = JourneyLayers(rawValue: 1 << 2)
    static let lodging = JourneyLayers(rawValue: 1 << 3)
    static let spending = JourneyLayers(rawValue: 1 << 4)
    static let all: JourneyLayers = [.maps, .transport, .places, .lodging, .spending]

    static var choices: [(JourneyLayers, String)] {
        [(.maps, String(localized: "Daily Maps")), (.transport, String(localized: "Transport")), (.places, String(localized: "Places")),
         (.lodging, String(localized: "Lodging")), (.spending, String(localized: "Spending"))]
    }

    enum Preset: CaseIterable {
        case all, spending, itinerary, map

        init?(matching layers: JourneyLayers) {
            guard let preset = Self.allCases.first(where: { $0.layers == layers }) else { return nil }
            self = preset
        }

        var layers: JourneyLayers {
            switch self {
            case .all: .all
            case .spending: [.spending]
            case .itinerary: [.transport, .places, .lodging]
            case .map: [.maps, .places, .transport]
            }
        }

        var title: String {
            switch self {
            case .all: String(localized: "Everything")
            case .spending: String(localized: "Spending Only")
            case .itinerary: String(localized: "Itinerary Only")
            case .map: String(localized: "Map Only")
            }
        }

        var chipTitle: String {
            switch self {
            case .all: String(localized: "Show")
            case .spending: String(localized: "Spending")
            case .itinerary: String(localized: "Itinerary")
            case .map: String(localized: "Map")
            }
        }
    }

    static func layer(for kind: PlanKind) -> JourneyLayers {
        kind.isTransport ? .transport : kind == .lodging ? .lodging : .places
    }
}

final class ExpenseFilterBar: UIView {
    struct Options: Equatable {
        var members: [(id: EntityID, name: String)] = []
        var categories: [String] = []
        var days: [DateComponents] = []
        var hasMe = false

        static func == (lhs: Options, rhs: Options) -> Bool {
            lhs.members.map(\.id) == rhs.members.map(\.id) && lhs.members.map(\.name) == rhs.members.map(\.name)
                && lhs.categories == rhs.categories && lhs.days == rhs.days && lhs.hasMe == rhs.hasMe
        }
    }

    static let height: CGFloat = Spacing.m + 36 + Spacing.s + 32 + Spacing.s

    var filter = ExpenseFilter() { didSet { if filter != oldValue { refresh() } } }
    var options = Options() { didSet { if options != oldValue { refresh() } } }
    var onChange: ((ExpenseFilter) -> Void)?
    var layers: JourneyLayers? { didSet { if layers != oldValue { refresh() } } }
    var onLayersChange: ((JourneyLayers) -> Void)?

    private let search = UISearchTextField()
    private let chips = UIStackView()
    private let memberChip = ExpenseFilterBar.chip()
    private let categoryChip = ExpenseFilterBar.chip()
    private let dayChip = ExpenseFilterBar.chip()
    private let mineChip = ExpenseFilterBar.chip()
    private let layersChip = ExpenseFilterBar.chip()

    override init(frame: CGRect) {
        super.init(frame: frame)
        search.placeholder = String(localized: "Search merchants, places, members")
        search.borderStyle = .none
        search.backgroundColor = .cardBackground
        search.layer.cornerRadius = 18
        search.layer.cornerCurve = .continuous
        search.clipsToBounds = true
        search.returnKeyType = .search
        search.addAction(UIAction { [weak self] _ in
            guard let self, search.markedTextRange == nil else { return }
            filter.query = search.text ?? ""
            onChange?(filter)
        }, for: .editingChanged)
        search.addAction(UIAction { [weak self] _ in self?.search.resignFirstResponder() }, for: .editingDidEndOnExit)
        mineChip.showsMenuAsPrimaryAction = false
        mineChip.addAction(UIAction { [weak self] _ in self?.update { $0.mineOnly.toggle() } }, for: .primaryActionTriggered)

        layersChip.accessibilityIdentifier = "journey-layers"
        [layersChip, memberChip, categoryChip, dayChip, mineChip].forEach(chips.addArrangedSubview)
        chips.spacing = Spacing.s
        chips.translatesAutoresizingMaskIntoConstraints = false
        let scroller = UIScrollView()
        scroller.showsHorizontalScrollIndicator = false
        scroller.clipsToBounds = false
        scroller.addSubview(chips)

        let stack = UIStackView(arrangedSubviews: [search, scroller])
        stack.axis = .vertical
        stack.spacing = Spacing.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.m),
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            search.heightAnchor.constraint(equalToConstant: 36),
            scroller.heightAnchor.constraint(equalToConstant: 32),
            chips.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
            chips.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
            chips.leadingAnchor.constraint(equalTo: scroller.contentLayoutGuide.leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: scroller.contentLayoutGuide.trailingAnchor),
            chips.heightAnchor.constraint(equalTo: scroller.frameLayoutGuide.heightAnchor),
        ])
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func clear() {
        search.text = ""
        search.resignFirstResponder()
        filter = ExpenseFilter()
        onChange?(filter)
    }

    private func update(_ change: (inout ExpenseFilter) -> Void) {
        change(&filter)
        onChange?(filter)
        for chip in [memberChip, categoryChip, dayChip] {
            chip.contextMenuInteraction?.updateVisibleMenu { [weak chip] _ in chip?.menu ?? UIMenu() }
        }
    }

    private func refresh() {
        let names = Dictionary(options.members.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let memberCount = filter.payers.count + filter.consumers.count
        let memberTitle = switch (filter.payers.count, filter.consumers.count) {
        case (0, 0): String(localized: "Members")
        case (1, 0): String(localized: "Paid by \(filter.payers.first.flatMap { names[$0] } ?? "")")
        case (0, 1): String(localized: "Shared by \(filter.consumers.first.flatMap { names[$0] } ?? "")")
        default: String(localized: "Members · \(memberCount)")
        }
        style(memberChip, title: memberTitle, active: memberCount > 0, menu: true)
        memberChip.menu = memberMenu()

        let categoryTitle = filter.categories.count == 1 ? filter.categories.first.map(Self.categoryName) ?? "" : filter.categories.isEmpty ? String(localized: "Category") : String(localized: "Category · \(filter.categories.count)")
        style(categoryChip, title: categoryTitle, active: !filter.categories.isEmpty, menu: true)
        categoryChip.menu = categoryMenu()

        style(dayChip, title: filter.day.map(DayHeaderView.label(for:)) ?? String(localized: "Date"), active: filter.day != nil, menu: true)
        dayChip.menu = dayMenu()

        style(mineChip, title: String(localized: "Involves Me"), active: filter.mineOnly, menu: false)
        let showsSpending = layers?.contains(.spending) ?? true
        memberChip.isHidden = !showsSpending
        categoryChip.isHidden = !showsSpending
        mineChip.isHidden = !options.hasMe || !showsSpending

        if search.text != filter.query { search.text = filter.query }

        layersChip.isHidden = layers == nil
        if let layers {
            style(layersChip, title: JourneyLayers.Preset(matching: layers)?.chipTitle ?? String(localized: "Custom"), active: layers != .all, menu: true)
            layersChip.menu = layersMenu(layers)
        }

        let order = [memberChip, categoryChip, dayChip, mineChip]
        let selected = { (chip: UIButton) in chip.accessibilityTraits.contains(.selected) }
        let arranged = [layersChip] + order.filter(selected) + order.filter { !selected($0) }
        if chips.arrangedSubviews != arranged {
            for (index, chip) in arranged.enumerated() { chips.insertArrangedSubview(chip, at: index) }
        }
    }

    private func memberMenu() -> UIMenu {
        func group(_ title: String, _ keyPath: WritableKeyPath<ExpenseFilter, Set<EntityID>>) -> UIMenu {
            UIMenu(title: title, options: .displayInline, children: options.members.map { member in
                UIAction(title: member.name, attributes: .keepsMenuPresented, state: filter[keyPath: keyPath].contains(member.id) ? .on : .off) { [weak self] _ in
                    self?.update { $0[keyPath: keyPath].formSymmetricDifference([member.id]) }
                }
            })
        }
        return menu(clearing: filter.payers.isEmpty && filter.consumers.isEmpty ? nil : { $0.payers = []; $0.consumers = [] },
                    [group(String(localized: "Paid By"), \.payers), group(String(localized: "Shared By"), \.consumers)])
    }

    private func layersMenu(_ layers: JourneyLayers) -> UIMenu {
        let presets = JourneyLayers.Preset.allCases.map { preset in
            UIAction(title: preset.title, state: layers == preset.layers ? .on : .off) { [weak self] _ in self?.setLayers(preset.layers) }
        }
        let custom = JourneyLayers.choices.map { layer, title in
            UIAction(title: title, attributes: .keepsMenuPresented, state: layers.contains(layer) ? .on : .off) { [weak self] _ in
                guard let self, var current = self.layers else { return }
                current.formSymmetricDifference(layer)
                setLayers(current)
                layersChip.contextMenuInteraction?.updateVisibleMenu { [weak self] _ in self?.layersChip.menu ?? UIMenu() }
            }
        }
        return UIMenu(children: [
            UIMenu(options: [.displayInline, .singleSelection], children: presets),
            UIMenu(title: String(localized: "Custom"), image: MusubiIcon.uiImage(for: "square.3.layers.3d"), children: custom),
        ])
    }

    private func setLayers(_ layers: JourneyLayers) {
        self.layers = layers
        onLayersChange?(layers)
    }

    private func categoryMenu() -> UIMenu {
        menu(clearing: filter.categories.isEmpty ? nil : { $0.categories = [] }, options.categories.map { category in
            UIAction(title: Self.categoryName(category), attributes: .keepsMenuPresented, state: filter.categories.contains(category) ? .on : .off) { [weak self] _ in
                self?.update { $0.categories.formSymmetricDifference([category]) }
            }
        })
    }

    private func dayMenu() -> UIMenu {
        let all = UIAction(title: String(localized: "All Dates"), state: filter.day == nil ? .on : .off) { [weak self] _ in self?.update { $0.day = nil } }
        return UIMenu(options: .singleSelection, children: [all] + options.days.map { day in
            UIAction(title: DayHeaderView.label(for: day), state: filter.day == day ? .on : .off) { [weak self] _ in
                self?.update { $0.day = day }
            }
        })
    }

    private func menu(clearing clear: ((inout ExpenseFilter) -> Void)?, _ children: [UIMenuElement]) -> UIMenu {
        guard let clear else { return UIMenu(children: children) }
        let reset = UIAction(title: String(localized: "Clear"), musubi: "xmark.circle", attributes: .destructive) { [weak self] _ in self?.update(clear) }
        return UIMenu(children: [UIMenu(options: .displayInline, children: [reset])] + children)
    }

    private func style(_ chip: UIButton, title: String, active: Bool, menu: Bool) {
        var config = active ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.cornerStyle = .capsule
        config.title = title
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = UIFont.appPreferredFont(forTextStyle: .subheadline)
            return attributes
        }
        if !active { config.baseForegroundColor = .label; config.baseBackgroundColor = .cardBackground }
        if menu {
            config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold))
            config.imagePlacement = .trailing
            config.imagePadding = Spacing.xs
        }
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Spacing.m, bottom: 0, trailing: Spacing.m)
        chip.configuration = config
        chip.accessibilityTraits = active ? [.button, .selected] : .button
    }

    private static func chip() -> UIButton {
        let button = UIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        return button
    }

    static func categoryName(_ category: String) -> String {
        category == ExpenseFilter.uncategorized ? String(localized: "Uncategorized") : CategoryPresets.displayName(for: category) ?? category
    }
}

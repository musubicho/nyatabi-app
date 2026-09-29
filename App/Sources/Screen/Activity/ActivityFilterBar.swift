import LedgerDomain
import LedgerPersistence
import UIKit

final class ActivityFilterBar: UIView {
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

    var filter = ActivityFilter() { didSet { if filter != oldValue { refresh() } } }
    var options = Options() { didSet { if options != oldValue { refresh() } } }
    var onChange: ((ActivityFilter) -> Void)?

    private let search = UISearchTextField()
    private let chips = UIStackView()
    private let memberChip = ActivityFilterBar.chip()
    private let categoryChip = ActivityFilterBar.chip()
    private let dayChip = ActivityFilterBar.chip()
    private let mineChip = ActivityFilterBar.chip()

    override init(frame: CGRect) {
        super.init(frame: frame)
        search.placeholder = "搜索商户、地点、成员"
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

        [memberChip, categoryChip, dayChip, mineChip].forEach(chips.addArrangedSubview)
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
        filter = ActivityFilter()
        onChange?(filter)
    }

    private func update(_ change: (inout ActivityFilter) -> Void) {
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
        case (0, 0): "成员"
        case (1, 0): "\(names[filter.payers.first!] ?? "")付的"
        case (0, 1): "\(names[filter.consumers.first!] ?? "")参与"
        default: "成员 · \(memberCount)"
        }
        style(memberChip, title: memberTitle, active: memberCount > 0, menu: true)
        memberChip.menu = memberMenu()

        let categoryTitle = filter.categories.count == 1 ? Self.categoryName(filter.categories.first!) : filter.categories.isEmpty ? "分类" : "分类 · \(filter.categories.count)"
        style(categoryChip, title: categoryTitle, active: !filter.categories.isEmpty, menu: true)
        categoryChip.menu = categoryMenu()

        style(dayChip, title: filter.day.map(DayHeaderView.label(for:)) ?? "日期", active: filter.day != nil, menu: true)
        dayChip.menu = dayMenu()

        style(mineChip, title: "与我有关", active: filter.mineOnly, menu: false)
        mineChip.isHidden = !options.hasMe

        if search.text != filter.query { search.text = filter.query }

        let order = [memberChip, categoryChip, dayChip, mineChip]
        let selected = { (chip: UIButton) in chip.accessibilityTraits.contains(.selected) }
        let arranged = order.filter(selected) + order.filter { !selected($0) }
        if chips.arrangedSubviews != arranged {
            for (index, chip) in arranged.enumerated() { chips.insertArrangedSubview(chip, at: index) }
        }
    }

    private func memberMenu() -> UIMenu {
        func group(_ title: String, _ keyPath: WritableKeyPath<ActivityFilter, Set<EntityID>>) -> UIMenu {
            UIMenu(title: title, options: .displayInline, children: options.members.map { member in
                UIAction(title: member.name, attributes: .keepsMenuPresented, state: filter[keyPath: keyPath].contains(member.id) ? .on : .off) { [weak self] _ in
                    self?.update { $0[keyPath: keyPath].formSymmetricDifference([member.id]) }
                }
            })
        }
        return menu(clearing: filter.payers.isEmpty && filter.consumers.isEmpty ? nil : { $0.payers = []; $0.consumers = [] },
                    [group("谁付的", \.payers), group("谁参与", \.consumers)])
    }

    private func categoryMenu() -> UIMenu {
        menu(clearing: filter.categories.isEmpty ? nil : { $0.categories = [] }, options.categories.map { category in
            UIAction(title: Self.categoryName(category), attributes: .keepsMenuPresented, state: filter.categories.contains(category) ? .on : .off) { [weak self] _ in
                self?.update { $0.categories.formSymmetricDifference([category]) }
            }
        })
    }

    private func dayMenu() -> UIMenu {
        let all = UIAction(title: "全部日期", state: filter.day == nil ? .on : .off) { [weak self] _ in self?.update { $0.day = nil } }
        return UIMenu(options: .singleSelection, children: [all] + options.days.map { day in
            UIAction(title: DayHeaderView.label(for: day), state: filter.day == day ? .on : .off) { [weak self] _ in
                self?.update { $0.day = day }
            }
        })
    }

    private func menu(clearing clear: ((inout ActivityFilter) -> Void)?, _ children: [UIMenuElement]) -> UIMenu {
        guard let clear else { return UIMenu(children: children) }
        let reset = UIAction(title: "清除", image: UIImage(systemName: "xmark.circle"), attributes: .destructive) { [weak self] _ in self?.update(clear) }
        return UIMenu(children: [UIMenu(options: .displayInline, children: [reset])] + children)
    }

    private func style(_ chip: UIButton, title: String, active: Bool, menu: Bool) {
        var config = active ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.cornerStyle = .capsule
        config.title = title
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = UIFont.preferredFont(forTextStyle: .subheadline)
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
        category == ActivityFilter.uncategorized ? "未分类" : category
    }
}

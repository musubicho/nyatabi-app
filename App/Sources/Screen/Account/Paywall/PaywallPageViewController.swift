import LedgerDomain
import LedgerPersistence
import StoreKit
import UIKit

final class PaywallPageViewController: UIViewController {
    private enum Section: Hashable { case intro, choices, packs, ledgers, crossSell, footer }
    private enum Item: Hashable { case context, ticket, active, purchaseOptions, pack(PointPack), ledgers, ledgerError, crossSell, footer }

    let page: PaywallPage
    private let context: PaywallContext?
    private let state: PaywallState
    private let onCrossSell: () -> Void
    private let onBuy: (Product) -> Void
    private let onRestore: () -> Void
    private let onLedgerDone: () -> Void
    private let model = BillingModel.shared
    private let account = AccountModel.shared
    private var plan = ProPlan.monthly
    private var pack = PointPack.large
    private var ledgers: [Ledger] = []
    private var ledgerError: String?
    private var stamped = false
    private let bar = PaywallBar()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var collectionBottom: NSLayoutConstraint!
    private var collectionFullHeight: NSLayoutConstraint!

    #if DEBUG
    var preview: PaywallPreview?
    private var isSignedIn: Bool { preview?.signedIn ?? account.isSignedIn }
    private var isPro: Bool { preview?.pro ?? model.isPro }
    private var productsFailed: Bool { preview?.offline ?? model.productsFailed }
    private var products: [String: Product] { preview?.offline == true ? [:] : model.products }
    #else
    private var isSignedIn: Bool { account.isSignedIn }
    private var isPro: Bool { model.isPro }
    private var productsFailed: Bool { model.productsFailed }
    private var products: [String: Product] { model.products }
    #endif
    private var lifetime: Bool { model.ownsApp }
    private var offered: [ProPlan] {
        ProPlan.offered(subscribed: model.hasSubscription, lifetime: lifetime)
            .filter { context != .placeSearch || BillingModel.productIds.contains($0.productId) }
    }
    private var subscriptions: [ProPlan] { [.monthly, .yearly, .weekly].filter(offered.contains) }
    private var buyouts: [ProPlan] { offered.filter(\.isBuyout) }
    private var chosenPlan: ProPlan { offered.contains(plan) ? plan : (subscriptions + buyouts).first ?? plan }

    init(page: PaywallPage, context: PaywallContext?, state: PaywallState, onCrossSell: @escaping () -> Void,
         onBuy: @escaping (Product) -> Void, onRestore: @escaping () -> Void, onLedgerDone: @escaping () -> Void) {
        self.page = page
        self.context = context
        self.state = state
        self.onCrossSell = onCrossSell
        self.onBuy = onBuy
        self.onRestore = onRestore
        self.onLedgerDone = onLedgerDone
        super.init(nibName: nil, bundle: nil)
        title = page == .pro ? String(localized: "Nyatabi Pro") : String(localized: "Buy AI Points")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        setUpCollectionView()
        bar.buy.addAction(UIAction { [weak self] _ in if let self, let product { onBuy(product) } }, for: .primaryActionTriggered)
        bar.restore.addAction(UIAction { [weak self] _ in self?.onRestore() }, for: .primaryActionTriggered)
        bar.retry.addAction(UIAction { [weak self] _ in Task { await self?.model.loadProducts() } }, for: .primaryActionTriggered)
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        collectionBottom = collectionView.bottomAnchor.constraint(equalTo: bar.topAnchor)
        collectionFullHeight = collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionBottom,
        ])
        if context == .ledgerLimit { refreshLedgers() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.collectionView.collectionViewLayout.invalidateLayout()
            self.setNeedsUpdateProperties()
        }
        setNeedsUpdateProperties()
    }

    override func updateProperties() {
        super.updateProperties()
        guard isViewLoaded else { return }
        stamped = state.stamped == page
        bar.isHidden = page == .pro && offered.isEmpty
        bar.keepDetailsInBar(!traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
        collectionBottom.isActive = !bar.isHidden
        collectionFullHeight.isActive = bar.isHidden
        bar.show(title: buttonTitle, busy: model.purchasing || state.restoring, enabled: product != nil && state.notice?.blocksBuying != true,
                 terms: terms, notice: shownNotice, canRetry: productsFailed)
        reload()
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = dataSource.sectionIdentifier(for: index) else { return nil }
            let columns = section == .packs && !environment.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 2 : 1
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(180))
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(180)))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Spacing.m)
            let result = NSCollectionLayoutSection(group: group)
            result.interGroupSpacing = Spacing.l
            result.contentInsets = NSDirectionalEdgeInsets(top: Spacing.s, leading: Spacing.l, bottom: Spacing.l, trailing: Spacing.l)
            return result
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.accessibilityIdentifier = "paywall-content"
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        let cell = UICollectionView.CellRegistration<PaywallCell, Item> { [weak self] cell, _, item in self?.configure(cell, item) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
    }

    private func reload() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.intro])
        if context?.content != nil { snapshot.appendItems([.context]) }
        snapshot.appendItems([.ticket])
        if page == .pro {
            if isPro { snapshot.appendItems([.active]) }
            if !offered.isEmpty { snapshot.appendSections([.choices]); snapshot.appendItems([.purchaseOptions]) }
        } else {
            snapshot.appendSections([.packs])
            snapshot.appendItems(PointPack.allCases.map(Item.pack))
        }
        if context == .ledgerLimit {
            snapshot.appendSections([.ledgers])
            if !ledgers.isEmpty { snapshot.appendItems([.ledgers]) }
            if ledgerError != nil { snapshot.appendItems([.ledgerError]) }
        }
        if page.crossSell(lobeHub: AISource.current == .lobehub) != nil { snapshot.appendSections([.crossSell]); snapshot.appendItems([.crossSell]) }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory, !bar.isHidden {
            snapshot.appendSections([.footer])
            snapshot.appendItems([.footer])
        }
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { existing.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configure(_ cell: PaywallCell, _ item: Item) {
        cell.isAccessibilityElement = false
        cell.accessibilityIdentifier = nil
        cell.accessibilityTraits = []
        switch item {
        case .context:
            if let content = context?.content { cell.show(PaywallCards.context(content)) }
        case .ticket:
            cell.show(PaywallCards.hero(page: page, pack: pack, balance: page == .points && isSignedIn ? model.status?.points.available ?? 0 : nil,
                                       stamped: stamped, accessibility: traitCollection.preferredContentSizeCategory.isAccessibilityCategory))
        case .active:
            cell.show(PaywallCards.active(expiresAt: model.status?.proExpiresAt, lifetime: lifetime, subscribed: model.hasSubscription) { [weak self] in self?.manageSubscription() })
        case .purchaseOptions:
            cell.show(purchaseOptions())
        case .pack(let pack):
            choice(ChoiceStub(pack: pack, product: products[pack.productId], isSelected: self.pack == pack), in: cell, identifier: "paywall-pack-\(pack.points)") { [weak self] in
                self?.pack = pack
                self?.setNeedsUpdateProperties()
            }
        case .ledgers:
            let header = groupHeader(title: String(localized: "Or mark a ledger as done"),
                                     note: String(localized: "Its records stay available for viewing and analysis. Reopen it to make changes."), stacked: true)
            cell.show(PaywallViews.stack([header, groupedCard(ledgers.map(ledgerRow))], spacing: Spacing.s))
        case .ledgerError:
            cell.show(PaywallViews.label(ledgerError, style: .footnote, color: .systemRed))
        case .crossSell:
            if let target = page.crossSell(lobeHub: AISource.current == .lobehub) { cell.show(PaywallCards.crossSell(target) { [weak self] in self?.onCrossSell() }) }
        case .footer:
            cell.show(bar.details)
        }
    }

    private func purchaseOptions() -> UIView {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        var groups: [UIView] = []
        if !subscriptions.isEmpty {
            groups.append(planGroup(title: String(localized: "Subscribe"), note: String(localized: "Renews automatically · cancel anytime"), plans: subscriptions, stacked: stacked))
        }
        if !buyouts.isEmpty {
            groups.append(planGroup(title: String(localized: "Buy once"), note: String(localized: "No renewal"), plans: buyouts, stacked: stacked))
        }
        return PaywallViews.stack(groups, spacing: Spacing.xl)
    }

    private func planGroup(title: String, note: String, plans: [ProPlan], stacked: Bool) -> UIView {
        let rows = plans.map { option in
            let row = PlanRow(plan: option, product: products[option.productId], isSelected: chosenPlan == option, stacked: stacked)
            row.accessibilityIdentifier = "paywall-\(option)"
            row.addAction(UIAction { [weak self] _ in
                self?.plan = option
                self?.setNeedsUpdateProperties()
            }, for: .primaryActionTriggered)
            return row
        }
        let card = groupedCard(rows) { [chosenPlan] in chosenPlan == plans[$0] || chosenPlan == plans[$0 - 1] }
        return PaywallViews.stack([groupHeader(title: title, note: note, stacked: stacked), card], spacing: Spacing.s)
    }

    private func groupHeader(title: String, note: String, stacked: Bool) -> UIView {
        let heading = PaywallViews.label(title, style: .footnote, weight: .semibold, color: .secondaryLabel)
        heading.accessibilityTraits = .header
        heading.setContentHuggingPriority(.required, for: .horizontal)
        heading.setContentCompressionResistancePriority(.required, for: .horizontal)
        let detail = PaywallViews.label(note, style: .caption1, color: .secondaryLabel)
        detail.textAlignment = stacked ? .natural : .right
        let header = PaywallViews.stack([heading, detail], axis: stacked ? .vertical : .horizontal, spacing: stacked ? 2 : Spacing.s)
        header.alignment = stacked ? .leading : .firstBaseline
        header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: Spacing.xs, bottom: 0, trailing: Spacing.xs)
        return header
    }

    private func groupedCard(_ items: [UIView], hidesSeparator: (Int) -> Bool = { _ in false }) -> UIView {
        var rows: [UIView] = []
        for (index, item) in items.enumerated() {
            if index > 0 {
                let separator = UIView()
                separator.backgroundColor = UIColor.kin.withAlphaComponent(0.14)
                separator.heightAnchor.constraint(equalToConstant: 1 / max(traitCollection.displayScale, 1)).isActive = true
                separator.alpha = hidesSeparator(index) ? 0 : 1
                let inset = PaywallViews.stack([separator])
                inset.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l)
                rows.append(inset)
            }
            rows.append(item)
        }
        let card = PaywallViews.stack(rows, spacing: 0)
        card.backgroundColor = .cardBackground
        card.layer.cornerRadius = Spacing.radius
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor.kin.withAlphaComponent(0.16).resolvedColor(with: traitCollection).cgColor
        return card
    }

    private func choice(_ view: ChoiceStub, in cell: PaywallCell, identifier: String, action: @escaping @MainActor () -> Void) {
        cell.show(view)
        view.accessibilityIdentifier = identifier
        view.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
    }

    private func manageSubscription() {
        guard let scene = view.window?.windowScene else { return }
        Task {
            do { try await AppStore.showManageSubscriptions(in: scene) }
            catch { state.notice = PaywallNotice(text: NetworkFailure.message(error), isError: true) }
        }
    }

    private func refreshLedgers() {
        do { ledgers = try AppServices.store.ownedActiveLedgers(); ledgerError = nil }
        catch { ledgerError = NetworkFailure.message(error) }
    }

    private func ledgerRow(_ ledger: Ledger) -> UIView {
        let cover = UIImageView(image: UIImage(named: "cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name)))
        cover.contentMode = .scaleAspectFit
        cover.widthAnchor.constraint(equalToConstant: 32).isActive = true
        cover.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let name = PaywallViews.label(ledger.name, weight: .medium)
        let labels = PaywallViews.stack([name], spacing: 2)
        if ledger.isTrip, let range = DayFormat.range(ledger.startsOn, ledger.endsOn) { labels.addArrangedSubview(PaywallViews.label(range, style: .footnote, color: .secondaryLabel)) }
        labels.arrangedSubviews.forEach { $0.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let done = UIButton.capsule(.neutral)
        done.configuration?.title = String(localized: "Mark done")
        done.accessibilityLabel = String(localized: "Mark \(ledger.name) as done")
        done.setContentHuggingPriority(.required, for: .horizontal)
        done.setContentCompressionResistancePriority(.required, for: .horizontal)
        done.addAction(UIAction { [weak self] _ in self?.markDone(ledger) }, for: .primaryActionTriggered)
        let row = PaywallViews.stack([cover, labels, done], axis: .horizontal, spacing: Spacing.m)
        row.alignment = .center
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.m, leading: Spacing.l, bottom: Spacing.m, trailing: Spacing.l)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        return row
    }

    private func markDone(_ ledger: Ledger) {
        let alert = UIAlertController(title: String(localized: "Mark Ledger as Done"),
                                      message: String(localized: "Existing records stay available for viewing and analysis. Reopen it to add or change anything."), preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Mark “\(ledger.name)” as Done"), style: .default) { [weak self] _ in
            guard let self else { return }
            do { try AppServices.store.archiveLedger(id: ledger.id); onLedgerDone() }
            catch { ledgerError = NetworkFailure.message(error); setNeedsUpdateProperties() }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = view
        present(alert, animated: true)
    }
    private var shownNotice: PaywallNotice? {
        if let notice = state.notice { return notice }
        if let message = model.message { return PaywallNotice(text: message, isError: true) }
        return productsFailed ? PaywallNotice(text: String(localized: "Can't reach the App Store right now."), isError: true) : nil
    }

    private var product: Product? {
        switch page {
        case .pro: products[chosenPlan.productId]
        case .points: products[pack.productId]
        }
    }

    private var buttonTitle: String {
        let subscribing = page == .pro && BillingModel.productIds.contains(chosenPlan.productId)
        if !isSignedIn && product?.id != BillingModel.localProductId {
            return subscribing ? String(localized: "Sign In and Subscribe") : String(localized: "Sign In and Buy")
        }
        let price = product?.displayPrice
        switch (page, chosenPlan, price) {
        case (.points, _, let price?): return String(localized: "Buy \(pack.points) Points · \(price)")
        case (.points, _, nil): return String(localized: "Buy")
        case (.pro, .yearly, let price?): return String(localized: "Subscribe Yearly · \(price)")
        case (.pro, .yearly, nil): return String(localized: "Subscribe Yearly")
        case (.pro, .monthly, let price?): return String(localized: "Subscribe Monthly · \(price)")
        case (.pro, .monthly, nil): return String(localized: "Subscribe Monthly")
        case (.pro, .weekly, let price?): return String(localized: "Subscribe Weekly · \(price)")
        case (.pro, .weekly, nil): return String(localized: "Subscribe Weekly")
        case (.pro, .local, let price?): return String(localized: "Buy Local Pro · \(price)")
        case (.pro, .local, nil): return String(localized: "Buy Local Pro")
        case (.pro, .lifetime, let price?): return String(localized: "Buy Pro + AI Gift · \(price)")
        case (.pro, .lifetime, nil): return String(localized: "Buy Pro + AI Gift")
        }
    }

    private var terms: String? {
        guard page == .pro, let price = product?.displayPrice else { return nil }
        switch chosenPlan {
        case .yearly:
            return String(localized: "\(price) per year, renews automatically. Cancel anytime in Settings › Apple Account › Subscriptions. Renewal is charged within 24 hours before the period ends.")
        case .monthly:
            return String(localized: "\(price) per month, renews automatically. Cancel anytime in Settings › Apple Account › Subscriptions. Renewal is charged within 24 hours before the period ends.")
        case .weekly:
            return String(localized: "\(price) per week, renews automatically. Cancel anytime in Settings › Apple Account › Subscriptions. Renewal is charged within 24 hours before the period ends.")
        case .local:
            return String(localized: "\(price) once. Unlocks local Pro features permanently without a Nyatabi account. No AI points or additional online service quotas. An existing subscription keeps renewing.")
        case .lifetime:
            return String(localized: "\(price) once. Unlocks local Pro features permanently and adds AI points once. No recurring points or additional online service quotas. An existing subscription keeps renewing.")
        }
    }
}

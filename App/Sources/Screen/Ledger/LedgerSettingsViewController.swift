import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

final class LedgerSettingsViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case icon, members, guests, assistant, dates, location, footprint, settlement, rates, privacy }

    enum Item: Hashable {
        case icon, participant(EntityID), memoryNote, memory(String), memberDraft, addMember, note(Section, String), aiPool, groupMemory
        case dateStart, dateEnd, timeZone, toLedger, toTrip, shareLocation, trackDetail, settlement, rate(String), updateRates, lock
    }

    struct Content {
        var ledger: Ledger?
        var participants: [Participant] = []
        var statuses: [EntityID: String] = [:]
        var memories: [EntityID: [AgentMemory]] = [:]
        var me: EntityID?
        var memoriesAvailable = false
        var memoryError: String?
        var dates: (start: Date, end: Date)?
        var timeZone = ""
        var planCount = 0
        var sharing = false
        var isPro = false
        var trackGlobal = TrackPrecision.saver
        var trackChosen: TrackPrecision?
        var settlement = ""
        var foreign: [String] = []
        var rates: [ExchangeRate] = []
        var fetching = false
        var rateMessage: String?
        var locked = false
        var authenticating = false
        var isReadOnly = false
        var isOwner = true
        var offersGroupChat = false
        var aiSignature: [AnyHashable] = []

        var isTrip: Bool { ledger?.isTrip == true }
        var ownerEditable: Bool { !isReadOnly && isOwner }
    }

    let model: LedgerSettingsModel
    let memories: LedgerMemberMemories
    var content = Content()
    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var signatures: [Item: [AnyHashable]] = [:]
    private var captions: [Section: [String?]] = [:]

    var draftName = ""
    var participantError: String?
    var addingDates = false
    var draftStart: Date?
    var draftEnd: Date?
    var lockChanging = false
    var lockError: String?

    lazy var startPicker = datePicker("date-start") { [weak self] in self?.pickStart($0) }
    lazy var endPicker = datePicker("date-end") { [weak self] in self?.pickEnd($0) }
    lazy var startSet = setButton("date-start") { [weak self] in self?.pickStart(Calendar.current.startOfDay(for: .now)) }
    lazy var endSet = setButton("date-end") { [weak self] in
        guard let self else { return }
        pickEnd(content.dates?.start ?? draftStart ?? Calendar.current.startOfDay(for: .now))
    }
    let timeZoneButton = UIButton(configuration: .plain())
    let trackButton = UIButton(configuration: .plain())
    let shareSwitch = UISwitch()
    let lockSwitch = UISwitch()

    init(ledgerId: EntityID) {
        model = LedgerSettingsModel(ledgerId: ledgerId)
        memories = LedgerMemberMemories(ledgerId: ledgerId)
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        setUpControls()
        setUpCollectionView()
        Task { [memories] in await memories.load() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let selected = (collectionView.indexPathsForSelectedItems ?? []).compactMap(dataSource.itemIdentifier(for:))
        guard !selected.isEmpty else { return }
        let clear = { [weak self] in
            guard let self else { return }
            for item in selected {
                if let path = dataSource.indexPath(for: item) { collectionView.deselectItem(at: path, animated: animated) }
            }
        }
        guard animated, let coordinator = transitionCoordinator else { return clear() }
        let scheduled = coordinator.animate(alongsideTransition: { _ in clear() }, completion: { [weak self] context in
            guard context.isCancelled, let self else { return }
            for item in selected {
                if let path = dataSource.indexPath(for: item) { collectionView.selectItem(at: path, animated: false, scrollPosition: []) }
            }
        })
        if !scheduled { clear() }
    }

    override func updateProperties() {
        super.updateProperties()
        content = readContent()
        title = content.isTrip ? String(localized: "Trip Settings") : String(localized: "Ledger Settings")
        updateControls()
        reload()
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            configuration.footerMode = section.flatMap(footer) == nil ? .none : .supplementary
            configuration.itemSeparatorHandler = { [unowned self] indexPath, separator in
                var separator = separator
                if dataSource.itemIdentifier(for: indexPath)?.isMemory == true { separator.topSeparatorVisibility = .hidden }
                let next = IndexPath(item: indexPath.item + 1, section: indexPath.section)
                if next.item < collectionView.numberOfItems(inSection: indexPath.section),
                   dataSource.itemIdentifier(for: next)?.isMemory == true { separator.bottomSeparatorVisibility = .hidden }
                return separator
            }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])

        let plain = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        let button = UICollectionView.CellRegistration<SettingsButtonCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        let date = UICollectionView.CellRegistration<SettingsControlCell, Item> { [unowned self] cell, _, item in configureDate(cell, item) }
        let field = UICollectionView.CellRegistration<SettingsTextFieldCell, Item> { [unowned self] cell, _, _ in configureDraft(cell) }
        let rate = UICollectionView.CellRegistration<SettingsRateCell, Item> { [unowned self] cell, _, item in
            guard case .rate(let currency) = item else { return }
            configureRate(cell, currency)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            switch item {
            case .addMember, .toLedger, .toTrip, .updateRates: view.dequeueConfiguredReusableCell(using: button, for: indexPath, item: item)
            case .memberDraft: view.dequeueConfiguredReusableCell(using: field, for: indexPath, item: item)
            case .dateStart, .dateEnd: view.dequeueConfiguredReusableCell(using: date, for: indexPath, item: item)
            case .rate: view.dequeueConfiguredReusableCell(using: rate, for: indexPath, item: item)
            default: view.dequeueConfiguredReusableCell(using: plain, for: indexPath, item: item)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] view, kind, indexPath in
            configureCaption(view, kind: kind, indexPath: indexPath)
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [unowned self] view, kind, indexPath in
            configureCaption(view, kind: kind, indexPath: indexPath)
        }
        dataSource.supplementaryViewProvider = { view, kind, indexPath in
            view.dequeueConfiguredReusableSupplementary(using: kind == UICollectionView.elementKindSectionHeader ? header : footer, for: indexPath)
        }
    }

    private func readContent() -> Content {
        let snapshot = model.snapshot
        let recorder = FootprintRecorder.shared
        var content = Content()
        content.ledger = snapshot.ledger
        content.participants = snapshot.participants
        for guest in snapshot.participants where guest.isGuest {
            let net = snapshot.balances.first { $0.participantId == guest.id }?.net
            let status = !snapshot.missingRates.isEmpty ? String(localized: "Exchange rate missing") : net.map { money in
                money.minor == 0 ? String(localized: "Settled up") : money.minor > 0 ? String(localized: "Owed \(Money(minor: abs(money.minor), currency: money.currency).formatted)") : String(localized: "Owes \(Money(minor: abs(money.minor), currency: money.currency).formatted)")
            } ?? String(localized: "Settled up")
            content.statuses[guest.id] = String(localized: "In \(snapshot.guestExpenseCounts[guest.id, default: 0]) expenses · \(status)")
        }
        content.memoriesAvailable = memories.isAvailable
        content.memories = memories.byParticipant
        content.me = memories.me
        content.memoryError = memories.error
        content.dates = model.dates
        content.timeZone = model.timeZone
        content.planCount = snapshot.planCount
        content.sharing = CompanionLocations.shared.isSharing(model.ledgerId)
        content.isPro = BillingModel.shared.isPro
        content.trackGlobal = recorder.settings.tripDefault
        content.trackChosen = recorder.settings.trips[model.ledgerId]
        content.settlement = model.settlement
        content.foreign = model.foreignCurrencies
        content.rates = snapshot.rates
        content.fetching = model.fetching
        content.rateMessage = model.message
        content.locked = LedgerAccess.shared.protectedIds.contains(model.ledgerId)
        content.authenticating = LedgerAccess.shared.authenticating
        content.isReadOnly = snapshot.isReadOnly
        content.isOwner = snapshot.isOwner
        content.offersGroupChat = snapshot.offersGroupChat
        content.aiSignature = [AIPreference.shared.isEnabled, AISource.current, AccountModel.shared.isSignedIn]
        return content
    }

    private func reload() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.icon])
        snapshot.appendItems([.icon])
        snapshot.appendSections([.members])
        snapshot.appendItems(participantItems(content.participants.filter { !$0.isGuest }))
        snapshot.appendItems([.memberDraft, .addMember] + Array(Set([participantError, content.memoryError].compactMap(\.self))).sorted().map { .note(.members, $0) })
        let guests = content.participants.filter(\.isGuest)
        if !guests.isEmpty {
            snapshot.appendSections([.guests])
            snapshot.appendItems(participantItems(guests))
        }
        if content.offersGroupChat, !DeveloperMode.isSandbox {
            snapshot.appendSections([.assistant])
            snapshot.appendItems((AccountModel.shared.isSignedIn ? [.aiPool] : []) + [.groupMemory])
        }
        snapshot.appendSections([.dates])
        snapshot.appendItems(content.dates != nil ? [.dateStart, .dateEnd, .timeZone, .toLedger] : addingDates ? [.dateStart, .dateEnd] : [.toTrip])
        if content.isTrip {
            snapshot.appendSections([.location])
            snapshot.appendItems([.shareLocation])
            if content.isPro {
                snapshot.appendSections([.footprint])
                snapshot.appendItems([.trackDetail])
            }
        }
        snapshot.appendSections([.settlement, .rates, .privacy])
        snapshot.appendItems([.settlement], toSection: .settlement)
        snapshot.appendItems(content.foreign.map(Item.rate) + [.updateRates], toSection: .rates)
        snapshot.appendItems([.lock] + (lockError.map { [.note(.privacy, $0)] } ?? []), toSection: .privacy)

        let next = Dictionary(uniqueKeysWithValues: snapshot.itemIdentifiers.map { ($0, signature($0)) })
        let shown = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { shown.contains($0) && signatures[$0] != next[$0] })
        signatures = next
        let animated = !shown.isEmpty
        dataSource.apply(snapshot, animatingDifferences: animated) { [weak self] in self?.refreshCaptions() }
    }

    private func participantItems(_ participants: [Participant]) -> [Item] {
        Self.participantItems(participants, content: content)
    }

    static func participantItems(_ participants: [Participant], content: Content) -> [Item] {
        participants.flatMap { participant -> [Item] in
            guard content.memoriesAvailable, !content.offersGroupChat else { return [.participant(participant.id)] }
            let notes: [Item] = participant.id == content.me ? [.memoryNote] : []
            return [.participant(participant.id)] + notes + (content.memories[participant.id] ?? []).map { .memory($0.id) }
        }
    }

    private func signature(_ item: Item) -> [AnyHashable] {
        let readOnly = content.isReadOnly
        let ownerEditable = content.ownerEditable
        switch item {
        case .icon: return [model.cover, readOnly]
        case .participant(let id): return [content.participants.first { $0.id == id }, content.statuses[id], readOnly]
        case .memory(let id):
            let memory = content.memories.values.joined().first { $0.id == id }
            return [memory?.text, memory.map(MemoryLabels.recorded)]
        case .memberDraft: return [draftName, readOnly]
        case .addMember: return [draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, readOnly]
        case .dateStart: return [content.dates == nil && draftStart == nil, ownerEditable]
        case .dateEnd: return [content.dates == nil && draftEnd == nil, ownerEditable]
        case .settlement: return [content.settlement, ownerEditable]
        case .rate(let currency):
            let rate = content.rates.first { $0.currency == currency }
            return [rate, content.settlement, readOnly]
        case .updateRates: return [content.fetching, content.foreign.isEmpty, readOnly]
        case .memoryNote, .note, .lock, .groupMemory, .aiPool: return []
        case .timeZone, .toLedger, .toTrip: return [ownerEditable]
        case .shareLocation, .trackDetail: return [readOnly]
        }
    }

    func header(_ section: Section) -> String? {
        switch section {
        case .members: content.isTrip ? String(localized: "Companions") : String(localized: "Members")
        case .guests: String(localized: "Guests")
        case .assistant: GroupPeople.agentName
        case .dates: String(localized: "Dates")
        case .location: String(localized: "Location")
        case .footprint: String(localized: "Footprint")
        case .rates: String(localized: "Exchange Rates")
        case .privacy: String(localized: "Privacy")
        case .icon, .settlement: nil
        }
    }

    func footer(_ section: Section) -> String? {
        switch section {
        case .icon: nil
        case .members: content.memoriesAvailable && !content.offersGroupChat ? String(localized: "Companions' food restrictions, allergies, or health mentioned in chat are saved here. All members can see them, and any member can delete them.") : nil
        case .guests: String(localized: "Guests only share the expenses they're selected for. Make one a companion and new expenses include them by default; recorded ones don't change.")
        case .assistant: GroupAgentSetting.footer(enabled: AIPreference.shared.isEnabled, source: AISource.current, signedIn: AccountModel.shared.isSignedIn)
        case .dates: content.dates == nil ? String(localized: "With dates, Home and the ledger show plans day by day.") : String(localized: "The time zone sets the local time for plans.")
        case .location: String(localized: "During the trip, companions see your last location on the map and can ask your iPhone for a fresh one. When off, they only see the cities you check in to.")
        case .footprint: String(localized: "Today's choice in the map menu comes first, then this trip, then Settings › Footprint. Only affects this iPhone.")
        case .settlement: content.isOwner ? String(localized: "Balances are converted to this currency. Changing it clears existing exchange rates.") : String(localized: "Only the owner can change the dates and settlement currency.")
        case .rates: content.rateMessage ?? String(localized: "Rates don't update automatically. Tap Update Rates to fetch them once from the European Central Bank; you can still edit them afterward.")
        case .privacy: String(localized: "Protects access on this device. The ledger locks when Nyatabi goes into the background. Your companions' devices keep their own settings.")
        }
    }

    private func configureCaption(_ view: UICollectionViewListCell, kind: String, indexPath: IndexPath) {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
        var configuration: UIListContentConfiguration = kind == UICollectionView.elementKindSectionHeader ? .header() : .footer()
        configuration.text = kind == UICollectionView.elementKindSectionHeader ? header(section) : footer(section)
        view.contentConfiguration = configuration
    }

    private func refreshCaptions() {
        let next = Dictionary(uniqueKeysWithValues: dataSource.snapshot().sectionIdentifiers.map { ($0, [header($0), footer($0)]) })
        guard next != captions else { return }
        let first = captions.isEmpty
        captions = next
        guard !first else { return }
        for kind in [UICollectionView.elementKindSectionHeader, UICollectionView.elementKindSectionFooter] {
            for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                guard let view = collectionView.supplementaryView(forElementKind: kind, at: indexPath) as? UICollectionViewListCell else { continue }
                configureCaption(view, kind: kind, indexPath: indexPath)
            }
        }
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        if item == .groupMemory || item == .aiPool { return true }
        guard !content.isReadOnly else { return false }
        return item == .icon || (item == .settlement && content.isOwner)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        defer {
            if navigationController?.topViewController === self || navigationController == nil {
                collectionView.deselectItem(at: indexPath, animated: true)
            }
        }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .icon: chooseCover()
        case .settlement: chooseSettlement()
        case .groupMemory:
            navigationController?.pushViewController(GroupAgentMemoryViewController(memories: memories, participants: content.participants), animated: true)
        case .aiPool:
            navigationController?.pushViewController(SharedAIPointsViewController(ledgerId: model.ledgerId, participants: content.participants), animated: true)
        default: break
        }
    }
}

extension LedgerSettingsViewController.Item {
    var isMemory: Bool {
        switch self {
        case .memory, .memoryNote: true
        default: false
        }
    }
}

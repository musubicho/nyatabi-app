import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

final class RecentChatsView: UIView {
    enum Mode: Equatable {
        case home
        case ledger(EntityID)
    }

    var onOpen: ((RecentConversation) -> Void)?
    var onShowAll: (() -> Void)?
    var composerFocused = false { didSet { if composerFocused != oldValue { refresh() } } }
    var composerEmpty = true { didSet { if composerEmpty != oldValue { refresh() } } }
    var isAvailable = true { didSet { if isAvailable != oldValue { refresh() } } }
    var accessory: UIView { capsuleRow }

    private let mode: Mode
    private let stack = UIStackView()
    private let capsuleRow = UIStackView()
    private let capsule = UIButton(type: .system)
    private let allButton = UIButton(type: .system)
    private var observation: AnyDatabaseCancellable?
    private var observedSource: ConversationSource?
    private var recents: [RecentConversation] = []

    init(mode: Mode) {
        self.mode = mode
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.spacing = Spacing.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xs),
        ])
        configureCapsules()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: LedgerAccess.changed, object: LedgerAccess.shared)
        if mode != .home { stack.addArrangedSubview(capsuleRow) }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func observe() {
        let source = ConversationSource.local
        guard source != observedSource else { return }
        observedSource = source
        let ledgerId: EntityID? = if case .ledger(let id) = mode { id } else { nil }
        observation = AppServices.store.observeRecentConversations(source: source, ledgerId: ledgerId, limit: 1).start(
            in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }, onChange: { [weak self] in
                self?.recents = $0
                self?.refresh()
            })
    }

    private func configureCapsules() {
        capsuleRow.spacing = Spacing.s
        capsuleRow.alignment = .center
        var configuration = UIButton.Configuration.glass()
        configuration.imagePadding = Spacing.s
        configuration.titleLineBreakMode = .byTruncatingTail
        capsule.configuration = configuration
        capsule.accessibilityIdentifier = "recent-chats-continue"
        capsule.addAction(UIAction { [weak self] _ in
            if let latest = self?.recents.first { self?.onOpen?(latest) }
        }, for: .primaryActionTriggered)
        var all = UIButton.Configuration.glass()
        all.image = MusubiIcon.glyph(for: "clock.arrow.circlepath", side: 12)?
            .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        allButton.configuration = all
        allButton.accessibilityLabel = String(localized: "All Chats")
        allButton.accessibilityIdentifier = "recent-chats-all"
        allButton.isHidden = mode != .home
        allButton.addAction(UIAction { [weak self] _ in self?.onShowAll?() }, for: .primaryActionTriggered)
        capsule.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        capsuleRow.addArrangedSubview(capsule)
        if mode == .home {
            capsule.configuration?.buttonSize = .small
            allButton.configuration?.buttonSize = .small
            capsule.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
        } else {
            capsuleRow.addArrangedSubview(UIView())
        }
        capsuleRow.addArrangedSubview(allButton)
        if mode == .home {
            NSLayoutConstraint.activate([
                allButton.heightAnchor.constraint(equalTo: capsule.heightAnchor),
                allButton.widthAnchor.constraint(equalTo: allButton.heightAnchor),
            ])
        }
    }

    @objc private func refresh() {
        let latestIsFresh = recents.first.map { Date().timeIntervalSince($0.lastMessage.createdAt) < 24 * 60 * 60 } ?? false
        let ids = if case .ledger(let id) = mode { Set([id]) } else { LedgerAccess.shared.protectedIds }
        let showsCapsule = ids.isDisjoint(with: LedgerAccess.shared.lockedIds) && isAvailable && !composerFocused && composerEmpty && (mode == .home ? latestIsFresh : !recents.isEmpty)
        if showsCapsule, let latest = recents.first { updateCapsule(latest) }
        capsuleRow.isHidden = !showsCapsule
        isHidden = mode == .home || !showsCapsule
    }

    private func updateCapsule(_ latest: RecentConversation) {
        var time = AttributedString(latest.time)
        time.font = .appPreferredFont(forTextStyle: .footnote)
        time.foregroundColor = .secondaryLabel
        if mode == .home {
            capsule.configuration?.attributedTitle = time
        } else {
            var title = AttributedString(String(localized: "Continue chat") + "  ")
            title.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
            title.foregroundColor = .label
            capsule.configuration?.attributedTitle = title + time
        }
        capsule.configuration?.image = mode == .home ? latest.icon(side: 20) : MusubiIcon.glyph(for: "bubble.left.and.text.bubble.right", side: 16)?.withTintColor(.accent, renderingMode: .alwaysOriginal)
        capsule.accessibilityLabel = String(localized: "Continue the \(latest.name) chat")
    }

}

extension RecentConversation {
    var scope: ChatScope { ledger.map { .ledger($0) } ?? .home }
    var name: String { ledger?.name ?? String(localized: "Home chat") }

    var preview: String {
        let plain = MarkdownPlain.text(lastMessage.text)
        let line = plain.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if !line.isEmpty { return line }
        if !lastMessage.places.isEmpty { return lastMessage.places.map(\.name).joined(separator: " · ") }
        return switch lastMessage.kind {
        case .proposal: String(localized: "Expense")
        case .expenseChanges: String(localized: "Expense changes")
        case .expenseBackfill: String(localized: "Unrecorded stays")
        case .repayment: String(localized: "Repayment")
        case .booking: String(localized: "Booking")
        case .ledgerProposal: String(localized: "New Trip")
        case .planProposal, .planChanges: String(localized: "Plan")
        case .weatherNotice: String(localized: "Weather")
        case .choice: ChoiceCard.decode(lastMessage.payload)?.question ?? String(localized: "Question")
        case .openScreen, .settingsChange: String(localized: "Settings")
        case .importProposal: String(localized: "Import")
        case .feedback: String(localized: "Report a Problem")
        case .actionProposal: String(localized: "Action")
        case .uiCard: UICardPayload.decode(lastMessage.payload)?.head.title ?? String(localized: "Card")
        case .operationDone: OperationRecord(lastMessage.payload).line
        case .operationProposal: OperationLabels.card(OperationRecord(lastMessage.payload).id, args: OperationRecord(lastMessage.payload).args, isTrip: true).title
        default: String(localized: "Photo")
        }
    }

    var time: String {
        let date = lastMessage.createdAt
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    func icon(side: CGFloat) -> UIImage? {
        guard let ledger, let cover = UIImage(named: "cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name)) else {
            return MusubiIcon.glyph(for: "sparkles", side: side * 0.5)?.withTintColor(.accent, renderingMode: .alwaysOriginal)
        }
        let scale = min(side / cover.size.width, side / cover.size.height)
        let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            cover.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }.withRenderingMode(.alwaysOriginal)
    }
}

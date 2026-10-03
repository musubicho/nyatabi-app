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
    private let card = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let cardRows = UIStackView()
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
        configureCard()
        stack.addArrangedSubview(card)
        if mode != .home { stack.addArrangedSubview(capsuleRow) }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func observe() {
        let source: ConversationSource = AISource.isCloud ? .cloud : .local
        guard source != observedSource else { return }
        observedSource = source
        let ledgerId: EntityID? = if case .ledger(let id) = mode { id } else { nil }
        observation = AppServices.store.observeRecentConversations(source: source, ledgerId: ledgerId, limit: 3).start(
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
        all.image = UIImage(systemName: "clock.arrow.circlepath", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium))?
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

    private func configureCard() {
        card.cornerConfiguration = .capsule(maximumRadius: 24)
        card.accessibilityIdentifier = "recent-chats-card"
        let title = UILabel()
        title.text = String(localized: "Recent chats")
        title.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .semibold)
        title.textColor = .secondaryLabel
        let seeAll = UIButton(type: .system)
        var configuration = UIButton.Configuration.plain()
        configuration.title = String(localized: "See All")
        configuration.contentInsets = .zero
        seeAll.configuration = configuration
        seeAll.accessibilityIdentifier = "recent-chats-see-all"
        seeAll.addAction(UIAction { [weak self] _ in self?.onShowAll?() }, for: .primaryActionTriggered)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        seeAll.setContentHuggingPriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [title, seeAll])
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.m, leading: Spacing.l, bottom: Spacing.xs, trailing: Spacing.l)
        cardRows.axis = .vertical
        let content = UIStackView(arrangedSubviews: [header, cardRows])
        content.axis = .vertical
        content.isLayoutMarginsRelativeArrangement = true
        content.directionalLayoutMargins.bottom = Spacing.s
        content.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: card.contentView.topAnchor),
            content.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor),
        ])
    }

    private func refresh() {
        let latestIsFresh = recents.first.map { Date().timeIntervalSince($0.lastMessage.createdAt) < 24 * 60 * 60 } ?? false
        let showsCard = isAvailable && mode == .home && composerFocused && composerEmpty && !recents.isEmpty
        let showsCapsule = isAvailable && !composerFocused && composerEmpty && (mode == .home ? latestIsFresh : !recents.isEmpty)
        if showsCapsule, let latest = recents.first { updateCapsule(latest) }
        if showsCard { updateRows() }
        card.isHidden = !showsCard
        capsuleRow.isHidden = !showsCapsule
        isHidden = !showsCard && (mode == .home || !showsCapsule)
    }

    private func updateCapsule(_ latest: RecentConversation) {
        var time = AttributedString(latest.time)
        time.font = .preferredFont(forTextStyle: .footnote)
        time.foregroundColor = .secondaryLabel
        if mode == .home {
            capsule.configuration?.attributedTitle = time
        } else {
            var title = AttributedString(String(localized: "Continue chat") + "  ")
            title.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
            title.foregroundColor = .label
            capsule.configuration?.attributedTitle = title + time
        }
        capsule.configuration?.image = mode == .home ? latest.icon(side: 20) : UIImage(systemName: "bubble.left.and.text.bubble.right",
            withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline))?.withTintColor(.accent, renderingMode: .alwaysOriginal)
        capsule.accessibilityLabel = String(localized: "Continue the \(latest.name) chat")
    }

    private func updateRows() {
        cardRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for recent in recents {
            let row = RecentChatRow(recent)
            row.addAction(UIAction { [weak self] _ in self?.onOpen?(recent) }, for: .primaryActionTriggered)
            cardRows.addArrangedSubview(row)
        }
    }
}

private final class RecentChatRow: UIControl {
    init(_ recent: RecentConversation) {
        super.init(frame: .zero)
        let icon = RecentChatIcon(recent, side: 28)
        let name = UILabel()
        name.text = recent.name
        name.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
        let preview = UILabel()
        preview.text = recent.preview
        preview.font = .preferredFont(forTextStyle: .footnote)
        preview.textColor = .secondaryLabel
        let time = UILabel()
        time.text = recent.time
        time.font = .preferredFont(forTextStyle: .caption1)
        time.textColor = .secondaryLabel
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        time.setContentHuggingPriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [name, preview])
        labels.axis = .vertical
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, labels, time])
        row.spacing = Spacing.m
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(recent.name), \(recent.preview), \(recent.time)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? .systemFill : .clear }
    }
}

final class RecentChatIcon: UIImageView {
    init(_ recent: RecentConversation, side: CGFloat) {
        super.init(image: recent.icon(side: side))
        contentMode = .center
        if recent.ledger == nil {
            tintColor = .tintColor
            backgroundColor = .tintColor.withAlphaComponent(0.16)
            layer.cornerRadius = side / 4
            layer.cornerCurve = .continuous
        }
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: side), heightAnchor.constraint(equalToConstant: side)])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension RecentConversation {
    var scope: ChatScope { ledger.map { .ledger($0) } ?? .home }
    var name: String { ledger?.name ?? String(localized: "Home chat") }

    var preview: String {
        let plain = (try? AttributedString(markdown: lastMessage.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? lastMessage.text
        let line = plain.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if !line.isEmpty { return line }
        return switch lastMessage.kind {
        case .proposal: String(localized: "Expense")
        case .repayment: String(localized: "Repayment")
        case .booking: String(localized: "Booking")
        case .ledgerProposal: String(localized: "New Trip")
        case .planProposal, .planChanges: String(localized: "Plan")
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
            return UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.45, weight: .semibold))?
                .withTintColor(.accent, renderingMode: .alwaysOriginal)
        }
        let scale = min(side / cover.size.width, side / cover.size.height)
        let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            cover.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }.withRenderingMode(.alwaysOriginal)
    }
}

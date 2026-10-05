import LedgerDomain
import LedgerPersistence
import UIKit

struct LedgerProposalCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var state: ProposalState
    var proposal: LedgerProposal?
    var myName: String?
    var myAvatar: String?
    var created: Ledger?
    var onAccept: @MainActor () -> Void
    var onRevise: @MainActor () -> Void
    var onOpen: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { LedgerProposalCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> LedgerProposalCardConfiguration { self }
}

final class LedgerProposalCardContentView: ChatCardContentView<LedgerProposalCardConfiguration> {
    private let body = UIStackView()
    private let compactSlot = UIStackView()
    private let cover = UIImageView()
    private let caption = UILabel()
    private let name = StreamingLabel(.title3, weight: .bold)
    private let meta = StreamingLabel(.footnote, color: .secondaryLabel)
    private let note = StreamingLabel(.subheadline, color: .secondaryLabel)
    private let noteBubble = UIView()
    private let zone = UILabel()
    private let zoneRow = UIStackView()
    private let membersSlot = UIStackView()
    private let staysSlot = UIStackView()
    private let footerSlot = UIStackView()
    private var membersKey: [String]?
    private var staysKey: [LedgerProposal.Stay]?
    private var footerKey: String?

    override init(configuration: LedgerProposalCardConfiguration) {
        super.init(configuration: configuration)
        card.layer.borderWidth = 0
        card.layer.cornerRadius = Spacing.radius + 6
        body.axis = .vertical
        body.spacing = Spacing.l
        compactSlot.axis = .vertical
        for slot in [membersSlot, staysSlot, footerSlot] { slot.axis = .vertical }
        footerSlot.spacing = Spacing.m

        caption.font = .preferredFont(.caption1, weight: .semibold)
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = .kin
        name.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: Self.rounded(.title3, weight: .bold))
        let text = UIStackView(arrangedSubviews: [caption, name, meta])
        text.axis = .vertical
        text.spacing = Spacing.xs
        cover.contentMode = .scaleAspectFit
        cover.isAccessibilityElement = false
        cover.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([cover.widthAnchor.constraint(equalToConstant: 72), cover.heightAnchor.constraint(equalToConstant: 72)])
        let head = UIStackView(arrangedSubviews: [cover, text])
        head.spacing = Spacing.m + 2
        head.alignment = .center

        noteBubble.backgroundColor = .pageBackground
        noteBubble.layer.cornerRadius = 12
        noteBubble.layer.cornerCurve = .continuous
        note.translatesAutoresizingMaskIntoConstraints = false
        noteBubble.addSubview(note)
        NSLayoutConstraint.activate([
            note.topAnchor.constraint(equalTo: noteBubble.topAnchor, constant: Spacing.s + 2),
            note.leadingAnchor.constraint(equalTo: noteBubble.leadingAnchor, constant: Spacing.m),
            note.trailingAnchor.constraint(equalTo: noteBubble.trailingAnchor, constant: -Spacing.m),
            note.bottomAnchor.constraint(equalTo: noteBubble.bottomAnchor, constant: -Spacing.s - 2),
        ])

        let clock = UIImageView(image: UIImage(systemName: "clock", withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline)))
        clock.tintColor = .secondaryLabel
        clock.setContentHuggingPriority(.required, for: .horizontal)
        zone.font = .preferredFont(forTextStyle: .subheadline)
        zone.adjustsFontForContentSizeCategory = true
        zone.textColor = .secondaryLabel
        zone.numberOfLines = 0
        zoneRow.addArrangedSubview(clock)
        zoneRow.addArrangedSubview(zone)
        zoneRow.spacing = Spacing.s
        zoneRow.alignment = .center

        for view in [head, noteBubble, membersSlot, zoneRow, staysSlot, footerSlot] { body.addArrangedSubview(view) }
        card.stack.addArrangedSubview(body)
        card.stack.addArrangedSubview(compactSlot)
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    override func updateProperties() {
        super.updateProperties()
        let showsCard = current.proposal != nil && (current.state == .pending || current.state == .drafting)
        card.inset = showsCard ? Spacing.l + 2 : 0
        card.backgroundColor = showsCard ? .cardBackground : .clear
        body.isHidden = !showsCard
        compactSlot.isHidden = showsCard
        if showsCard, let proposal = current.proposal { render(proposal) } else { renderCompact() }
    }

    private func render(_ proposal: LedgerProposal) {
        let drafting = current.state == .drafting
        cover.image = UIImage(named: "cover-" + LedgerCovers.cover(type: proposal.cover ?? "", name: proposal.name))
        caption.text = proposal.isTrip ? String(localized: "New Trip") : String(localized: "New Ledger")
        for label in [name, meta, note] { label.streams = drafting }
        name.setText(proposal.name)
        meta.setText(Self.meta(proposal))
        let noteText = proposal.note ?? ""
        noteBubble.isHidden = noteText.isEmpty
        note.setText(noteText)

        let me = current.myName ?? proposal.myName ?? String(localized: "Me")
        let members = [me, current.myAvatar ?? ""] + proposal.members
        if members != membersKey {
            membersKey = members
            membersSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
            membersSlot.addArrangedSubview(LedgerMembersView(me: me, members: proposal.members, myAvatar: current.myAvatar))
        }

        zone.text = Self.zoneLabel(proposal)
        zoneRow.isHidden = zone.text == nil

        let stays = proposal.stays ?? []
        if stays != staysKey {
            staysKey = stays
            staysSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
            if !stays.isEmpty, let start = proposal.startsOn, let end = proposal.endsOn {
                staysSlot.addArrangedSubview(LedgerStaysBar(stays: stays, startsOn: start, endsOn: end))
            }
        }
        staysSlot.isHidden = staysSlot.arrangedSubviews.isEmpty

        renderFooter(trip: proposal.isTrip)
    }

    private func renderFooter(trip: Bool) {
        let key = "\(current.state)-\(trip)"
        guard key != footerKey else { return }
        footerKey = key
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        footerSlot.isHidden = false
        footerSlot.alpha = current.state == .drafting ? 0 : 1
        footerSlot.isUserInteractionEnabled = current.state != .drafting
        footerSlot.addArrangedSubview(ChatCardParts.divider(inset: 0))
        footerSlot.addArrangedSubview(ChatCardParts.trailing([
            ChatCardParts.button(String(localized: "Change")) { [weak self] in self?.current.onRevise() },
            ChatCardParts.button(trip ? String(localized: "Create Trip") : String(localized: "Create Ledger"), prominent: true) { [weak self] in self?.current.onAccept() },
        ]))
    }

    private func renderCompact() {
        footerKey = nil
        compactSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let compact: UIView
        switch current.state {
        case .accepted:
            let proposal = current.proposal
            let created = current.created
            let detail = ([String(localized: "Created")] + [proposal.map(Self.meta)].compactMap { $0 }).joined(separator: " · ")
            let row = LedgerCreatedRow(cover: LedgerCovers.cover(type: created?.type ?? proposal?.cover ?? "", name: created?.name ?? proposal?.name ?? ""),
                                       name: created?.name ?? proposal?.name ?? "", detail: detail) { [weak self] in self?.current.onOpen() }
            row.isEnabled = created != nil
            compact = row
        case .dismissed:
            let label = UILabel()
            label.text = String(localized: "Replaced by a newer card")
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
            label.numberOfLines = 0
            compact = label
        case .pending, .drafting:
            compact = ChatCardParts.warning(ProposalError.malformed.localizedDescription)
            (compact as? UILabel)?.font = .preferredFont(forTextStyle: .footnote)
        }
        compactSlot.addArrangedSubview(compact)
    }

    private static func rounded(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: UIFontDescriptor.preferredFontDescriptor(withTextStyle: style).pointSize, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 0) } ?? base
    }

    static func meta(_ proposal: LedgerProposal) -> String {
        let currency = proposal.settlementCurrency.map { $0 == proposal.currency ? proposal.currency : String(localized: "Record in \(proposal.currency) · settle in \($0)") } ?? proposal.currency
        return [String(localized: "\(proposal.members.count + 1) people"), DayFormat.range(proposal.startsOn, proposal.endsOn), currency].compactMap { $0 }.joined(separator: " · ")
    }

    static func zoneLabel(_ proposal: LedgerProposal, here: TimeZone = .current) -> String? {
        guard let id = proposal.timeZone, let zone = TimeZone(identifier: id), let day = LocalClock.instant(proposal.startsOn, "12:00", id) else { return nil }
        let difference = zone.secondsFromGMT(for: day) - here.secondsFromGMT(for: day)
        guard difference != 0 else { return nil }
        let hours = Double(abs(difference)) / 3600
        let amount = hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours)
        let name = zone.localizedName(for: .generic, locale: .current) ?? id
        return difference > 0 ? String(localized: "\(name), \(amount) h ahead of here") : String(localized: "\(name), \(amount) h behind here")
    }
}

import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

// A propose_import card: the ledger the file's rows will make, drawn like that ledger's own hero (dates, total, the
// category strip), then what to check before Import. Every row is one tap away on the preview page.
struct ImportProposalCardConfiguration: UIContentConfiguration {
    struct Summary {
        var preview: ImportPreview
        // The new ledger's name, or the existing ledger the rows go into.
        var ledgerName: String
        var isNew: Bool
        var isTrip: Bool
        var people: Int
        // Rates the total was converted at that the ledger doesn't have yet (fetched for the card; Import saves them).
        var fetchedRates: [String]
        // The ledger's own dates when it has them (a trip); otherwise the hero spans the rows.
        var startsOn: String? = nil
        var endsOn: String? = nil
    }

    var summary: Result<Summary, Error>
    var state: ProposalState
    var readOnly = false
    var importing: Bool
    var onImport: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void
    var onShowRows: @MainActor () -> Void
    var onOpen: (@MainActor () -> Void)?

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ImportProposalCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ImportProposalCardConfiguration { self }
}

final class ImportProposalCardContentView: ChatCardContentView<ImportProposalCardConfiguration> {
    private let bodySlot = UIStackView()
    private let footerSlot = UIStackView()

    override init(configuration: ImportProposalCardConfiguration) {
        super.init(configuration: configuration)
        bodySlot.axis = .vertical
        bodySlot.spacing = Spacing.m
        footerSlot.axis = .vertical
        footerSlot.spacing = Spacing.s
        for view in [bodySlot, footerSlot] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.importing
        bodySlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch current.summary {
        case .success(let summary): render(summary)
        case .failure(let error):
            bodySlot.addArrangedSubview(ChatCardParts.header(String(localized: "Import"), symbol: "tablecells"))
            bodySlot.addArrangedSubview(ChatCardParts.warning((error as? LocalizedError)?.errorDescription ?? NetworkFailure.message(error)))
        }
        renderFooter()
    }

    private func render(_ summary: ImportProposalCardConfiguration.Summary) {
        let caption: String = switch (current.state, summary.isNew) {
        case (.accepted, true): summary.isTrip ? String(localized: "Import created this trip") : String(localized: "Import created this ledger")
        case (_, true): summary.isTrip ? String(localized: "Import creates this trip") : String(localized: "Import creates this ledger")
        case (.accepted, false): String(localized: "Imported into this ledger")
        case (_, false): String(localized: "Import adds to this ledger")
        }
        bodySlot.addArrangedSubview(Self.caption(caption))
        bodySlot.addArrangedSubview(ImportHeroView(summary: summary))
        let checks = UIStackView(arrangedSubviews: Self.checks(summary).map { Self.check($0) })
        checks.axis = .vertical
        checks.spacing = Spacing.s
        bodySlot.addArrangedSubview(checks)
    }

    private struct Check {
        var symbol: String
        var color: UIColor
        var title: String
        var detail: String?
    }

    private static func checks(_ summary: ImportProposalCardConfiguration.Summary) -> [Check] {
        let preview = summary.preview
        var checks: [Check] = []
        let expenses = preview.rows.count, plans = preview.plans.count
        if expenses > 0 || plans > 0 {
            let title = switch (expenses, plans) {
            case (_, 0): String(localized: "\(expenses) expenses, paid and split as in the file")
            case (0, _): String(localized: "\(plans) plans for the itinerary")
            default: String(localized: "\(expenses) expenses and \(plans) plans, split as in the file")
            }
            // Who the file leaves owed the most: the line people check an AA sheet by.
            let creditor = (preview.people ?? []).filter { $0.net.minor > 0 }.max { $0.net.minor < $1.net.minor }
            let detail = summary.people > 1 ? creditor.map { String(localized: "\($0.name) gets back ≈ \($0.net.formatted)") } : nil
            checks.append(Check(symbol: "checkmark.circle.fill", color: .matcha, title: title, detail: detail))
        }
        if !preview.skipped.isEmpty {
            // Rows skipped for the same reason (every total row of a sheet) are told once, with their count.
            var reasons: [(reason: String, count: Int)] = []
            for skipped in preview.skipped {
                let reason = skipped.reason.trimmingCharacters(in: .whitespacesAndNewlines)
                if let index = reasons.firstIndex(where: { $0.reason == reason }) { reasons[index].count += 1 } else { reasons.append((reason, 1)) }
            }
            let detail = reasons.prefix(2).map { $0.count > 1 ? "\($0.reason) ×\($0.count)" : $0.reason }.joined(separator: " · ")
            checks.append(Check(symbol: "exclamationmark.triangle.fill", color: .systemOrange,
                                title: String(localized: "\(preview.skipped.count) rows skipped"), detail: detail.isEmpty ? nil : detail))
        }
        if !preview.missingRates.isEmpty {
            checks.append(Check(symbol: "arrow.left.arrow.right", color: .systemOrange,
                                title: String(localized: "No \(preview.missingRates.joined(separator: ", ")) rate yet"),
                                detail: String(localized: "Import fetches it, or asks you for it")))
        } else if !summary.fetchedRates.isEmpty {
            checks.append(Check(symbol: "arrow.left.arrow.right", color: .secondaryLabel,
                                title: String(localized: "Converted at today's \(summary.fetchedRates.joined(separator: ", ")) rates"),
                                detail: String(localized: "Import saves them to the ledger")))
        }
        return checks
    }

    private static func caption(_ text: String) -> UIView {
        let side = UIFont.appPreferredFont(forTextStyle: .footnote).pointSize + 2
        let icon = UIImageView(image: MusubiIcon.uiImage(for: "tablecells", side: side))
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: side), icon.heightAnchor.constraint(equalToConstant: side)])
        let label = label(text, style: .footnote, color: .secondaryLabel)
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.spacing = Spacing.xs + 2
        row.alignment = .center
        return row
    }

    private static func check(_ check: Check) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: check.symbol))
        icon.tintColor = check.color
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
        icon.contentMode = .top
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let text = UIStackView(arrangedSubviews: [label(check.title, style: .subheadline)] + (check.detail.map { [label($0, style: .footnote, color: .secondaryLabel)] } ?? []))
        text.axis = .vertical
        text.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, text])
        row.spacing = Spacing.s
        row.alignment = .firstBaseline
        return row
    }

    fileprivate static func label(_ text: String, style: UIFont.TextStyle, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.font = .appPreferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textColor = color
        label.text = text
        return label
    }

    private func renderFooter() {
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let valid = (try? current.summary.get()) != nil
        let rows = UIButton.capsule(.neutral)
        rows.configuration?.title = String(localized: "Show All Rows")
        rows.accessibilityIdentifier = "import-rows"
        rows.addAction(UIAction { [weak self] _ in self?.current.onShowRows() }, for: .primaryActionTriggered)
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            Self.split(valid ? rows : nil, ChatCardParts.note(String(localized: "Read-only")))
        case .pending, .drafting:
            Self.split(valid ? rows : nil, ChatCardParts.trailing(
                [ChatCardParts.button(String(localized: "Not Now")) { [weak self] in self?.current.onDismiss() }]
                    + (valid ? [ChatCardParts.button(String(localized: "Import"), prominent: true, identifier: "import-accept") { [weak self] in self?.current.onImport() }] : [])
            ))
        case .accepted:
            accepted(rows: valid ? rows : nil)
        case .dismissed:
            ChatCardParts.note(String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.importing { Self.disableButtons(in: footer) }
        footerSlot.addArrangedSubview(footer)
    }

    private static func split(_ leading: UIView?, _ trailing: UIView) -> UIView {
        guard let leading else { return trailing }
        let row = UIStackView(arrangedSubviews: [leading, trailing])
        row.alignment = .center
        row.spacing = Spacing.s
        leading.setContentHuggingPriority(.required, for: .horizontal)
        return row
    }

    private static func disableButtons(in view: UIView) {
        for subview in view.subviews {
            if let button = subview as? UIButton { button.isEnabled = false } else { disableButtons(in: subview) }
        }
    }

    private func accepted(rows: UIButton?) -> UIView {
        let open = current.onOpen.map { open in ChatCardParts.button(String(localized: "Open Ledger"), identifier: "import-open") { open() } }
        let actions = [rows, open].compactMap { $0 }
        let done = ChatCardParts.done(String(localized: "Imported"))
        guard !actions.isEmpty else { return done }
        let stack = UIStackView(arrangedSubviews: [done, ChatCardParts.trailing(actions)])
        stack.axis = .vertical
        stack.spacing = Spacing.s
        return stack
    }
}

// The ledger as Import will leave it, in the trip hero's terms: when, what it's called, who, how much, and on what.
private final class ImportHeroView: UIView {
    private let strip: UIHostingController<ShareStrip>?

    init(summary: ImportProposalCardConfiguration.Summary) {
        let preview = summary.preview
        let shares = HomeRow.shares(preview.categories.map { ($0.category, $0.amount) })
        strip = shares.isEmpty ? nil : UIHostingController(rootView: ShareStrip(shares: shares))
        super.init(frame: .zero)
        backgroundColor = .pageBackground
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous

        let (first, last) = summary.startsOn != nil && summary.endsOn != nil ? (summary.startsOn, summary.endsOn) : (preview.firstDay, preview.lastDay)
        let days = first.flatMap { first in last.flatMap { LocalClock.days(from: first, to: $0) } }.map { $0 + 1 } ?? preview.days
        var lines: [UIView] = []
        if let range = DayFormat.range(first, last) {
            let when = UILabel()
            when.text = days > 1 ? String(localized: "\(range) · \(days) days") : range
            // The trip hero's caption: Hiragino Mincho, heavy, in the accent.
            let mincho = UIFont(name: "Hiragino Mincho ProN", size: 13) ?? .systemFont(ofSize: 13, weight: .heavy)
            when.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: UIFont(
                descriptor: mincho.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.heavy]]), size: 13))
            when.adjustsFontForContentSizeCategory = true
            when.textColor = .accent
            lines.append(when)
        }
        let name = ImportProposalCardContentView.label(summary.ledgerName, style: .title2)
        name.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .title2).pointSize, weight: .bold)
        lines.append(name)
        let who = summary.people > 1 ? String(localized: "\(summary.people) people · settles in \(preview.settlement)") : String(localized: "Settles in \(preview.settlement)")
        lines.append(ImportProposalCardContentView.label(who, style: .footnote, color: .secondaryLabel))

        let amount = UILabel()
        amount.text = preview.total.map { String(localized: "≈ \($0.formatted)") } ?? preview.totals.map(\.formatted).joined(separator: " · ")
        let size: CGFloat = preview.total == nil ? 22 : 34
        let base = UIFont.systemFont(ofSize: size, weight: .semibold)
        let rounded = (base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor).addingAttributes([.featureSettings: [[
            UIFontDescriptor.FeatureKey.type: kNumberSpacingType, UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
        ]]])
        amount.font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: UIFont(descriptor: rounded, size: size))
        amount.adjustsFontForContentSizeCategory = true
        amount.adjustsFontSizeToFitWidth = true
        amount.minimumScaleFactor = 0.6
        amount.numberOfLines = preview.total == nil ? 0 : 1
        let detail = [
            preview.rows.isEmpty ? nil : String(localized: "\(preview.rows.count) expenses"),
            preview.plans.isEmpty ? nil : String(localized: "\(preview.plans.count) plans"),
            preview.total.flatMap { total in days > 1 ? String(localized: "≈ \(Money(minor: total.minor / Int64(days), currency: total.currency).formatted) daily average") : nil },
        ].compactMap { $0 }.joined(separator: " · ")
        let money = UIStackView(arrangedSubviews: [amount, ImportProposalCardContentView.label(detail, style: .footnote, color: .secondaryLabel)])
        money.axis = .vertical
        money.spacing = 2
        lines.append(money)

        let stack = UIStackView(arrangedSubviews: lines)
        stack.axis = .vertical
        stack.spacing = 2
        stack.setCustomSpacing(Spacing.xs, after: lines[0])
        stack.setCustomSpacing(Spacing.m, after: lines[lines.count - 2])
        if let strip {
            strip.view.backgroundColor = .clear
            strip.sizingOptions = .intrinsicContentSize
            stack.addArrangedSubview(strip.view)
            stack.setCustomSpacing(Spacing.m, after: money)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.l - 2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l - 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Spacing.l - 2)),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -(Spacing.l - 2)),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

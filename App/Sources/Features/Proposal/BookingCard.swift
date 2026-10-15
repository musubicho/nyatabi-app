import LedgerDomain
import LedgerPersistence
import UIKit

struct BookingCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var readOnly = false
    var footnote: String?
    var accepting = false
    var state: ProposalState
    var proposal: Result<BookingProposal, Error>
    var payment: Result<ProposalPreview, Error>?
    var myName: String?
    var error: String?
    var onAccept: @MainActor () -> Void
    var onRevise: @MainActor () -> Void
    var onOpen: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { BookingCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> BookingCardConfiguration { self }

    static func title(_ proposal: BookingProposal) -> String {
        let title = proposal.booking.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let plan = proposal.plan?.trimmingCharacters(in: .whitespacesAndNewlines) else { return String(localized: "New plan · \(title)") }
        return plan.lowercased() == title.lowercased() ? title : "\(plan) → \(title)"
    }

    static func detail(_ booking: PlanDraftInput) -> String {
        func day(_ date: String?) -> String? {
            date.map { date in
                let parts = date.split(separator: "-").compactMap { Int($0) }
                return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
            }
        }
        let start = day(booking.startDate)
        let end = day(booking.endDate).flatMap { $0 == start ? nil : $0 }
        let dates = [start, end].compactMap { $0 }.joined(separator: "–")
        let times = [booking.startTime, booking.endTime].compactMap { $0 }.joined(separator: "–")
        let confirmation = booking.confirmation.flatMap { $0.isEmpty ? nil : String(localized: "Confirmation \($0)") }
        return [dates, times.isEmpty ? nil : times, confirmation].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

final class BookingCardContentView: ChatCardContentView<BookingCardConfiguration> {
    private let headerSlot = UIStackView()
    private let rows = UIStackView()
    private let planRow = BookingPlanRowView()
    private let paymentDivider = ChatCardParts.divider(inset: 44)
    private let paymentRow = BookingPaymentRowView()
    private let paymentWarningSlot = UIStackView()
    private let errorSlot = UIStackView()
    private let footerSlot = UIStackView()
    private var keys: [ObjectIdentifier: String] = [:]

    override init(configuration: BookingCardConfiguration) {
        super.init(configuration: configuration)
        rows.axis = .vertical
        paymentWarningSlot.isLayoutMarginsRelativeArrangement = true
        paymentWarningSlot.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.s, leading: 0, bottom: Spacing.s, trailing: 0)
        for view in [planRow, paymentDivider, paymentRow, paymentWarningSlot] { rows.addArrangedSubview(view) }
        for view in [headerSlot, rows, errorSlot, footerSlot] { card.stack.addArrangedSubview(view) }
        for slot in [headerSlot, paymentWarningSlot, errorSlot, footerSlot] {
            slot.axis = .vertical
            slot.isHidden = true
        }
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    override func updateProperties() {
        super.updateProperties()
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.accepting
        switch current.proposal {
        case .success(let proposal):
            render(proposal)
        case .failure(let error):
            fill(headerSlot, key: "failure-\(NetworkFailure.message(error))") { ChatCardParts.warning(NetworkFailure.message(error)) }
            rows.isHidden = true
            fill(errorSlot, key: nil) { UIView() }
            fill(footerSlot, key: nil) { UIView() }
        }
    }

    private func render(_ proposal: BookingProposal) {
        let streams = current.state == .drafting
        let header = current.payment == nil ? String(localized: "Booking") : String(localized: "Plan + Expense")
        fill(headerSlot, key: header) { ChatCardParts.header(header, symbol: "ticket") }
        rows.isHidden = false
        planRow.streams = streams
        planRow.show(kind: proposal.booking.kind, title: BookingCardConfiguration.title(proposal), detail: BookingCardConfiguration.detail(proposal.booking))
        paymentDivider.isHidden = current.payment == nil
        switch current.payment {
        case .success(let payment):
            paymentRow.isHidden = false
            paymentRow.streams = streams
            paymentRow.show(payment, kind: proposal.booking.kind, myName: current.myName)
            fill(paymentWarningSlot, key: nil) { UIView() }
        case .failure(let error):
            paymentRow.isHidden = true
            fill(paymentWarningSlot, key: NetworkFailure.message(error)) { ChatCardParts.warning(NetworkFailure.message(error)) }
        case nil:
            paymentRow.isHidden = true
            fill(paymentWarningSlot, key: nil) { UIView() }
        }
        let error = current.state == .pending ? current.error : nil
        fill(errorSlot, key: error) {
            let warning = ChatCardParts.warning(error ?? "")
            warning.accessibilityIdentifier = "booking-error"
            return warning
        }
        renderFooter()
    }

    private func renderFooter() {
        let recorded = (try? current.payment?.get()).map { String(localized: "Recorded \($0.total.formatted)") }
        let accepted = [String(localized: "Plan updated"), recorded].compactMap { $0 }.joined(separator: " · ")
        fill(footerSlot, key: "\(current.readOnly)-\(current.state)-\(accepted)-\(current.footnote ?? "")-\(current.accepting)") {
            let row = footer(accepted)
            if current.accepting { ChatCardParts.disableButtons(in: row) }
            return row
        }
    }

    private func footer(_ accepted: String) -> UIView {
        switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            return ChatCardParts.note(current.footnote ?? String(localized: "Read-only"))
        case .pending, .drafting:
            let row = ChatCardParts.trailing([
                ChatCardParts.button(String(localized: "Change"), identifier: "booking-revise") { [weak self] in self?.current.onRevise() },
                ChatCardParts.button(String(localized: "Confirm"), prominent: true, identifier: "booking-accept") { [weak self] in self?.current.onAccept() },
            ])
            if current.state == .drafting { ChatCardParts.reserve(row) }
            return row
        case .accepted:
            let row = ChatCardParts.done(accepted, trailing: ChatCardParts.button(String(localized: "Open"), identifier: "booking-open") { [weak self] in self?.current.onOpen() })
            if let label = (row as? UIStackView)?.arrangedSubviews.first as? UILabel {
                label.font = .appPreferredFont(forTextStyle: .subheadline)
                label.accessibilityIdentifier = "booking-accepted"
            }
            return ChatCardParts.noted(row, current.footnote)
        case .dismissed:
            return ChatCardParts.note(current.footnote ?? String(localized: "Dismissed"))
        }
    }

    private func fill(_ slot: UIStackView, key: String?, _ make: () -> UIView) {
        let id = ObjectIdentifier(slot)
        guard keys[id] != key else { return }
        keys[id] = key
        slot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        slot.isHidden = key == nil
        if key != nil { slot.addArrangedSubview(make()) }
    }
}

final class BookingPlanRowView: UIView {
    var streams = false {
        didSet { title.streams = streams; detail.streams = streams }
    }
    private let tile = IconTileView()
    private let title = StreamingLabel(.body, weight: .medium)
    private let detail = StreamingLabel(.footnote, color: .secondaryLabel)

    override init(frame: CGRect) {
        super.init(frame: frame)
        BookingRowLayout.install(tile: tile, title: title, detail: detail, in: self)
        isAccessibilityElement = true
        accessibilityIdentifier = "booking-plan"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(kind: PlanKind, title value: String, detail text: String) {
        tile.show(plan: kind)
        title.setText(value)
        detail.setText(text)
        detail.isHidden = text.isEmpty
        accessibilityLabel = [value, text].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

final class BookingPaymentRowView: UIView {
    var streams = false {
        didSet { title.streams = streams; detail.streams = streams }
    }
    private let tile = IconTileView()
    private let title = StreamingLabel(.body, weight: .medium)
    private let detail = StreamingLabel(.footnote, color: .secondaryLabel)

    override init(frame: CGRect) {
        super.init(frame: frame)
        BookingRowLayout.install(tile: tile, title: title, detail: detail, in: self)
        title.font = UIFontMetrics(forTextStyle: .body).appScaledFont(for: .monospacedDigitSystemFont(ofSize: AppTypography.baseFont(.body).pointSize, weight: .medium))
        isAccessibilityElement = true
        accessibilityIdentifier = "booking-payment"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ payment: ProposalPreview, kind: PlanKind, myName: String?) {
        tile.show(symbol: CategoryStyle.symbol(for: payment.category), color: CategoryStyle.color(for: payment.category))
        let heading = String(localized: "Prepaid \(payment.total.formatted)")
        let payer = payment.payer == myName ? String(localized: "You paid") : String(localized: "\(payment.payer) paid")
        let split = payment.lines.count == 1 ? payment.lines.first?.shortSplit : String(localized: "\(payment.lines.count) items")
        let text = [payer, split, String(localized: "Linked to this \(PlanStyle.label(for: kind).localizedLowercase)")].compactMap { $0 }.joined(separator: " · ")
        title.setText(heading)
        detail.setText(text)
        accessibilityLabel = "\(heading), \(text)"
    }
}

private enum BookingRowLayout {
    static func install(tile: IconTileView, title: UILabel, detail: UILabel, in view: UIView) {
        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 2
        let row = UIStackView(arrangedSubviews: [tile, text])
        row.alignment = .top
        row.spacing = Spacing.m
        row.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: view.topAnchor, constant: Spacing.s),
            row.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Spacing.s),
        ])
    }
}

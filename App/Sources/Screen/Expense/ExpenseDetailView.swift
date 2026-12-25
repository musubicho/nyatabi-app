import GRDB
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

struct ExpenseDetailView: View {
    var store: LedgerStore = AppServices.store
    var detail: ExpenseDetail?
    var myParticipantId: EntityID?
    var onOpenMap: (EntityID) -> Void = { _ in }

    @State private var searchRequest: PlaceSearchRequest?
    @State private var selectedReceipt: Receipt?
    @State private var placeError: String?
    @State private var cashbackPayment: ExpenseDetail.Payment?
    @State private var reimbursing = false

    var body: some View {
        Group {
            if let detail {
                content(detail)
            } else {
                ContentUnavailableView { Label("This expense was deleted", musubi: "trash", size: 56) }
            }
        }
        // Present from the stable detail root; List sections can be recycled as the sheet opens.
        .fullScreenCover(item: $searchRequest) { request in
            if let detail {
                PlaceResultsSheet(
                    initialHint: request.hint,
                    initialCoordinate: detail.place.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                    ledgerId: detail.expense.ledgerId,
                    startRegion: { await PlaceSearch.destinationRegion(ledgerId: detail.expense.ledgerId, date: detail.expense.occurredAt) },
                    search: { hint in await PlaceSearch.search(hint: hint, ledgerId: detail.expense.ledgerId, occurredAt: detail.expense.occurredAt, expenseId: detail.expense.id) },
                    onSelect: { candidate in
                        searchRequest = nil
                        setPlace(candidate)
                    }
                )
            }
        }
        .sheet(item: $cashbackPayment) { payment in
            if let detail {
                CashbackSheet(store: store, expenseId: detail.expense.id, payment: payment, paid: detail.money(payment.amountMinor), occurredAt: detail.expense.occurredAt)
            }
        }
        .sheet(isPresented: $reimbursing) {
            if let detail, let share = detail.shares.first(where: { $0.participantId == myParticipantId }) {
                ReimbursementSheet(store: store, expenseId: detail.expense.id, merchant: detail.expense.merchant, share: detail.money(share.owedMinor),
                                   reimbursed: detail.reimbursements[share.participantId].map(detail.money), occurredAt: detail.expense.occurredAt)
            }
        }
        .fullScreenCover(item: $selectedReceipt) { receipt in
            ReceiptPreview(receipt: receipt, store: store)
        }
        .alert("Couldn't update the place", isPresented: Binding(get: { placeError != nil }, set: { if !$0 { placeError = nil } })) {
            Button("OK", role: .cancel) { placeError = nil }
        } message: { Text(placeError ?? "") }
    }

    private func setPlace(_ candidate: Candidate?) {
        guard let detail else { return }
        do { try store.setExpensePlace(expenseId: detail.expense.id, candidate: candidate) }
        catch { placeError = NetworkFailure.message(error) }
    }

    private func content(_ detail: ExpenseDetail) -> some View {
        List {
            Group {
            Section {
                header(detail)
                    .listCaptionRow()
            }
            if !detail.isReadOnly {
                LogExpenseSiriTipSection(source: detail.expense.source)
            }
            ExpenseOverwrittenSection(expenseId: detail.expense.id, version: detail.expense.version, store: store)
                .disabled(detail.isReadOnly)
            balancesSection(detail)
            itemsSection(detail)
            ExpenseReceiptSection(expenseId: detail.expense.id, store: store, onSelect: { selectedReceipt = $0 }).id(detail.expense.id)
            ExpensePlaceSection(
                place: detail.place,
                placeQuery: detail.placeQuery,
                isReadOnly: detail.isReadOnly,
                onOpenMap: onOpenMap,
                onSearch: { searchRequest = $0 },
                onRemove: { setPlace(nil) }
            )
            if let note = detail.expense.note, !note.isEmpty {
                Section {
                    Label {
                        Text(note).textSelection(.enabled)
                    } icon: {
                        MusubiIcon(symbol: "text.alignleft", size: 20)
                    }
                    .font(.subheadline)
                }
            }
            Section {
            } footer: {
                Text(detail.expense.source == .agent ? "Recorded by Musubi · \(ExpenseDates.day(detail.expense.createdAt)) \(ExpenseDates.time(detail.expense.createdAt))" : "Recorded manually · \(ExpenseDates.day(detail.expense.createdAt)) \(ExpenseDates.time(detail.expense.createdAt))")
            }
            }
            .listRowBackground(Color.cardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .contentMargins(.top, Spacing.s, for: .scrollContent)
    }

    @ViewBuilder private func balancesSection(_ detail: ExpenseDetail) -> some View {
        if detail.participantCount > 1 {
            Section("Balances") {
                ForEach(detail.payments, id: \.self) { payment in
                    VStack(alignment: .leading, spacing: 0) {
                        PersonRow(name: String(localized: "\(payment.participantName) paid"), initial: payment.participantName, avatar: payment.participantAvatar,
                                  subtitle: payment.method.map(PaymentMethodLabel.name), cardNetwork: payment.cardNetwork, cardLast4: payment.cardLast4, amount: detail.money(payment.amountMinor))
                        cashbackRow(payment, detail, indent: 28 + Spacing.m)
                    }
                }
                ForEach(detail.shares, id: \.self) { share in
                    VStack(alignment: .leading, spacing: 0) {
                        PersonRow(
                            name: share.participantId == myParticipantId ? String(localized: "\(share.participantName) (you)") : share.participantName,
                            initial: share.participantName,
                            avatar: share.participantAvatar,
                            subtitle: String(localized: "Owes · \(shareSubtitle(share, detail))"),
                            amount: detail.money(share.owedMinor)
                        )
                        reimbursementRow(share, detail, indent: 28 + Spacing.m)
                    }
                }
                ForEach(detail.treated, id: \.self) { share in
                    PersonRow(
                        name: share.participantId == myParticipantId ? String(localized: "\(share.participantName) (you)") : share.participantName,
                        initial: share.participantName,
                        avatar: share.participantAvatar,
                        subtitle: String(localized: "Treated"),
                        amount: detail.money(0)
                    )
                }
            }
        } else if let payment = detail.payments.first, let method = payment.method {
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    LabeledContent("Payment Method") {
                        HStack(spacing: Spacing.s) {
                            Text(PaymentMethodLabel.name(method))
                            if method == "card" { CardSummaryText(network: payment.cardNetwork, last4: payment.cardLast4) }
                        }
                    }
                    .frame(minHeight: 44)
                    cashbackRow(payment, detail)
                }
            }
        }
        if detail.participantCount <= 1, let mine = detail.shares.first(where: { $0.participantId == myParticipantId }) {
            Section { reimbursementRow(mine, detail) }
        }
    }

    @ViewBuilder private func itemsSection(_ detail: ExpenseDetail) -> some View {
        if detail.lines.count > 1 || detail.lines.first?.name != detail.expense.merchant {
            Section("Items · \(detail.lines.count)") {
                ForEach(detail.lines) { line in
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack(spacing: Spacing.s) {
                            Text(line.kind == .tax ? String(localized: "Tax (added)") : line.name)
                            Spacer(minLength: Spacing.xs)
                            if line.quantity > 1 { Text("× \(line.quantity)").font(.footnote).foregroundStyle(.secondary) }
                            Text(detail.money(line.amountMinor).formatted).monospacedDigit()
                        }
                        if let day = line.refundedAt {
                            Text("Refunded on \(day.formatted(.dateTime.month().day()))").font(.caption).foregroundStyle(Color.matcha)
                        }
                        if line.kind == .tax, detail.participantCount > 1 {
                            Text("Split by each person's share").font(.caption).foregroundStyle(.secondary)
                        }
                        if detail.participantCount > 1 {
                            ForEach(detail.lineShares.filter { $0.lineId == line.id }, id: \.participantId) { share in
                                HStack {
                                    Text(share.participantName)
                                    Spacer()
                                    Text(detail.money(share.owedMinor).formatted).monospacedDigit()
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func header(_ detail: ExpenseDetail) -> some View {
        let category = detail.expense.category
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                Image(decorative: CategoryStyle.illustration(for: category))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                Text(category?.isEmpty == false ? CategoryPresets.displayName(for: category) ?? "" : String(localized: "Uncategorized"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(detail.expense.merchant)
                .font(.title2.weight(.semibold))
                .padding(.top, Spacing.xs)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(detail.total.formatted)
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let settled = detail.settled(detail.total.minor) {
                    Text("≈ \(settled.formatted)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if let tax = detail.tax {
                Text("Tax included \(tax.formatted)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if let original = detail.expense.original {
                Text("Listed price \(original.formatted)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(occurredLabel(detail.expense))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shareSubtitle(_ share: ExpenseDetail.Share, _ detail: ExpenseDetail) -> String {
        let total = detail.total.minor
        let percent = total > 0 ? (Double(share.owedMinor) / Double(total)).formatted(.percent.precision(.fractionLength(0))) : nil
        let settled = detail.settled(share.owedMinor).map { "≈ \($0.formatted)" }
        return [percent, settled].compactMap { $0 }.joined(separator: " · ")
    }

    private func occurredLabel(_ expense: Expense) -> String {
        let zone = TimeZone(identifier: expense.timeZone) ?? .current
        let label = ExpenseDates.label(expense.occurredAt, expense.endsAt, timeZone: zone)
        guard let name = ExpenseDates.zoneName(zone, at: expense.occurredAt) else { return label }
        return "\(label) · \(name)"
    }

    @ViewBuilder
    private func reimbursementRow(_ share: ExpenseDetail.Share, _ detail: ExpenseDetail, indent: CGFloat = 0) -> some View {
        let reimbursed = detail.reimbursements[share.participantId].map(detail.money)
        let editable = share.participantId == myParticipantId && !detail.isReadOnly
        if reimbursed != nil || editable && share.owedMinor > 0 {
            ReimbursementRow(reimbursed: reimbursed, share: detail.money(share.owedMinor), indent: indent, editable: editable) { reimbursing = true }
        }
    }

    @ViewBuilder
    private func cashbackRow(_ payment: ExpenseDetail.Payment, _ detail: ExpenseDetail, indent: CGFloat = 0) -> some View {
        if payment.method == "card", payment.cashback != nil || !detail.isReadOnly {
            CashbackRow(cashback: payment.cashback, indent: indent) { cashbackPayment = payment }
                .disabled(detail.isReadOnly)
        }
    }
}

private struct PersonRow: View {
    var name: String
    var initial: String
    var avatar: String?
    var subtitle: String?
    var cardNetwork: CardNetwork?
    var cardLast4: String?
    var amount: Money

    var body: some View {
        HStack(spacing: Spacing.m) {
            AvatarView(name: initial, avatar: avatar)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    HStack(spacing: Spacing.xs) {
                        Text(subtitle)
                        if cardNetwork != nil || cardLast4 != nil {
                            Text(verbatim: "·")
                            CardSummaryText(network: cardNetwork, last4: cardLast4)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: Spacing.s)
            Text(amount.formatted).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

final class ExpenseDetailViewController: UIHostingController<ExpenseDetailView> {
    private var observation: AnyDatabaseCancellable?

    let expenseId: EntityID

    init(expenseId: EntityID, myParticipantId: EntityID?) {
        self.expenseId = expenseId
        super.init(rootView: ExpenseDetailView(detail: nil, myParticipantId: myParticipantId))
        navigationItem.largeTitleDisplayMode = .never
        title = String(localized: "Expense Details")
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIAction(title: String(localized: "Edit"), musubi: "pencil") { [weak self] _ in self?.edit() },
            UIAction(title: String(localized: "Delete"), musubi: "trash", attributes: .destructive) { [weak self] _ in self?.confirmDelete() },
        ]))
        rootView.onOpenMap = { [weak self] placeId in self?.openMap(placeId: placeId) }
        let store = AppServices.store
        observation = store.observeExpenseDetail(expenseId: expenseId).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] detail in
            self?.rootView.detail = detail
            self?.navigationItem.rightBarButtonItem?.isEnabled = detail.map { !$0.isReadOnly } ?? false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private var isSheetRoot: Bool { presentingViewController != nil && navigationController?.viewControllers.first === self }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard isSheetRoot else { return }
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    private var ledger: Ledger? {
        guard let ledgerId = rootView.detail?.expense.ledgerId else { return nil }
        return try? AppServices.store.writer.read { try Ledger.fetchOne($0, key: ledgerId.description) }
    }

    private func edit() {
        guard let ledger else { return }
        let id = expenseId
        ExpenseForm.present(from: self, ledger: ledger, expenseId: id) { [weak self] previous in
            guard let self, let previous else { return }
            Toast.show(String(localized: "Changed")) {
                let current = try AppServices.store.editableExpense(id: id)
                try AppServices.store.updateExpense(id: id, previous.draft, expectedVersion: current.version)
            }
        }
    }

    private func confirmDelete() {
        guard let merchant = rootView.detail?.expense.merchant else { return }
        let alert = UIAlertController(title: String(localized: "Delete “\(merchant)”?"), message: String(localized: "Balances will update."), preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            let id = expenseId
            do {
                try AppServices.store.deleteExpense(id: id)
            } catch {
                let failure = UIAlertController(title: String(localized: "Couldn't delete"), message: NetworkFailure.message(error), preferredStyle: .alert)
                failure.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(failure, animated: true)
                return
            }
            if isSheetRoot { dismiss(animated: true) } else { navigationController?.popViewController(animated: true) }
            Toast.show(String(localized: "Deleted “\(merchant)”"), merge: .deletedExpense(merchant)) {
                try AppServices.store.restoreExpense(id: id)
            }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func openMap(placeId: EntityID) {
        guard let ledgerId = rootView.detail?.expense.ledgerId else { return }
        if let ledger = try? AppServices.store.writer.read({ try Ledger.fetchOne($0, key: ledgerId) }), ledger.isTrip {
            let model = JourneyMapModel(ledger: ledger)
            let map = JourneyMapController.make(model: model, placeId: placeId, expenseId: rootView.detail?.expense.id) { [weak self] date, _ in
                let journey = LedgerViewController(ledger: model.ledger)
                journey.journeyTarget = date
                self?.navigationController?.pushViewController(journey, animated: true)
            }
            navigationController?.pushViewController(map, animated: true)
            return
        }
        navigationController?.pushViewController(LedgerMapViewController(ledgerId: ledgerId, initialPlaceId: placeId), animated: true)
    }
}

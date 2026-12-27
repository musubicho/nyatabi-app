import AppDiagnostics
import ImageIO
import LedgerDomain
import LedgerPersistence
import UIKit

final class ShareReceiptController: UIViewController, UITableViewDataSource {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let pages: [Data]
    private let note: String
    private let context: ShareReceiptContext
    private let credentials: ShareCredentials
    private let onDone: () -> Void
    private var task: Task<Void, Never>?
    private var confirmed: ConfirmedReceipt?
    private var rows: [(String, String)] = []
    private var saved = false
    private let action = UIButton(configuration: .prominentGlass())
    private let status = UILabel()

    init(pages: [Data], note: String, context: ShareReceiptContext, credentials: ShareCredentials, onDone: @escaping () -> Void) {
        self.pages = pages
        self.note = note
        self.context = context
        self.credentials = credentials
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Receipt")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        view.tintColor = .accent
        navigationController?.navigationBar.tintColor = .accent
        tableView.backgroundColor = .pageBackground
        tableView.dataSource = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() })
        isModalInPresentation = true
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 0
        status.textAlignment = .center
        action.configuration?.title = String(localized: "Record Expense")
        action.configuration?.baseBackgroundColor = .accent
        action.configuration?.baseForegroundColor = .pageBackground
        action.configuration?.buttonSize = .large
        action.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        action.accessibilityIdentifier = "share-receipt-confirm"
        action.addAction(UIAction { [weak self] _ in self?.act() }, for: .touchUpInside)
        let footer = UIStackView(arrangedSubviews: [status, action])
        footer.axis = .vertical
        footer.spacing = 20
        footer.isLayoutMarginsRelativeArrangement = true
        footer.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 24, trailing: 20)
        footer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footer)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        read()
    }

    private func cancel() {
        task?.cancel()
        dismiss(animated: true)
    }

    private func act() {
        if saved { onDone() }
        else if confirmed != nil { record() }
        else { read() }
    }

    private func read() {
        action.isEnabled = false
        action.configuration?.showsActivityIndicator = true
        status.text = String(localized: "Reading your receipt…")
        task = Task { [weak self] in
            guard let self else { return }
            defer { action.configuration?.showsActivityIndicator = false; action.isEnabled = true; view.setNeedsLayout() }
            do {
                try ShareReceiptReader.requireCurrent(credentials, ledgerId: context.ledger.id.description)
                let images = try pages.map(Self.jpeg)
                let payload = try await ShareReceiptReader.read(pages: images, note: note, context: context)
                try Task.checkCancellation()
                let result = try context.confirmation(payload, at: Date())
                confirmed = result
                try show(result)
                status.text = String(localized: "Record this as an expense?")
                action.configuration?.title = String(localized: "Record Expense")
            } catch is CancellationError { }
            catch {
                await NetworkDiagnostics.shared.record(.init("share.receipt.read"), phase: "failed", error: error)
                status.text = error.localizedDescription
                action.configuration?.title = String(localized: "Try Again")
            }
        }
    }

    private static func dateText(_ draft: ExpenseDraft) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: LocalClock.isDateOnly(draft.occurredAt, in: draft.timeZone) ? .omitted : .shortened)
        style.timeZone = TimeZone(identifier: draft.timeZone) ?? .current
        return draft.occurredAt.formatted(style)
    }

    private func show(_ confirmed: ConfirmedReceipt) throws {
        let draft = try confirmed.draft()
        let people = context.participants + draft.newGuests.map { $0.participant(ledgerId: context.ledger.id, actorId: context.actorId) }
        let names = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0.name) })
        let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(names.keys), actorId: context.actorId)
        rows = [(String(localized: "Save to"), context.ledger.name), (String(localized: "Merchant"), draft.merchant),
                (String(localized: "Total"), Money(minor: draft.totalMinor, currency: draft.currency).formatted),
                (String(localized: "Date"), Self.dateText(draft)),
                (String(localized: "Paid by"), draft.payments.compactMap { names[$0.participantId] }.joined(separator: ", "))]
        if let category = CategoryPresets.displayName(for: draft.category) { rows.append((String(localized: "Category"), category)) }
        rows += draft.lines.map { ($0.kind == .tax ? String(localized: "Tax (added)") : $0.name, Money(minor: $0.amountMinor, currency: draft.currency).formatted) }
        let shares = Dictionary(grouping: aggregate.entries.filter { $0.lineId != nil }, by: \.participantId)
        rows += people.compactMap { person in
            shares[person.id].map { (person.name, Money(minor: -$0.reduce(0) { $0 + $1.amountMinor }, currency: draft.currency).formatted) }
        }
        if let plan = context.plans.first(where: { $0.id == draft.planId }) { rows.append((String(localized: "Plan"), plan.title)) }
        if let note = draft.note, !note.isEmpty { rows.append((String(localized: "Note"), note)) }
        tableView.reloadData()
    }

    private func record() {
        guard var result = confirmed, task?.isCancelled != true else { return }
        action.isEnabled = false
        task = Task {
            defer { action.isEnabled = true; view.setNeedsLayout() }
            do {
                try ShareReceiptReader.requireCurrent(credentials, ledgerId: context.ledger.id.description)
                guard try await completeRate(&result) else { return }
                try Task.checkCancellation()
                try ShareReceiptReader.requireCurrent(credentials, ledgerId: context.ledger.id.description)
                try SharedReceiptInbox.save(result, pages: pages)
                saved = true
                navigationItem.leftBarButtonItem = nil
                status.text = String(localized: "Saved. Your expense will be added automatically next time you open Nyatabi.")
                action.configuration?.title = String(localized: "Done")
            } catch is CancellationError { }
            catch {
                await NetworkDiagnostics.shared.record(.init("share.receipt.save"), phase: "failed", error: error)
                status.text = error.localizedDescription
            }
        }
    }

    private func completeRate(_ receipt: inout ConfirmedReceipt) async throws -> Bool {
        let currency = try receipt.draft().currency
        guard currency != context.ledger.settlementCurrency else { return true }
        if let rate = context.rates.first(where: { $0.currency == currency && $0.rate > 0 }) { receipt.rate = rate; return true }
        let fetched = try? await ExchangeRateFetcher.fetch(settlement: context.ledger.settlementCurrency, currencies: [currency])
        if let value = fetched?.rates[currency] {
            receipt.rate = ExchangeRate(ledgerId: context.ledger.id, base: context.ledger.settlementCurrency, currency: currency, rate: value,
                                        source: .fetched, asOf: fetched?.asOf, updatedAt: Date())
            return true
        }
        try Task.checkCancellation()
        guard let value = await askRate(currency) else { return false }
        receipt.rate = ExchangeRate(ledgerId: context.ledger.id, base: context.ledger.settlementCurrency, currency: currency, rate: value, source: .manual, updatedAt: Date())
        return true
    }

    private func askRate(_ currency: String) async -> Decimal? {
        await withCheckedContinuation { continuation in
            let settlement = context.ledger.settlementCurrency
            let alert = UIAlertController(title: String(localized: "Add the \(currency) exchange rate"),
                                          message: String(localized: "Enter how much \(settlement) equals 1 \(currency)."), preferredStyle: .alert)
            alert.addTextField { $0.keyboardType = .decimalPad }
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in continuation.resume(returning: nil) })
            let save = UIAlertAction(title: String(localized: "Continue"), style: .default) { [weak alert] _ in
                continuation.resume(returning: ExchangeRateFetcher.manualRate(alert?.textFields?.first?.text ?? ""))
            }
            save.isEnabled = false
            alert.textFields?.first?.addAction(UIAction { [weak alert, weak save] _ in
                save?.isEnabled = ExchangeRateFetcher.manualRate(alert?.textFields?.first?.text ?? "") != nil
            }, for: .editingChanged)
            alert.addAction(save)
            present(alert, animated: true)
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "value") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "value")
        var content = cell.defaultContentConfiguration()
        content.text = rows[indexPath.row].0
        content.secondaryText = rows[indexPath.row].1
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.selectionStyle = .none
        cell.backgroundColor = .cardBackground
        return cell
    }

    static func jpeg(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.75) else { throw ShareReceiptError.noDraft("") }
        return jpeg
    }
}

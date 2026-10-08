import Foundation

public struct PlaceHint: Hashable, Sendable, Codable {
    public var name: String
    public var branch: String?
    public var address: String?
    public var phone: String?
    public var area: String?

    public init(name: String, branch: String? = nil, address: String? = nil, phone: String? = nil, area: String? = nil) {
        self.name = name
        self.branch = branch
        self.address = address
        self.phone = phone
        self.area = area
    }
}

public struct ExpenseProposal: Hashable, Sendable, Codable {
    public var receiptId: String?
    public var merchant: String
    public var amount: String
    public var currency: String
    public var payer: String
    public var consumers: [String]?
    public var guests: [String]?
    public var shares: [ExpenseProposalShare]?
    public var treat: ExpenseProposalTreat?
    public var items: [ExpenseProposalItem]?
    public var occurredAt: String?
    public var endsAt: String?
    public var originalAmount: String?
    public var originalCurrency: String?
    public var category: String?
    public var note: String?
    public var place: PlaceHint?
    public var plan: String?
    public var planDate: String?
    public var addedTax: String?
    public var includedTax: String?
    public var paymentMethod: String?
    public var cardNetwork: String?
    public var cardLast4: String?

    enum CodingKeys: String, CodingKey {
        case merchant, amount, currency, payer, consumers, guests, shares, treat, items, category, note, place, plan
        case planDate = "plan_date"
        case addedTax = "added_tax"
        case includedTax = "included_tax"
        case paymentMethod = "payment_method"
        case cardNetwork = "card_network"
        case cardLast4 = "card_last4"
        case receiptId = "receipt_id"
        case occurredAt = "occurred_at"
        case endsAt = "ends_at"
        case originalAmount = "original_amount"
        case originalCurrency = "original_currency"
    }

    public static func decode(_ json: String) throws -> ExpenseProposal {
        do {
            return try JSONDecoder().decode(ExpenseProposal.self, from: Data(json.utf8))
        } catch {
            throw ProposalError.malformed
        }
    }

    public func matchPlan(in plans: [Plan]) -> Plan? {
        guard let plan else { return nil }
        let key = PlanChangeProposal.Change.key(plan)
        let found = plans.filter { $0.deletedAt == nil && PlanChangeProposal.Change.key($0.title) == key && (planDate == nil || $0.startDate == planDate) }
        guard found.count == 1, found[0].startDate != nil, found[0].canceledAt == nil else { return nil }
        return found[0]
    }

    public func draft(ledgerId: EntityID, participants: [Participant], now: Date = Date(), timeZone: TimeZone = .current, partial: Bool = false) throws -> ExpenseDraft {
        var guestNames: [String] = []
        var newGuests: [GuestDraft] = []
        for raw in guests ?? [] {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !guestNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { throw ProposalError.invalidGuests }
            guestNames.append(name)
            if !participants.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                newGuests.append(GuestDraft(name: name))
            }
        }
        let defaults = participants.filter { !$0.isGuest }.map(\.name)
        func resolve(_ name: String) throws -> EntityID {
            let key = name.trimmingCharacters(in: .whitespaces)
            let matches = participants.filter { $0.name.caseInsensitiveCompare(key) == .orderedSame }
            guard matches.count <= 1 else { throw ProposalError.ambiguousMember(key) }
            if let match = matches.first { return match.id }
            if let guest = newGuests.first(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame }) { return guest.id }
            throw ProposalError.unknownMember(key)
        }
        let code = currency.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.count == 3 else { throw ProposalError.invalidCurrency(currency) }
        func minorUnits(_ text: String, in currencyCode: String? = nil) throws -> Int64 {
            guard let money = Money(parsing: text, currency: currencyCode ?? code) else { throw ProposalError.invalidAmount(text) }
            return money.minor
        }
        let minor = try minorUnits(amount)
        let addedMinor = try addedTax.map { try minorUnits($0.trimmingCharacters(in: .whitespaces)) }
        let includedMinor = try includedTax.map { try minorUnits($0.trimmingCharacters(in: .whitespaces)) }
        var includedTaxMinor: Int64?

        let payerId = try resolve(payer)
        func consumerIds(_ names: [String]?) throws -> [EntityID] {
            var ids: [EntityID] = []
            for id in try (names?.isEmpty == false ? names! : defaults).map(resolve) where !ids.contains(id) {
                ids.append(id)
            }
            guard !ids.isEmpty else { throw ProposalError.emptyItems }
            return ids
        }
        func lineConsumers(_ names: [String]?, _ treat: ExpenseProposalTreat?) throws -> [ConsumerDraft] {
            let present = try consumerIds(names)
            guard let treat else { return present.map { ConsumerDraft($0) } }
            guard let consumers = TreatShape.consumers(present: present, by: try resolve(treat.by), treated: try treat.treated?.map(resolve)) else {
                throw ProposalError.invalidTreat
            }
            return consumers
        }
        let lines: [LineDraft]
        var paid = minor
        if let items {
            guard !items.isEmpty else { throw ProposalError.emptyItems }
            var total: Int64 = 0
            var built = try items.map { item in
                let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { throw ProposalError.emptyItemName }
                guard (item.quantity ?? 1) > 0 else { throw ProposalError.invalidQuantity }
                let value = item.amount.trimmingCharacters(in: .whitespaces)
                let isDiscount = value.hasPrefix("-")
                let magnitude = try value.range(of: #"^0+(\.0+)?$"#, options: .regularExpression) != nil ? 0 : minorUnits(isDiscount ? String(value.dropFirst()) : value)
                let itemMinor = isDiscount ? -magnitude : magnitude
                let (sum, overflow) = total.addingReportingOverflow(itemMinor)
                guard !overflow else { throw ProposalError.invalidAmount(amount) }
                total = sum
                return try LineDraft(kind: isDiscount ? .discount : .item, name: name, quantity: item.quantity ?? 1, amountMinor: itemMinor,
                                     consumers: lineConsumers(item.consumers ?? consumers, item.treat ?? treat))
            }
            if partial {
                // The last item may still be writing its amount or consumers, even once the amounts add up.
                built.removeLast()
                paid = built.reduce(0) { $0 + $1.amountMinor }
                guard built.count > 1, paid > 0 else { throw ProposalError.itemTotalMismatch }
            } else {
                guard total + (addedMinor ?? 0) == minor else { throw ProposalError.itemTotalMismatch }
                if let addedMinor, addedMinor > 0 {
                    built.append(LineDraft(kind: .tax, name: "Tax", amountMinor: addedMinor, splitRule: .proportional))
                }
            }
            includedTaxMinor = partial ? nil : includedMinor
            lines = built
        } else if let shares {
            guard treat == nil else { throw ProposalError.invalidTreat }
            guard !shares.isEmpty else { throw ProposalError.emptyItems }
            var seen = Set<EntityID>()
            let exact = try shares.map { share -> ConsumerDraft in
                let id = try resolve(share.member)
                guard seen.insert(id).inserted else { throw ProposalError.shareTotalMismatch }
                return ConsumerDraft(id, exactMinor: try minorUnits(share.amount))
            }
            guard exact.reduce(Int64(0), { $0 + ($1.exactMinor ?? 0) }) == minor else { throw ProposalError.shareTotalMismatch }
            lines = [LineDraft(name: merchant, amountMinor: minor, splitRule: .exact, consumers: exact)]
        } else {
            lines = [try LineDraft(name: merchant, amountMinor: minor, consumers: lineConsumers(consumers, treat))]
        }
        if items == nil, addedMinor != nil || includedMinor != nil {
            includedTaxMinor = (addedMinor ?? 0) + (includedMinor ?? 0)
        }
        let referenced = Set([payerId] + lines.flatMap { $0.consumers.map(\.participantId) })
        for name in guestNames {
            guard referenced.contains(try resolve(name)) else { throw ProposalError.unusedGuest(name) }
        }
        func parseDate(_ raw: String) throws -> Date {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = raw.count > 16 ? "yyyy-MM-dd'T'HH:mm:ss" : raw.count > 10 ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
            guard let date = formatter.date(from: raw) else { throw ProposalError.invalidDate(raw) }
            return date
        }
        let occurred = try occurredAt.map(parseDate) ?? now
        let ends = try endsAt.map(parseDate)
        if let ends, ends < occurred { throw ProposalError.invalidDate(endsAt!) }
        var original: Money?
        if let originalAmount {
            let originalCode = (originalCurrency ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            guard originalCode.count == 3, originalCode != code else { throw ProposalError.invalidCurrency(originalCurrency ?? "") }
            original = Money(minor: try minorUnits(originalAmount, in: originalCode), currency: originalCode)
        }

        return ExpenseDraft(
            ledgerId: ledgerId, merchant: merchant, note: note, category: category,
            occurredAt: occurred, endsAt: ends, timeZone: timeZone.identifier, currency: code, original: original, source: .agent,
            lines: lines,
            payments: [payment(payerId, amountMinor: paid)],
            newGuests: newGuests,
            includedTaxMinor: includedTaxMinor
        )
    }

    private func payment(_ payerId: EntityID, amountMinor: Int64) -> PaymentDraft {
        let network = cardNetwork.flatMap { CardNetwork(rawValue: $0.lowercased()) }
        let last4 = cardLast4.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.count == 4 && $0.allSatisfy { $0.isASCII && $0.isNumber } ? $0 : nil }
        let method = paymentMethod.map { $0.lowercased() }.flatMap { ["cash", "card", "alipay", "wechat"].contains($0) ? $0 : nil }
            ?? (network != nil || last4 != nil ? "card" : nil)
        guard method == "card" else { return PaymentDraft(payerId, amountMinor: amountMinor, method: method) }
        return PaymentDraft(payerId, amountMinor: amountMinor, method: method, cardNetwork: network, cardLast4: last4)
    }
}

public struct ExpenseProposalShare: Hashable, Sendable, Codable {
    public var member: String
    public var amount: String
}

public struct ExpenseProposalTreat: Hashable, Sendable, Codable {
    public var by: String
    public var treated: [String]?

    enum CodingKeys: String, CodingKey {
        case by
        case treated = "for"
    }
}

public struct ExpenseProposalItem: Hashable, Sendable, Codable {
    public var quantity: Int64?
    public var name: String
    public var amount: String
    public var consumers: [String]?
    public var treat: ExpenseProposalTreat?
}

public enum ProposalError: Error, Equatable, Sendable, LocalizedError {
    case malformed
    case unknownMember(String)
    case ambiguousMember(String)
    case invalidGuests
    case unusedGuest(String)
    case invalidAmount(String)
    case invalidCurrency(String)
    case invalidDate(String)
    case emptyItems
    case emptyItemName
    case invalidQuantity
    case itemTotalMismatch
    case shareTotalMismatch
    case invalidTreat
    case samePerson
    case notPending
    case ledgerUnavailable

    public var errorDescription: String? {
        switch self {
        case .malformed: String(localized: "The card couldn't be read", bundle: .module)
        case .unknownMember(let name): String(localized: "No member named “\(name)”", bundle: .module)
        case .ambiguousMember(let name): String(localized: "Several members are named “\(name)”; use different nicknames to tell them apart", bundle: .module)
        case .invalidGuests: String(localized: "Guest names can't be empty or repeated", bundle: .module)
        case .unusedGuest(let name): String(localized: "Guest “\(name)” isn't paying or sharing yet", bundle: .module)
        case .invalidAmount(let amount): String(localized: "Invalid amount: \(amount)", bundle: .module)
        case .invalidCurrency(let code): String(localized: "Invalid currency: \(code)", bundle: .module)
        case .invalidDate(let raw): String(localized: "Invalid time: \(raw)", bundle: .module)
        case .emptyItems: String(localized: "The expense needs at least one item", bundle: .module)
        case .emptyItemName: String(localized: "Item names can't be empty", bundle: .module)
        case .invalidQuantity: String(localized: "Item quantities must be greater than zero", bundle: .module)
        case .itemTotalMismatch: String(localized: "The items don't add up to the expense total", bundle: .module)
        case .shareTotalMismatch: String(localized: "The shares don't add up to the expense total, or a member is listed twice", bundle: .module)
        case .invalidTreat: String(localized: "Whoever treats and whoever is treated must be sharing this expense", bundle: .module)
        case .samePerson: String(localized: "The payer and payee can't be the same person", bundle: .module)
        case .notPending: String(localized: "This card was already handled", bundle: .module)
        case .ledgerUnavailable: String(localized: "The target ledger was deleted or marked done", bundle: .module)
        }
    }
}

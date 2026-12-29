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
    public struct FromPoll: Hashable, Sendable, Codable {
        public var messageId: String
        public var optionId: String

        public init(messageId: String, optionId: String) {
            self.messageId = messageId
            self.optionId = optionId
        }
    }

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
    public var fromPoll: FromPoll?

    enum CodingKeys: String, CodingKey {
        case merchant, amount, currency, payer, consumers, guests, shares, treat, items, category, note, place, plan, fromPoll
        case planDate = "plan_date"
        case addedTax = "added_tax"
        case includedTax = "included_tax"
        case paymentMethod = "payment_method"
        case cardNetwork = "card_network"
        case cardLast4 = "card_last4"
        case occurredAt = "occurred_at"
        case endsAt = "ends_at"
        case originalAmount = "original_amount"
        case originalCurrency = "original_currency"
    }

    // The fields a line typed in chat fills (QuickEntryText); the rest stay empty.
    public init(merchant: String, amount: String, currency: String, payer: String, consumers: [String]?, category: String?) {
        self.merchant = merchant
        self.amount = amount
        self.currency = currency
        self.payer = payer
        self.consumers = consumers
        self.category = category
    }

    public static func decode(_ json: String) throws -> ExpenseProposal {
        do {
            return try JSONDecoder().decode(ExpenseProposal.self, from: Data(json.utf8))
        } catch {
            throw ProposalError.malformed(.expenseJSON)
        }
    }

    public func matchPlan(in plans: [Plan]) -> Plan? {
        guard let plan else { return nil }
        let key = PlanChangeProposal.Change.key(plan)
        let found = plans.filter { $0.deletedAt == nil && PlanChangeProposal.Change.key($0.title) == key && (planDate == nil || $0.startDate == planDate) }
        guard found.count == 1, found[0].startDate != nil, found[0].canceledAt == nil else { return nil }
        return found[0]
    }

    func payment(_ payerId: EntityID, amountMinor: Int64) -> PaymentDraft {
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

public enum ProposalError: Error, Equatable, Sendable, LocalizedError, CustomNSError {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    public enum Reason: Int, Sendable {
        case expenseJSON = 1, repaymentJSON, bookingJSON, planJSON, planChangeJSON
        case ledgerJSON, ledgerName, ledgerTimeZone, ledgerStayDates, ledgerStay, confirmedReceipt
        case receiptConflict, planChangesCard, bookingCard, proposalCard, proposalLedger, proposalTarget
        case receiptProcessed, receiptReadingNotReady, targetCard, ledgerProposalCard, repaymentCard, plansCard
        case groupCardAccepted, groupCardNotPending
        case receiptLedger, draftLedger, inactiveLedger, noTargetLedger, rateLedger, shareReceiptLedger, shareReceiptContext, debugSeed
        case weatherJSON, weatherCard
        case expenseChangesJSON, expenseChangesCard
        case expenseBackfillJSON, expenseBackfillCard
        case settingsChangeCard
        case feedbackCard
        case importJSON, importCard
        case actionJSON, actionCard
        case uiCard
        case operationDone, operationProposal
    }

    case malformed(Reason)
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
    case notPending(Reason)
    case ledgerUnavailable(Reason)

    public static var errorDomain: String { "LedgerDomain.ProposalError" }

    public var errorCode: Int {
        switch self {
        case .malformed(let reason): 1000 + reason.rawValue
        case .unknownMember: 2
        case .ambiguousMember: 3
        case .invalidGuests: 4
        case .unusedGuest: 5
        case .invalidAmount: 6
        case .invalidCurrency: 7
        case .invalidDate: 8
        case .emptyItems: 9
        case .emptyItemName: 10
        case .invalidQuantity: 11
        case .itemTotalMismatch: 12
        case .shareTotalMismatch: 13
        case .invalidTreat: 14
        case .samePerson: 15
        case .notPending(let reason): 2000 + reason.rawValue
        case .ledgerUnavailable(let reason): 3000 + reason.rawValue
        }
    }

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

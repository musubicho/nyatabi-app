import Foundation

public struct Ledger: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var name: String
    public var type: String
    public var defaultCurrency: String
    public var settlementCurrency: String
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var archivedAt: Date?
    public var note: String?
    public var startsOn: String?
    public var endsOn: String?
    public var timeZone: String?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, name: String, type: String, defaultCurrency: String, settlementCurrency: String, createdAt: Date, updatedAt: Date, deletedAt: Date? = nil, archivedAt: Date? = nil, note: String? = nil, startsOn: String? = nil, endsOn: String? = nil, timeZone: String? = nil, version: Int64, createdBy: EntityID, updatedBy: EntityID) {
        self.id = id
        self.name = name
        self.type = type
        self.defaultCurrency = defaultCurrency
        self.settlementCurrency = settlementCurrency
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.archivedAt = archivedAt
        self.note = note
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.timeZone = timeZone
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = updatedBy
    }
}

extension Ledger {
    public var isTrip: Bool { startsOn != nil && endsOn != nil }
}

extension LedgerProposal {
    public var isTrip: Bool { startsOn != nil && endsOn != nil }
}

public enum RateSource: String, Sendable, Codable {
    case manual, fetched
}

public struct ExchangeRate: Hashable, Sendable, Codable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var base: String
    public var currency: String
    public var rate: Decimal
    public var source: RateSource
    public var asOf: String?
    public var updatedAt: Date

    public init(id: EntityID = EntityID(), ledgerId: EntityID, base: String, currency: String, rate: Decimal, source: RateSource, asOf: String? = nil, updatedAt: Date) {
        self.id = id
        self.ledgerId = ledgerId
        self.base = base
        self.currency = currency
        self.rate = rate
        self.source = source
        self.asOf = asOf
        self.updatedAt = updatedAt
    }
}

public struct Participant: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var name: String
    public var avatar: String?
    public var isGuest: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, ledgerId: EntityID, name: String, avatar: String? = nil, isGuest: Bool = false, createdAt: Date, updatedAt: Date, deletedAt: Date? = nil, version: Int64, createdBy: EntityID, updatedBy: EntityID) {
        self.id = id
        self.ledgerId = ledgerId
        self.name = name
        self.avatar = avatar
        self.isGuest = isGuest
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = updatedBy
    }
}

public enum MemberRole: String, Sendable, Codable {
    case owner, editor, viewer
}

public struct Member: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var participantId: EntityID
    public var actorId: EntityID
    public var role: MemberRole
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, ledgerId: EntityID, participantId: EntityID, actorId: EntityID, role: MemberRole, createdAt: Date, updatedAt: Date, deletedAt: Date? = nil, version: Int64, createdBy: EntityID, updatedBy: EntityID) {
        self.id = id
        self.ledgerId = ledgerId
        self.participantId = participantId
        self.actorId = actorId
        self.role = role
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = updatedBy
    }
}

public enum LocationSource: String, Sendable, Codable {
    case device, photo, manual
}

public struct Location: Hashable, Sendable, Codable {
    public var latitude: Double
    public var longitude: Double
    public var horizontalAccuracy: Double?
    public var source: LocationSource

    public init(latitude: Double, longitude: Double, horizontalAccuracy: Double? = nil, source: LocationSource) {
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy
        self.source = source
    }
}

public enum ExpenseSource: String, Sendable, Codable {
    case manual, agent
}

public struct Expense: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var merchant: String
    public var note: String?
    public var category: String?
    public var occurredAt: Date
    public var timeZone: String
    public var currency: String
    public var latitude: Double?
    public var longitude: Double?
    public var horizontalAccuracy: Double?
    public var locationSource: LocationSource?
    public var source: ExpenseSource
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID
    public var placeId: EntityID?
    public var placeQuery: String?
    public var endsAt: Date?
    public var originalCurrency: String?
    public var originalMinor: Int64?
    public var planId: EntityID?
    public var includedTaxMinor: Int64?

    public init(id: EntityID, ledgerId: EntityID, merchant: String, note: String? = nil, category: String? = nil, occurredAt: Date, endsAt: Date? = nil, timeZone: String, currency: String, original: Money? = nil, location: Location? = nil, source: ExpenseSource, createdAt: Date, updatedAt: Date, deletedAt: Date? = nil, version: Int64, createdBy: EntityID, updatedBy: EntityID, placeId: EntityID? = nil, placeQuery: String? = nil, planId: EntityID? = nil, includedTaxMinor: Int64? = nil) {
        self.id = id
        self.ledgerId = ledgerId
        self.merchant = merchant
        self.note = note
        self.category = category
        self.occurredAt = occurredAt
        self.timeZone = timeZone
        self.currency = currency
        self.latitude = location?.latitude
        self.longitude = location?.longitude
        self.horizontalAccuracy = location?.horizontalAccuracy
        self.locationSource = location?.source
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = updatedBy
        self.placeId = placeId
        self.placeQuery = placeQuery
        self.endsAt = endsAt
        self.originalCurrency = original?.currency
        self.originalMinor = original?.minor
        self.planId = planId
        self.includedTaxMinor = includedTaxMinor
    }

    public var original: Money? {
        guard let originalCurrency, let originalMinor else { return nil }
        return Money(minor: originalMinor, currency: originalCurrency)
    }
}

public struct Place: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var name: String
    public var branch: String?
    public var address: String?
    public var phone: String?
    public var category: String?
    public var latitude: Double
    public var longitude: Double
    public var provider: String
    public var providerId: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: EntityID, ledgerId: EntityID, name: String, branch: String? = nil, address: String? = nil, phone: String? = nil, category: String? = nil, latitude: Double, longitude: Double, provider: String, providerId: String? = nil, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.ledgerId = ledgerId
        self.name = name
        self.branch = branch
        self.address = address
        self.phone = phone
        self.category = category
        self.latitude = latitude
        self.longitude = longitude
        self.provider = provider
        self.providerId = providerId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum LineKind: String, Sendable, Codable {
    case item, tax, service, tip, discount, rounding
}

public enum SplitRule: String, Sendable, Codable {
    case weighted, exact, proportional
}

public struct ExpenseLine: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var expenseId: EntityID
    public var kind: LineKind
    public var name: String
    public var quantity: Int64
    public var unitMinor: Int64?
    public var amountMinor: Int64
    public var splitRule: SplitRule
    public var sortOrder: Int64
    // Set on the negative line a merchant refund adds; older apps drop it and show a plain discount.
    public var refundedAt: Date?

    public init(id: EntityID, expenseId: EntityID, kind: LineKind, name: String, quantity: Int64, unitMinor: Int64? = nil, amountMinor: Int64, splitRule: SplitRule, sortOrder: Int64,
                refundedAt: Date? = nil) {
        self.id = id
        self.expenseId = expenseId
        self.kind = kind
        self.name = name
        self.quantity = quantity
        self.unitMinor = unitMinor
        self.amountMinor = amountMinor
        self.splitRule = splitRule
        self.sortOrder = sortOrder
        self.refundedAt = refundedAt
    }
}

public struct LineConsumer: Hashable, Sendable, Codable {
    public var lineId: EntityID
    public var participantId: EntityID
    public var weight: Int64
    public var exactMinor: Int64?

    public init(lineId: EntityID, participantId: EntityID, weight: Int64 = 1, exactMinor: Int64? = nil) {
        self.lineId = lineId
        self.participantId = participantId
        self.weight = weight
        self.exactMinor = exactMinor
    }
}

public enum CardNetwork: String, Sendable, Codable, CaseIterable {
    case visa, mastercard, amex, jcb, unionpay
}

public struct PaymentCard: Hashable, Sendable, Codable {
    public var network: CardNetwork?
    public var last4: String

    public init(network: CardNetwork?, last4: String) {
        self.network = network
        self.last4 = last4
    }
}

public struct ExpensePayment: Hashable, Sendable, Codable {
    public var expenseId: EntityID
    public var participantId: EntityID
    public var amountMinor: Int64
    public var method: String?
    public var cardNetwork: CardNetwork?
    public var cardLast4: String?
    public var cashbackMinor: Int64?
    public var cashbackCurrency: String?

    public init(expenseId: EntityID, participantId: EntityID, amountMinor: Int64, method: String? = nil, cardNetwork: CardNetwork? = nil, cardLast4: String? = nil, cashback: Money? = nil) {
        self.expenseId = expenseId
        self.participantId = participantId
        self.amountMinor = amountMinor
        self.method = method
        self.cardNetwork = cardNetwork
        self.cardLast4 = cardLast4
        self.cashbackMinor = cashback?.minor
        self.cashbackCurrency = cashback?.currency
    }

    public var cashback: Money? {
        guard let cashbackMinor, let cashbackCurrency else { return nil }
        return Money(minor: cashbackMinor, currency: cashbackCurrency)
    }
}

// The part of one person's share that a company or another third party paid back; never part of the journal.
public struct ExpenseReimbursement: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var expenseId: EntityID
    public var participantId: EntityID
    public var amountMinor: Int64
    public var currency: String
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, ledgerId: EntityID, expenseId: EntityID, participantId: EntityID, amount: Money, createdAt: Date, updatedAt: Date,
                deletedAt: Date? = nil, version: Int64, createdBy: EntityID, updatedBy: EntityID) {
        self.id = id
        self.ledgerId = ledgerId
        self.expenseId = expenseId
        self.participantId = participantId
        self.amountMinor = amount.minor
        self.currency = amount.currency
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = updatedBy
    }
}

public enum TransferKind: String, Sendable, Codable {
    case settlement, refund
}

public struct Transfer: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var fromParticipantId: EntityID
    public var toParticipantId: EntityID
    public var currency: String
    public var amountMinor: Int64
    public var settlesCurrency: String
    public var settlesMinor: Int64
    public var method: String?
    public var externalRef: String?
    public var occurredAt: Date
    public var kind: TransferKind
    public var note: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, ledgerId: EntityID, fromParticipantId: EntityID, toParticipantId: EntityID, currency: String, amountMinor: Int64, settlesCurrency: String, settlesMinor: Int64, method: String? = nil, externalRef: String? = nil, occurredAt: Date, kind: TransferKind, note: String? = nil, createdAt: Date, updatedAt: Date, deletedAt: Date? = nil, version: Int64, createdBy: EntityID, updatedBy: EntityID) {
        self.id = id
        self.ledgerId = ledgerId
        self.fromParticipantId = fromParticipantId
        self.toParticipantId = toParticipantId
        self.currency = currency
        self.amountMinor = amountMinor
        self.settlesCurrency = settlesCurrency
        self.settlesMinor = settlesMinor
        self.method = method
        self.externalRef = externalRef
        self.occurredAt = occurredAt
        self.kind = kind
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = updatedBy
    }
}

public enum JournalSourceType: String, Sendable, Codable {
    case expense, transfer
}

public struct JournalTx: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var sourceType: JournalSourceType
    public var sourceId: EntityID
    public var occurredAt: Date
    public var reversesTxId: EntityID?

    public init(id: EntityID, ledgerId: EntityID, sourceType: JournalSourceType, sourceId: EntityID, occurredAt: Date, reversesTxId: EntityID? = nil) {
        self.id = id
        self.ledgerId = ledgerId
        self.sourceType = sourceType
        self.sourceId = sourceId
        self.occurredAt = occurredAt
        self.reversesTxId = reversesTxId
    }
}

public struct JournalEntry: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var txId: EntityID
    public var participantId: EntityID
    public var currency: String
    public var amountMinor: Int64
    public var lineId: EntityID?

    public init(id: EntityID, txId: EntityID, participantId: EntityID, currency: String, amountMinor: Int64, lineId: EntityID? = nil) {
        self.id = id
        self.txId = txId
        self.participantId = participantId
        self.currency = currency
        self.amountMinor = amountMinor
        self.lineId = lineId
    }
}

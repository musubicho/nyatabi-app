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

    enum CodingKeys: String, CodingKey {
        case merchant, amount, currency, payer, consumers, guests, shares, items, category, note, place, plan
        case planDate = "plan_date"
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

    public func draft(ledgerId: EntityID, participants: [Participant], now: Date = Date(), timeZone: TimeZone = .current) throws -> ExpenseDraft {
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

        let payerId = try resolve(payer)
        func consumerIds(_ names: [String]?) throws -> [EntityID] {
            var ids: [EntityID] = []
            for id in try (names?.isEmpty == false ? names! : defaults).map(resolve) where !ids.contains(id) {
                ids.append(id)
            }
            guard !ids.isEmpty else { throw ProposalError.emptyItems }
            return ids
        }
        let lines: [LineDraft]
        if let items {
            guard !items.isEmpty else { throw ProposalError.emptyItems }
            var total: Int64 = 0
            lines = try items.map { item in
                let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { throw ProposalError.emptyItemName }
                guard (item.quantity ?? 1) > 0 else { throw ProposalError.invalidQuantity }
                let value = item.amount.trimmingCharacters(in: .whitespaces)
                let isDiscount = value.hasPrefix("-")
                let magnitude = try minorUnits(isDiscount ? String(value.dropFirst()) : value)
                let itemMinor = isDiscount ? -magnitude : magnitude
                let (sum, overflow) = total.addingReportingOverflow(itemMinor)
                guard !overflow else { throw ProposalError.invalidAmount(amount) }
                total = sum
                return try LineDraft(kind: isDiscount ? .discount : .item, name: name, quantity: item.quantity ?? 1, amountMinor: itemMinor,
                                     consumers: consumerIds(item.consumers ?? consumers).map { ConsumerDraft($0) })
            }
            guard total == minor else { throw ProposalError.itemTotalMismatch }
        } else if let shares {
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
            lines = [try LineDraft(name: merchant, amountMinor: minor,
                                   consumers: consumerIds(consumers).map { ConsumerDraft($0) })]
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
            payments: [PaymentDraft(payerId, amountMinor: minor)],
            newGuests: newGuests
        )
    }
}

public struct ExpenseProposalShare: Hashable, Sendable, Codable {
    public var member: String
    public var amount: String
}

public struct ExpenseProposalItem: Hashable, Sendable, Codable {
    public var quantity: Int64?
    public var name: String
    public var amount: String
    public var consumers: [String]?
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
    case samePerson
    case notPending
    case ledgerUnavailable

    public var errorDescription: String? {
        switch self {
        case .malformed: "卡片内容无法解析"
        case .unknownMember(let name): "找不到成员「\(name)」"
        case .ambiguousMember(let name): "有多位「\(name)」，请用不同的昵称区分"
        case .invalidGuests: "来宾名字不能为空或重复"
        case .unusedGuest(let name): "来宾「\(name)」还没有选择付款或分摊"
        case .invalidAmount(let amount): "金额无效：\(amount)"
        case .invalidCurrency(let code): "币种无效：\(code)"
        case .invalidDate(let raw): "时间无效：\(raw)"
        case .emptyItems: "消费明细不能为空"
        case .emptyItemName: "项目名称不能为空"
        case .invalidQuantity: "商品数量必须大于零"
        case .itemTotalMismatch: "明细合计与消费总额不符"
        case .shareTotalMismatch: "每人金额合计与消费总额不符，或成员重复"
        case .samePerson: "付款人和收款人不能是同一人"
        case .notPending: "这张卡片已处理"
        case .ledgerUnavailable: "目标账本已删除或已完成"
        }
    }
}

import Foundation

public struct LedgerProposal: Hashable, Sendable, Codable {
    public var name: String
    public var note: String?
    public var members: [String]
    public var currency: String
    public var settlementCurrency: String?
    public var startsOn: String?
    public var endsOn: String?
    public var myName: String?
    public var cover: String?

    public static let inputSchema = """
        {"type":"object","additionalProperties":false,"required":["name","currency","members"],"properties":{
        "name":{"type":"string","description":"账本名称，如「冲绳 2026.10」"},
        "note":{"type":"string","description":"一句话描述：去哪、怎么玩、住哪，供之后记账参考"},
        "members":{"type":"array","items":{"type":"string"},"description":"同行成员的名字，不含用户自己"},
        "currency":{"type":"string","description":"记账币种 ISO 4217 代码，如 JPY"},
        "settlementCurrency":{"type":"string","description":"最后结算用的币种 ISO 代码，省略表示与记账币种相同"},
        "startsOn":{"type":"string","description":"开始日期 yyyy-MM-dd"},
        "endsOn":{"type":"string","description":"结束日期 yyyy-MM-dd"},
        "myName":{"type":"string","description":"用户自己的称呼；只有系统提示说还不知道用户是谁时才填，填用户告诉你的名字"},
        "cover":{"type":"string","enum":[\(LedgerCovers.all.map { "\"\($0)\"" }.joined(separator: ","))],"description":"\(LedgerCovers.schemaDescription)"}}}
        """

    public static func decode(_ json: String) throws -> LedgerProposal {
        guard var proposal = try? JSONDecoder().decode(LedgerProposal.self, from: Data(json.utf8)) else { throw ProposalError.malformed }
        proposal.name = proposal.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !proposal.name.isEmpty else { throw ProposalError.malformed }
        proposal.myName = proposal.myName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if proposal.myName?.isEmpty == true { proposal.myName = nil }
        if let cover = proposal.cover, !LedgerCovers.all.contains(cover) { proposal.cover = nil }
        var seen: Set<String> = Set([proposal.myName?.lowercased()].compactMap { $0 })
        proposal.members = proposal.members
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        for code in [proposal.currency] + [proposal.settlementCurrency].compactMap({ $0 }) where !Self.isCurrencyCode(code) {
            throw ProposalError.invalidCurrency(code)
        }
        for date in [proposal.startsOn, proposal.endsOn].compactMap({ $0 }) where !Self.isDay(date) {
            throw ProposalError.invalidDate(date)
        }
        if let start = proposal.startsOn, let end = proposal.endsOn, start > end { throw ProposalError.invalidDate(end) }
        return proposal
    }

    private static func isCurrencyCode(_ code: String) -> Bool {
        code.count == 3 && code.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    private static func isDay(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return value.count == 10 && formatter.date(from: value) != nil
    }
}

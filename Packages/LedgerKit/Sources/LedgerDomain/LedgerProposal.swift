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
    public var timeZone: String?
    public var stays: [Stay]?

    public struct Stay: Hashable, Sendable, Codable {
        public var area: String
        public var checkIn: String
        public var checkOut: String

        public init(area: String, checkIn: String, checkOut: String) {
            self.area = area
            self.checkIn = checkIn
            self.checkOut = checkOut
        }
    }

    public static func decode(_ json: String) throws -> LedgerProposal {
        guard var proposal = try? JSONDecoder().decode(LedgerProposal.self, from: Data(json.utf8)) else { throw ProposalError.malformed(.ledgerJSON) }
        proposal.name = proposal.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !proposal.name.isEmpty else { throw ProposalError.malformed(.ledgerName) }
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
        if let zone = proposal.timeZone, TimeZone(identifier: zone) == nil || !zone.contains("/") { throw ProposalError.malformed(.ledgerTimeZone) }
        if var stays = proposal.stays, !stays.isEmpty {
            guard let start = proposal.startsOn, let end = proposal.endsOn else { throw ProposalError.malformed(.ledgerStayDates) }
            stays = stays.map { Stay(area: $0.area.trimmingCharacters(in: .whitespacesAndNewlines), checkIn: $0.checkIn, checkOut: $0.checkOut) }
                .sorted { $0.checkIn < $1.checkIn }
            for (index, stay) in stays.enumerated() {
                guard !stay.area.isEmpty, isDay(stay.checkIn), isDay(stay.checkOut), stay.checkIn < stay.checkOut,
                      stay.checkIn >= start, stay.checkOut <= end, index == 0 || stays[index - 1].checkOut <= stay.checkIn else { throw ProposalError.malformed(.ledgerStay) }
            }
            proposal.stays = stays
        }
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

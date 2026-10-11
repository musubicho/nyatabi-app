import Foundation

private struct ProposalParties {
    let participants: [Participant]
    let newGuests: [GuestDraft]
    let code: String

    func resolve(_ name: String) throws -> EntityID {
        let key = name.trimmingCharacters(in: .whitespaces)
        let matches = participants.filter { $0.name.caseInsensitiveCompare(key) == .orderedSame }
        guard matches.count <= 1 else { throw ProposalError.ambiguousMember(key) }
        if let match = matches.first { return match.id }
        if let guest = newGuests.first(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame }) { return guest.id }
        throw ProposalError.unknownMember(key)
    }

    func minorUnits(_ text: String, in currencyCode: String? = nil) throws -> Int64 {
        guard let money = Money(parsing: text, currency: currencyCode ?? code) else { throw ProposalError.invalidAmount(text) }
        return money.minor
    }

    func consumerIds(_ names: [String]?) throws -> [EntityID] {
        let defaults = participants.filter { !$0.isGuest }.map(\.name)
        var ids: [EntityID] = []
        for id in try (names.flatMap { $0.isEmpty ? nil : $0 } ?? defaults).map(resolve) where !ids.contains(id) {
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
}

private struct ProposalLines {
    var lines: [LineDraft]
    var paid: Int64
    var includedTaxMinor: Int64?
}

private struct ProposalAmounts {
    let minor: Int64
    let addedMinor: Int64?
    let includedMinor: Int64?
}

extension ExpenseProposal {
    public func draft(ledgerId: EntityID, participants: [Participant], now: Date = Date(), timeZone: TimeZone = .current, partial: Bool = false) throws -> ExpenseDraft {
        let (guestNames, newGuests) = try guestDrafts(participants)
        let code = currency.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.count == 3 else { throw ProposalError.invalidCurrency(currency) }
        let parties = ProposalParties(participants: participants, newGuests: newGuests, code: code)
        let amounts = ProposalAmounts(
            minor: try parties.minorUnits(amount),
            addedMinor: try addedTax.map { try parties.minorUnits($0.trimmingCharacters(in: .whitespaces)) },
            includedMinor: try includedTax.map { try parties.minorUnits($0.trimmingCharacters(in: .whitespaces)) }
        )
        let payerId = try parties.resolve(payer)
        var built = try lines(parties, amounts, partial: partial)
        if items == nil, amounts.addedMinor != nil || amounts.includedMinor != nil {
            built.includedTaxMinor = (amounts.addedMinor ?? 0) + (amounts.includedMinor ?? 0)
        }
        let referenced = Set([payerId] + built.lines.flatMap { $0.consumers.map(\.participantId) })
        for name in guestNames {
            guard referenced.contains(try parties.resolve(name)) else { throw ProposalError.unusedGuest(name) }
        }
        let occurred = try occurredAt.map { try Self.parseDate($0, in: timeZone) } ?? now
        let ends = try endsAt.map { try Self.parseDate($0, in: timeZone) }
        if let ends, let endsAt, ends < occurred { throw ProposalError.invalidDate(endsAt) }
        var original: Money?
        if let originalAmount {
            let originalCode = (originalCurrency ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            guard originalCode.count == 3, originalCode != code else { throw ProposalError.invalidCurrency(originalCurrency ?? "") }
            original = Money(minor: try parties.minorUnits(originalAmount, in: originalCode), currency: originalCode)
        }

        return ExpenseDraft(
            ledgerId: ledgerId, merchant: merchant, note: note, category: category,
            occurredAt: occurred, endsAt: ends, timeZone: timeZone.identifier, currency: code, original: original, source: .agent,
            lines: built.lines,
            payments: [payment(payerId, amountMinor: built.paid)],
            newGuests: newGuests,
            includedTaxMinor: built.includedTaxMinor
        )
    }

    private func guestDrafts(_ participants: [Participant]) throws -> (names: [String], new: [GuestDraft]) {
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
        return (guestNames, newGuests)
    }

    private func lines(_ parties: ProposalParties, _ amounts: ProposalAmounts, partial: Bool) throws -> ProposalLines {
        let minor = amounts.minor
        if let items { return try itemLines(items, parties, amounts, partial: partial) }
        if let shares {
            guard treat == nil else { throw ProposalError.invalidTreat }
            guard !shares.isEmpty else { throw ProposalError.emptyItems }
            var seen = Set<EntityID>()
            let exact = try shares.map { share -> ConsumerDraft in
                let id = try parties.resolve(share.member)
                guard seen.insert(id).inserted else { throw ProposalError.shareTotalMismatch }
                return ConsumerDraft(id, exactMinor: try parties.minorUnits(share.amount))
            }
            guard exact.reduce(Int64(0), { $0 + ($1.exactMinor ?? 0) }) == minor else { throw ProposalError.shareTotalMismatch }
            return ProposalLines(lines: [LineDraft(name: merchant, amountMinor: minor, splitRule: .exact, consumers: exact)], paid: minor)
        }
        return ProposalLines(lines: [try LineDraft(name: merchant, amountMinor: minor, consumers: parties.lineConsumers(consumers, treat))], paid: minor)
    }

    private func itemLines(_ items: [ExpenseProposalItem], _ parties: ProposalParties, _ amounts: ProposalAmounts, partial: Bool) throws -> ProposalLines {
        guard !items.isEmpty else { throw ProposalError.emptyItems }
        var total: Int64 = 0
        var built = try items.map { item in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw ProposalError.emptyItemName }
            guard (item.quantity ?? 1) > 0 else { throw ProposalError.invalidQuantity }
            let value = item.amount.trimmingCharacters(in: .whitespaces)
            let isDiscount = value.hasPrefix("-")
            let magnitude = try value.range(of: #"^0+(\.0+)?$"#, options: .regularExpression) != nil ? 0 : parties.minorUnits(isDiscount ? String(value.dropFirst()) : value)
            let itemMinor = isDiscount ? -magnitude : magnitude
            let (sum, overflow) = total.addingReportingOverflow(itemMinor)
            guard !overflow else { throw ProposalError.invalidAmount(amount) }
            total = sum
            return try LineDraft(kind: isDiscount ? .discount : .item, name: name, quantity: item.quantity ?? 1, amountMinor: itemMinor,
                                 consumers: parties.lineConsumers(item.consumers ?? consumers, item.treat ?? treat))
        }
        var paid = amounts.minor
        if partial {
            // The last item may still be writing its amount or consumers, even once the amounts add up.
            built.removeLast()
            paid = built.reduce(0) { $0 + $1.amountMinor }
            guard built.count > 1, paid > 0 else { throw ProposalError.itemTotalMismatch }
        } else {
            guard total + (amounts.addedMinor ?? 0) == amounts.minor else { throw ProposalError.itemTotalMismatch }
            if let addedMinor = amounts.addedMinor, addedMinor > 0 {
                built.append(LineDraft(kind: .tax, name: "Tax", amountMinor: addedMinor, splitRule: .proportional))
            }
        }
        return ProposalLines(lines: built, paid: paid, includedTaxMinor: partial ? nil : amounts.includedMinor)
    }

    private static func parseDate(_ raw: String, in timeZone: TimeZone) throws -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = raw.count > 16 ? "yyyy-MM-dd'T'HH:mm:ss" : raw.count > 10 ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
        guard let date = formatter.date(from: raw) else { throw ProposalError.invalidDate(raw) }
        return date
    }
}

import Foundation
import LedgerDomain
import Testing

private let ledger = EntityID()
private let me = EntityID(), nuka = EntityID(), white = EntityID()
private func person(_ id: EntityID, _ name: String) -> Participant {
    Participant(id: id, ledgerId: ledger, name: name, createdAt: .now, updatedAt: .now, version: 1, createdBy: me, updatedBy: me)
}
private let members = [person(me, "innei"), person(nuka, "nuka"), person(white, "willow")]
private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

@Test func proposalResolvesMembersAndDefaultsToEveryone() throws {
    let proposal = try ExpenseProposal.decode(#"{"merchant":"麺屋 猪一","amount":"9700","currency":"jpy","payer":"WilLow","occurred_at":"2026-09-21T19:00","category":"餐饮"}"#)
    let draft = try proposal.draft(ledgerId: ledger, participants: members, timeZone: tokyo)
    #expect(draft.currency == "JPY")
    #expect(draft.source == .agent)
    #expect(draft.totalMinor == 9700)
    #expect(draft.payments.map(\.participantId) == [white])
    #expect(draft.lines[0].consumers.map(\.participantId) == [me, nuka, white])
    #expect(draft.occurredAt == ISO8601DateFormatter().date(from: "2026-09-21T10:00:00Z"))
}

@Test func proposalRejectsBadInput() throws {
    func draft(_ json: String) throws -> ExpenseDraft {
        try ExpenseProposal.decode(json).draft(ledgerId: ledger, participants: members)
    }
    #expect(throws: ProposalError.unknownMember("razumi")) {
        try draft(#"{"merchant":"x","amount":"10","currency":"CNY","payer":"innei","consumers":["innei","razumi"]}"#)
    }
    #expect(throws: ProposalError.invalidAmount("12.5")) {
        try draft(#"{"merchant":"x","amount":"12.5","currency":"JPY","payer":"innei"}"#)
    }
    #expect(throws: ProposalError.invalidAmount("-3")) {
        try draft(#"{"merchant":"x","amount":"-3","currency":"CNY","payer":"innei"}"#)
    }
    #expect(throws: ProposalError.malformed(.expenseJSON)) { try draft(#"{"merchant":"x"}"#) }
    for amount in ["12oops", "9223372036854775808", "18446744073709551617"] {
        #expect(throws: ProposalError.invalidAmount(amount)) {
            try draft("{\"merchant\":\"x\",\"amount\":\"\(amount)\",\"currency\":\"JPY\",\"payer\":\"innei\"}")
        }
    }
    let cents = try draft(#"{"merchant":"x","amount":"12.50","currency":"USD","payer":"nuka","consumers":["nuka","nuka"]}"#)
    #expect(cents.totalMinor == 1250)
    #expect(cents.lines[0].consumers.count == 1)
}

@Test func itemizedProposalKeepsOneBillAndChecksItsTotal() throws {
    let json = #"{"merchant":"麵屋優光","amount":"2580","currency":"JPY","payer":"innei","items":[{"name":"鶏白湯らーめん","amount":"1250","consumers":["innei"]},{"name":"淡竹","amount":"900","consumers":["willow"]},{"name":"饺子","amount":"430","consumers":["innei","willow"]}]}"#
    let draft = try ExpenseProposal.decode(json).draft(ledgerId: ledger, participants: members)
    #expect(draft.totalMinor == 2580)
    #expect(draft.payments.count == 1)
    #expect(draft.payments[0].amountMinor == 2580)
    #expect(draft.lines.map(\.name) == ["鶏白湯らーめん", "淡竹", "饺子"])
    #expect(draft.lines.map(\.amountMinor) == [1250, 900, 430])
    #expect(draft.lines.map { $0.consumers.map(\.participantId) } == [[me], [white], [me, white]])
    let built = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(members.map(\.id)), actorId: me)
    let balances = Dictionary(grouping: built.entries, by: \.participantId).mapValues { $0.reduce(0) { $0 + $1.amountMinor } }
    #expect(balances[me] == 1115)
    #expect(balances[white] == -1115)

    let mismatch = json.replacingOccurrences(of: "\"430\"", with: "\"429\"")
    #expect(throws: ProposalError.itemTotalMismatch) {
        try ExpenseProposal.decode(mismatch).draft(ledgerId: ledger, participants: members)
    }
    let empty = #"{"merchant":"x","amount":"1","currency":"JPY","payer":"innei","items":[]}"#
    #expect(throws: ProposalError.emptyItems) {
        try ExpenseProposal.decode(empty).draft(ledgerId: ledger, participants: members)
    }
}

@Test func proposalKeepsStayRangeAndOriginalPrice() throws {
    let stay = try ExpenseProposal.decode(#"{"merchant":"Airbnb","amount":"346.97","currency":"USD","payer":"willow","occurred_at":"2026-09-15","ends_at":"2026-09-18"}"#)
        .draft(ledgerId: ledger, participants: members, timeZone: tokyo)
    let nights = Calendar(identifier: .gregorian).dateComponents([.day], from: stay.occurredAt, to: try #require(stay.endsAt)).day
    #expect(nights == 3)

    let onimaru = try ExpenseProposal.decode(#"{"merchant":"おにまる","amount":"17.03","currency":"CNY","payer":"innei","consumers":["innei"],"original_amount":"399","original_currency":"jpy"}"#)
        .draft(ledgerId: ledger, participants: members)
    #expect(onimaru.original == Money(minor: 399, currency: "JPY"))

    #expect(throws: ProposalError.invalidDate("2026-09-14")) {
        try ExpenseProposal.decode(#"{"merchant":"x","amount":"1","currency":"USD","payer":"innei","occurred_at":"2026-09-15","ends_at":"2026-09-14"}"#)
            .draft(ledgerId: ledger, participants: members, timeZone: tokyo)
    }
    #expect(throws: ProposalError.invalidCurrency("CNY")) {
        try ExpenseProposal.decode(#"{"merchant":"x","amount":"1","currency":"CNY","payer":"innei","original_amount":"1","original_currency":"CNY"}"#)
            .draft(ledgerId: ledger, participants: members)
    }
}

@Test func proposalSplitsByExactShares() throws {
    let draft = try ExpenseProposal.decode(#"{"merchant":"晚餐","amount":"2000","currency":"JPY","payer":"innei","shares":[{"member":"nuka","amount":"1200"},{"member":"innei","amount":"800"}]}"#)
        .draft(ledgerId: ledger, participants: members)
    #expect(draft.lines[0].splitRule == .exact)
    #expect(draft.lines[0].consumers.map(\.exactMinor) == [1200, 800])
    #expect(throws: ProposalError.shareTotalMismatch) {
        try ExpenseProposal.decode(#"{"merchant":"x","amount":"2000","currency":"JPY","payer":"innei","shares":[{"member":"nuka","amount":"1000"}]}"#)
            .draft(ledgerId: ledger, participants: members)
    }
}

@Test func receiptDiscountKeepsForeignCurrencyAndBalancedShares() throws {
    let me = EntityID(), other = EntityID()
    let proposal = try ExpenseProposal.decode(#"{"merchant":"HARBOUR TEST CAFE","amount":"20.00","currency":"SGD","payer":"me","items":[{"name":"Latte","amount":"12.00"},{"name":"Sandwich","amount":"14.00"},{"name":"Voucher discount","amount":"-6.00"}]}"#)
    let draft = try proposal.draft(ledgerId: EntityID(), participants: [person(me, "me"), person(other, "Alex")])
    let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: [me, other], actorId: EntityID())
    #expect(aggregate.expense.currency == "SGD")
    #expect(aggregate.lines.last?.kind == .discount)
    #expect(aggregate.lines.map(\.amountMinor) == [1200, 1400, -600])
    #expect(aggregate.entries.reduce(Int64(0)) { $0 + $1.amountMinor } == 0)
    #expect(aggregate.entries.filter { $0.participantId == other }.reduce(Int64(0)) { $0 + $1.amountMinor } == -1000)
}

@Test func receiptQuantityIsMetadataAndDoesNotMultiplyTheSubtotalAgain() throws {
    let json = #"{"merchant":"食堂","amount":"56","currency":"CNY","payer":"innei","items":[{"name":"牛肉面","quantity":2,"amount":"56","consumers":["innei","nuka"]}]}"#
    let draft = try ExpenseProposal.decode(json).draft(ledgerId: ledger, participants: members)
    #expect(draft.lines[0].quantity == 2)
    #expect(draft.totalMinor == 5600)
    let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(members.map(\.id)), actorId: me)
    #expect(aggregate.entries.filter { $0.lineId != nil }.map(\.amountMinor).sorted() == [-2800, -2800])
    #expect(throws: ProposalError.invalidQuantity) {
        try ExpenseProposal.decode(json.replacingOccurrences(of: "\"quantity\":2", with: "\"quantity\":0")).draft(ledgerId: ledger, participants: members)
    }
}

@Test func freeGiftItemKeepsAZeroLine() throws {
    let json = #"{"merchant":"盒马","amount":"6.95","currency":"CNY","payer":"innei","items":[{"name":"柠檬茶","amount":"6.95"},{"name":"散养草鸡蛋","amount":"0"}]}"#
    let draft = try ExpenseProposal.decode(json).draft(ledgerId: ledger, participants: members)
    #expect(draft.lines.map(\.amountMinor) == [695, 0])
    _ = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(members.map(\.id)), actorId: me)
    #expect(throws: ProposalError.invalidAmount("0")) {
        try ExpenseProposal.decode(json.replacingOccurrences(of: "\"amount\":\"6.95\",\"currency\"", with: "\"amount\":\"0\",\"currency\"")).draft(ledgerId: ledger, participants: members)
    }
}

@Test func partialItemsBuildOnlyWhileDrafting() throws {
    let streaming = #"{"merchant":"鳥貴族","amount":"6820","currency":"JPY","payer":"innei","items":[{"name":"焼鳥","amount":"2400"},{"name":"生ビール","amount":"1960","consumers":["innei","nuka"]},{"name":"釜飯","amount":"12"}]}"#
    #expect(throws: ProposalError.itemTotalMismatch) {
        try ExpenseProposal.decode(streaming).draft(ledgerId: ledger, participants: members)
    }
    let draft = try ExpenseProposal.decode(streaming).draft(ledgerId: ledger, participants: members, partial: true)
    #expect(draft.totalMinor == 4360)
    #expect(draft.payments.map(\.amountMinor) == [4360])
    _ = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(members.map(\.id)), actorId: me)

    let single = #"{"merchant":"鳥貴族","amount":"6820","currency":"JPY","payer":"innei","items":[{"name":"焼鳥","amount":"2400"},{"name":"生ビール","amount":"19"}]}"#
    #expect(throws: ProposalError.itemTotalMismatch) {
        try ExpenseProposal.decode(single).draft(ledgerId: ledger, participants: members, partial: true)
    }
}

@Test func itemizedReceiptWithAddedTaxGetsAProportionalTaxLine() throws {
    let proposal = try ExpenseProposal.decode(#"{"merchant":"鳥貴族","amount":"2750","currency":"JPY","payer":"innei","added_tax":"250","items":[{"name":"生ビール","amount":"1100","consumers":["willow"]},{"name":"焼き鳥","amount":"980","consumers":["innei"]},{"name":"枝豆","amount":"420","consumers":["willow"]}]}"#)
    let draft = try proposal.draft(ledgerId: ledger, participants: members)
    #expect(draft.totalMinor == 2750)
    let tax = try #require(draft.lines.last)
    #expect(tax.kind == .tax)
    #expect(tax.splitRule == .proportional)
    #expect(tax.amountMinor == 250)
    #expect(draft.includedTaxMinor == nil)
    #expect(throws: ProposalError.itemTotalMismatch) {
        try ExpenseProposal.decode(#"{"merchant":"x","amount":"2700","currency":"JPY","payer":"innei","added_tax":"250","items":[{"name":"a","amount":"2500"}]}"#)
            .draft(ledgerId: ledger, participants: members)
    }
    #expect(throws: ProposalError.invalidAmount("-5")) {
        try ExpenseProposal.decode(#"{"merchant":"x","amount":"100","currency":"JPY","payer":"innei","added_tax":"-5"}"#)
            .draft(ledgerId: ledger, participants: members)
    }
}

@Test func taxAlreadyInsideTheLineAmountsBecomesIncludedTax() throws {
    let single = try ExpenseProposal.decode(#"{"merchant":"居酒屋","amount":"1100","currency":"JPY","payer":"innei","added_tax":"100"}"#)
        .draft(ledgerId: ledger, participants: members)
    #expect(single.lines.map(\.kind) == [.item])
    #expect(single.totalMinor == 1100)
    #expect(single.includedTaxMinor == 100)
    let itemized = try ExpenseProposal.decode(#"{"merchant":"ローソン","amount":"606","currency":"JPY","payer":"innei","included_tax":"51","items":[{"name":"おにぎり","amount":"323"},{"name":"ビール","amount":"283"}]}"#)
        .draft(ledgerId: ledger, participants: members)
    #expect(itemized.lines.map(\.kind) == [.item, .item])
    #expect(itemized.includedTaxMinor == 51)
}

@Test func paymentCardComesFromTheReceiptAndDropsAMalformedLast4() throws {
    func payment(_ fields: String) throws -> PaymentDraft {
        try #require(ExpenseProposal.decode("{\"merchant\":\"x\",\"amount\":\"100\",\"currency\":\"JPY\",\"payer\":\"innei\"\(fields)}")
            .draft(ledgerId: ledger, participants: members).payments.first)
    }
    let card = try payment(#","payment_method":"card","card_network":"jcb","card_last4":"8812""#)
    #expect(card.method == "card")
    #expect(card.cardNetwork == .jcb)
    #expect(card.cardLast4 == "8812")
    let inferred = try payment(#","card_network":"visa","card_last4":"12""#)
    #expect(inferred.method == "card")
    #expect(inferred.cardNetwork == .visa)
    #expect(inferred.cardLast4 == nil)
    #expect(try payment(#","payment_method":"cash""#).method == "cash")
    #expect(try payment("").method == nil)
}

@Test func includedTaxWaitsUntilTheStreamedItemsAreComplete() throws {
    let proposal = try ExpenseProposal.decode(#"{"merchant":"ローソン","amount":"606","currency":"JPY","payer":"innei","included_tax":"400","items":[{"name":"おにぎり","amount":"172"},{"name":"緑茶","amount":"151"},{"name":"ビール","amount":"283"}]}"#)
    let partial = try proposal.draft(ledgerId: ledger, participants: members, partial: true)
    #expect(partial.includedTaxMinor == nil)
    #expect(try proposal.draft(ledgerId: ledger, participants: members).includedTaxMinor == 400)
}

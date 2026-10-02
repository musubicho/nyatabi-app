import Foundation
import LedgerDomain
import Testing

private let ledger = EntityID()
private let me = EntityID(), zhou = EntityID(), lin = EntityID(), yu = EntityID()
private func person(_ id: EntityID, _ name: String) -> Participant {
    Participant(id: id, ledgerId: ledger, name: name, createdAt: .now, updatedAt: .now, version: 1, createdBy: me, updatedBy: me)
}
private let members = [person(me, "我"), person(zhou, "小周"), person(lin, "小林"), person(yu, "阿雨")]

private func weights(_ json: String, line: Int = 0) throws -> [Int64] {
    try ExpenseProposal.decode(json).draft(ledgerId: ledger, participants: members).lines[line].consumers.map(\.weight)
}

@Test func wholeTreatLeavesEveryoneElseAtZero() throws {
    #expect(try weights(#"{"merchant":"鳥貴族","amount":"9600","currency":"JPY","payer":"小周","treat":{"by":"小周"}}"#) == [0, 4, 0, 0])
}

@Test func treaterNeedNotBeThePayer() throws {
    let draft = try ExpenseProposal.decode(#"{"merchant":"鳥貴族","amount":"9600","currency":"JPY","payer":"我","treat":{"by":"小周"}}"#)
        .draft(ledgerId: ledger, participants: members)
    #expect(draft.payments.map(\.participantId) == [me])
    #expect(draft.lines[0].consumers.map(\.weight) == [0, 4, 0, 0])
}

@Test func coveringOnePersonMovesTheirShareToTheTreater() throws {
    #expect(try weights(#"{"merchant":"午饭","amount":"8000","currency":"JPY","payer":"我","treat":{"by":"我","for":["小林"]}}"#) == [2, 1, 0, 1])
}

@Test func itemTreatOnlyAffectsThatItem() throws {
    let json = #"{"merchant":"居酒屋","amount":"12000","currency":"JPY","payer":"我","items":[{"name":"生啤","amount":"2400","treat":{"by":"我"}},{"name":"烤串","amount":"9600"}]}"#
    #expect(try weights(json, line: 0) == [4, 0, 0, 0])
    #expect(try weights(json, line: 1) == [1, 1, 1, 1])
}

@Test func treatRespectsExplicitConsumers() throws {
    #expect(try weights(#"{"merchant":"奶茶","amount":"90","currency":"CNY","payer":"我","consumers":["我","小林","阿雨"],"treat":{"by":"我"}}"#) == [3, 0, 0])
}

@Test func invalidTreatIsRejected() throws {
    let bad = [
        #"{"merchant":"x","amount":"10","currency":"CNY","payer":"我","consumers":["我","小林"],"treat":{"by":"小周"}}"#,
        #"{"merchant":"x","amount":"10","currency":"CNY","payer":"我","consumers":["我","小林"],"treat":{"by":"我","for":["阿雨"]}}"#,
        #"{"merchant":"x","amount":"10","currency":"CNY","payer":"我","treat":{"by":"我","for":["我"]}}"#,
        #"{"merchant":"x","amount":"10","currency":"CNY","payer":"我","treat":{"by":"我","for":[]}}"#,
        #"{"merchant":"x","amount":"10","currency":"CNY","payer":"我","consumers":["我"],"treat":{"by":"我"}}"#,
        #"{"merchant":"x","amount":"10","currency":"CNY","payer":"我","shares":[{"member":"我","amount":"10"}],"treat":{"by":"我"}}"#,
    ]
    for json in bad {
        #expect(throws: ProposalError.invalidTreat) { try weights(json) }
    }
}

@Test func treatShapeReadsBackFromWeights() {
    func shape(_ weights: [Int64]) -> TreatShape {
        TreatShape(zip([me, zhou, lin, yu], weights).map { ConsumerDraft($0, weight: $1) })
    }
    #expect(shape([1, 1, 1, 1]) == .none)
    #expect(shape([0, 4, 0, 0]) == .whole(by: zhou))
    #expect(shape([0, 1, 0, 0]) == .whole(by: zhou))
    #expect(shape([2, 1, 0, 1]) == .partial(by: me, treated: [lin]))
    #expect(shape([3, 1, 0, 0]) == .partial(by: me, treated: [lin, yu]))
    #expect(shape([2, 1, 1, 1]) == .custom)
    #expect(shape([3, 1, 0, 1]) == .custom)
    #expect(TreatShape([ConsumerDraft(me, exactMinor: 100), ConsumerDraft(lin, exactMinor: 0)]) == .none)
}

@Test func treatWeightsRoundTripThroughShape() throws {
    let present = [me, zhou, lin, yu]
    let partial = try #require(TreatShape.consumers(present: present, by: me, treated: [lin]))
    #expect(TreatShape(partial) == .partial(by: me, treated: [lin]))
    let whole = try #require(TreatShape.consumers(present: present, by: zhou, treated: nil))
    #expect(TreatShape(whole) == .whole(by: zhou))
    #expect(TreatShape.consumers(present: present, by: EntityID(), treated: nil) == nil)
}

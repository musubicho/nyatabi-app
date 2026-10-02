import Foundation
import LedgerDomain
import Testing

private let me = EntityID(), zhou = EntityID(), lin = EntityID(), yu = EntityID()
private let order = [me, zhou, lin, yu]
private func line(_ weights: [Int64]) -> LineDraft {
    LineDraft(name: "x", amountMinor: 1000, consumers: zip(order, weights).compactMap { $1 < 0 ? nil : ConsumerDraft($0, weight: $1) })
}
private func weights(_ split: FormSplit) -> [Int64]? {
    split.consumers(order: order)?.map(\.weight)
}

@Test func untouchedCustomWeightsSurviveSaving() {
    let split = FormSplit(line: line([2, 1, 1, 1]), payer: me)
    #expect(split.mode == .even)
    #expect(weights(split) == [2, 1, 1, 1])
}

@Test func changingWhoSharesResetsCustomWeights() {
    var split = FormSplit(line: line([2, 1, 1, 1]), payer: me)
    split.toggle(yu, order: order)
    #expect(weights(split) == [1, 1, 1])
    split.toggle(yu, order: order)
    #expect(weights(split) == [1, 1, 1, 1])
}

@Test func loadingATreatRestoresTreaterAndTreated() {
    let split = FormSplit(line: line([2, 1, 0, 1]), payer: zhou)
    #expect(split.mode == .treat)
    #expect(split.treater == me)
    #expect(split.treated == [lin])
    #expect(weights(split) == [2, 1, 0, 1])
    let whole = FormSplit(line: line([0, 1, 0, 0]), payer: me)
    #expect(whole.treater == zhou)
    #expect(whole.treated == [me, lin, yu])
}

@Test func choosingTreatDefaultsToThePayerTreatingEveryoneElse() {
    var split = FormSplit(line: line([1, 1, 1, 1]), payer: zhou)
    split.setMode(.treat, order: order)
    #expect(split.treater == zhou)
    #expect(weights(split) == [0, 4, 0, 0])
    split.toggleTreated(me)
    #expect(weights(split) == [1, 3, 0, 0])
}

@Test func treaterFollowsThePayerUntilPicked() {
    var split = FormSplit(line: line([1, 1, 1, 1]), payer: zhou)
    split.setMode(.treat, order: order)
    split.setPayer(lin, order: order)
    #expect(split.treater == lin)
    #expect(split.treated == [me, zhou, yu])
    split.pickTreater(me)
    split.setPayer(yu, order: order)
    #expect(split.treater == me)
}

@Test func removingTheTreaterFallsBackToThePayer() {
    var split = FormSplit(line: line([1, 1, 1, 1]), payer: zhou)
    split.setMode(.treat, order: order)
    split.pickTreater(lin)
    split.toggle(lin, order: order)
    #expect(split.treater == zhou)
    #expect(weights(split) == [0, 3, 0])
    split.toggle(zhou, order: order)
    #expect(split.treater == me)
}

@Test func treatWithNobodyTreatedCannotSave() {
    var split = FormSplit(line: line([1, 1, -1, -1]), payer: me)
    split.setMode(.treat, order: order)
    split.toggleTreated(zhou)
    #expect(split.consumers(order: order) == nil)
}

@Test func newPeopleJoinTheTreatedByDefault() {
    var split = FormSplit(line: line([1, 1, 1, -1]), payer: me)
    split.setMode(.treat, order: order)
    split.toggle(yu, order: order)
    #expect(weights(split) == [4, 0, 0, 0])
}

@Test func deselectingEveryoneThenReselectingCanStillSave() {
    var split = FormSplit(line: line([1, 1, 1, 1]), payer: me)
    split.setMode(.treat, order: order)
    for id in order { split.toggle(id, order: order) }
    for id in [me, zhou, lin] { split.toggle(id, order: order) }
    #expect(split.treater == me)
    #expect(weights(split) == [3, 0, 0])
}

@Test func changingThePayerKeepsALoadedTreatIntact() {
    var split = FormSplit(line: line([2, 1, 0, 1]), payer: me)
    split.setPayer(zhou, order: order)
    #expect(split.treater == me)
    #expect(weights(split) == [2, 1, 0, 1])
}

@Test func payerChangeKeepsAPartialTreatedChoice() {
    var split = FormSplit(line: line([1, 1, 1, 1]), payer: me)
    split.setMode(.treat, order: order)
    split.toggleTreated(yu)
    split.setPayer(zhou, order: order)
    #expect(split.treater == zhou)
    #expect(split.treated == [lin])
}

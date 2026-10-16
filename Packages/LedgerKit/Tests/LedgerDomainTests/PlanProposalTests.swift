import Foundation
import LedgerDomain
import Testing

@Test func planProposalDecodesIdeasAndDatedPlansIntoDrafts() throws {
    let json = #"{"plans":[{"kind":"sight","title":" 美ら海水族馆 ","place":{"name":"美ら海水族館","area":"本部"},"note":"最后入馆 17:30"},{"kind":"meal","title":"きしもと食堂","startDate":"2027-01-10","startTime":"11:45"}]}"#
    let proposal = try PlanProposal.decode(json)
    #expect(proposal.plans.map(\.title) == ["美ら海水族馆", "きしもと食堂"])
    #expect(proposal.plans[0].place == PlanProposal.Place(name: "美ら海水族館", area: "本部"))
    let ledger = EntityID()
    let drafts = proposal.plans.map { $0.draft(ledgerId: ledger) }
    #expect(drafts[0] == PlanDraft(ledgerId: ledger, kind: .sight, title: "美ら海水族馆", note: "最后入馆 17:30"))
    #expect(drafts[1] == PlanDraft(ledgerId: ledger, kind: .meal, title: "きしもと食堂", startDate: "2027-01-10", startTime: "11:45"))
}

@Test func planProposalRejectsUnknownKindsAndEmptyCards() {
    #expect(throws: ProposalError.malformed(.planJSON)) { try PlanProposal.decode(#"{"plans":[{"kind":"museum","title":"x"}]}"#) }
    #expect(throws: ProposalError.malformed(.planJSON)) { try PlanProposal.decode(#"{"plans":[]}"#) }
    #expect(throws: ProposalError.malformed(.planJSON)) { try PlanProposal.decode("not json") }
}

@Test func aSameDayEndTimeBecomesAValidDraft() throws {
    let proposal = try PlanProposal.decode(#"{"plans":[{"kind":"sight","title":"水族馆","startDate":"2027-01-10","startTime":"10:00","endTime":"12:00"}]}"#)
    let draft = proposal.plans[0].draft(ledgerId: EntityID())
    #expect(draft.endDate == "2027-01-10")
    #expect(throws: Never.self) { try draft.validated(defaultTimeZone: "Asia/Tokyo") }
}

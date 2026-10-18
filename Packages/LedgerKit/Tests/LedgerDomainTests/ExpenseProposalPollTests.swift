import Foundation
import LedgerDomain
import Testing

@Test func readsThePollAnExpenseProposalCameFrom() throws {
    let proposal = try ExpenseProposal.decode(#"{"merchant":"Dinner","amount":"6240","currency":"JPY","payer":"Aki","fromPoll":{"messageId":"1500","optionId":"o1"}}"#)
    #expect(proposal.fromPoll == ExpenseProposal.FromPoll(messageId: "1500", optionId: "o1"))
    #expect(try ExpenseProposal.decode(#"{"merchant":"Dinner","amount":"1","currency":"JPY","payer":"Aki"}"#).fromPoll == nil)
}

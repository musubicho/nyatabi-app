import Foundation
import LedgerDomain
import Testing

@Test func ledgerProposalNormalisesMembersAndBlankName() throws {
    let proposal = try LedgerProposal.decode(#"{"name":" 冲绳 ","currency":"JPY","members":[" 百合 ","百合","","innei","阿猫","ALICE","alice"],"myName":" innei "}"#)
    #expect(proposal.name == "冲绳")
    #expect(proposal.members == ["百合", "阿猫", "ALICE"])
    #expect(proposal.myName == "innei")
    let blank = try LedgerProposal.decode(#"{"name":"冲绳","currency":"JPY","members":["百合"],"myName":"  "}"#)
    #expect(blank.myName == nil)
}

@Test func ledgerFormProposalPreservesSettlementAndRejectsInvalidInput() throws {
    let proposal = try LedgerProposal.decode(#"{"name":"Trip","currency":"JPY","settlementCurrency":"CNY","members":["Alice"],"startsOn":"2026-10-01","endsOn":"2026-10-05"}"#)
    #expect(proposal.currency == "JPY")
    #expect(proposal.settlementCurrency == "CNY")
    #expect(proposal.startsOn == "2026-10-01")
    #expect(throws: (any Error).self) {
        try LedgerProposal.decode(#"{"name":"Trip","currency":"invalid","members":[]}"#)
    }
    #expect(throws: (any Error).self) {
        try LedgerProposal.decode(#"{"name":"Trip","currency":"JPY","members":[],"startsOn":"2026-10-05","endsOn":"2026-10-01"}"#)
    }
}

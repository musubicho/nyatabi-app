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

@Test func tripProposalCarriesTimeZoneAndStays() throws {
    let proposal = try LedgerProposal.decode(#"{"name":"冲绳 2027","currency":"JPY","members":[],"startsOn":"2027-01-08","endsOn":"2027-01-12","timeZone":"Asia/Tokyo","stays":[{"area":" 那霸 ","checkIn":"2027-01-08","checkOut":"2027-01-10"},{"area":"恩纳","checkIn":"2027-01-10","checkOut":"2027-01-12"}]}"#)
    #expect(proposal.timeZone == "Asia/Tokyo")
    #expect(proposal.stays == [LedgerProposal.Stay(area: "那霸", checkIn: "2027-01-08", checkOut: "2027-01-10"),
                               LedgerProposal.Stay(area: "恩纳", checkIn: "2027-01-10", checkOut: "2027-01-12")])
}

@Test func tripProposalRejectsBadTimeZonesAndStays() {
    let base = #""name":"冲绳","currency":"JPY","members":[],"startsOn":"2027-01-08","endsOn":"2027-01-12""#
    #expect(throws: (any Error).self) { try LedgerProposal.decode(#"{\#(base),"timeZone":"Mars/Base"}"#) }
    #expect(throws: (any Error).self) { try LedgerProposal.decode(#"{\#(base),"stays":[{"area":"那霸","checkIn":"2027-01-10","checkOut":"2027-01-10"}]}"#) }
    #expect(throws: (any Error).self) { try LedgerProposal.decode(#"{\#(base),"stays":[{"area":"那霸","checkIn":"2027-01-08","checkOut":"2027-01-13"}]}"#) }
    #expect(throws: (any Error).self) { try LedgerProposal.decode(#"{\#(base),"stays":[{"area":"那霸","checkIn":"2027-01-08","checkOut":"2027-01-11"},{"area":"恩纳","checkIn":"2027-01-10","checkOut":"2027-01-12"}]}"#) }
    #expect(throws: (any Error).self) { try LedgerProposal.decode(#"{"name":"冲绳","currency":"JPY","members":[],"stays":[{"area":"那霸","checkIn":"2027-01-08","checkOut":"2027-01-10"}]}"#) }
}

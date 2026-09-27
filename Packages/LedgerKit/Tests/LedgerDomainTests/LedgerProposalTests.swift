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

@Test func homeExpenseSchemaRequiresLedger() throws {
    let schema = try JSONSerialization.jsonObject(with: Data(ExpenseProposal.homeInputSchema.utf8)) as! [String: Any]
    let required = schema["required"] as? [String] ?? []
    let properties = schema["properties"] as? [String: Any] ?? [:]
    #expect(required.contains("ledger") && required.contains("merchant"))
    #expect(properties["ledger"] != nil && properties["merchant"] != nil)
    #expect(schema["additionalProperties"] as? Bool == false)
}

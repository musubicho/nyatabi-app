import Foundation
import GRDB
import LedgerDomain
import Testing
@testable import LedgerPersistence

@Test func exportUsesLiveSnapshotWithoutChangingLedgerAndKeepsFormulaTextSafe() throws {
    let store = try LedgerStore.inMemory()
    let (ledger,a) = try store.createLedger(name:"Export QA 東京 / 餐桌",currency:"CNY",myName:"A & <主人>")
    let b = try store.addParticipant(ledgerId:ledger.id,name:"小林")
    let c = try store.addParticipant(ledgerId:ledger.id,name:"阿遥")
    try store.setRates(ledgerId:ledger.id,["JPY":Decimal(string:"0.048123456")!,"KWD":Decimal(string:"23.001234")!],source:.manual)
    try store.createExpense(ExpenseDraft(ledgerId:ledger.id,merchant:"=HYPERLINK(\"https://example.invalid\",\"東京\")",note:"< & > \" ' \u{1}",occurredAt:Date(),currency:"CNY",lines:[
        LineDraft(name:"鸡腿",amountMinor:2000,consumers:[ConsumerDraft(a.id),ConsumerDraft(b.id,weight:-2)]),
        LineDraft(name:"可乐",amountMinor:1000,consumers:[ConsumerDraft(b.id)]),
        LineDraft(name:"汤",amountMinor:3000,consumers:[ConsumerDraft(a.id),ConsumerDraft(b.id)]),
    ],payments:[PaymentDraft(a.id,amountMinor:4000),PaymentDraft(b.id,amountMinor:2000)]))
    try store.createExpense(ExpenseDraft(ledgerId:ledger.id,merchant:"尾差、指定金额与折扣",occurredAt:Date(),currency:"CNY",lines:[
        LineDraft(name:"三人平分",amountMinor:101,consumers:[ConsumerDraft(a.id),ConsumerDraft(b.id),ConsumerDraft(c.id)]),
        LineDraft(name:"指定金额",amountMinor:123,splitRule:.exact,consumers:[ConsumerDraft(a.id,exactMinor:23),ConsumerDraft(c.id,exactMinor:100)]),
        LineDraft(kind:.tax,name:"税费",amountMinor:22,splitRule:.proportional),
        LineDraft(kind:.discount,name:"优惠",amountMinor:-11,splitRule:.proportional),
        LineDraft(kind:.rounding,name:"抹零",amountMinor:0,splitRule:.proportional),
    ],payments:[PaymentDraft(c.id,amountMinor:235)]))
    try store.createExpense(ExpenseDraft(ledgerId:ledger.id,merchant:"日本円",occurredAt:Date(),currency:"JPY",lines:[LineDraft(name:"茶饮",quantity:2,amountMinor:1001,consumers:[ConsumerDraft(a.id),ConsumerDraft(b.id),ConsumerDraft(c.id)])],payments:[PaymentDraft(a.id,amountMinor:700),PaymentDraft(b.id,amountMinor:301)]))
    try store.createExpense(ExpenseDraft(ledgerId:ledger.id,merchant:"三位小数",occurredAt:Date(),currency:"KWD",lines:[LineDraft(name:"KWD",amountMinor:1001,consumers:[ConsumerDraft(b.id)])],payments:[PaymentDraft(a.id,amountMinor:1001)]))
    try store.recordTransfer(ledgerId:ledger.id,from:b.id,to:a.id,amount:Money(minor:12,currency:"JPY"))
    try store.recordTransfer(ledgerId:ledger.id,from:b.id,to:a.id,amount:Money(minor:100,currency:"CNY"))
    let removed = try store.createExpense(ExpenseDraft(ledgerId:ledger.id,merchant:"DELETED_MUST_NOT_EXPORT",occurredAt:Date(),currency:"USD",lines:[LineDraft(name:"deleted",amountMinor:999,consumers:[ConsumerDraft(a.id)])],payments:[PaymentDraft(a.id,amountMinor:999)]))
    try store.deleteExpense(id:removed.id)
    let deletedTransfer = try store.recordTransfer(ledgerId:ledger.id,from:b.id,to:a.id,amount:Money(minor:999,currency:"USD"))
    try store.deleteTransfer(id:deletedTransfer.id)
    let before = try store.writer.read { db in (try LedgerStore.fetchSettlement(db,ledgerId:ledger.id),try Int.fetchOne(db,sql:"SELECT COUNT(*) FROM action")) }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("musubicho-export-fixtures",isDirectory:true)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    let file = directory.appendingPathComponent("report.xlsx")
    try store.exportXLSX(ledgerId:ledger.id,to:file)
    let data = try Data(contentsOf:file)
    #expect(data.prefix(4) == Data([0x50,0x4b,0x03,0x04]))
    let archive = String(decoding:data,as:UTF8.self)
    #expect(!archive.contains("DELETED_MUST_NOT_EXPORT"))
    #expect(archive.contains("=HYPERLINK(&quot;https://example.invalid&quot;,&quot;東京&quot;)"))
    #expect(!archive.contains("<f>HYPERLINK"))
    let after = try store.writer.read { db in (try LedgerStore.fetchSettlement(db,ledgerId:ledger.id),try Int.fetchOne(db,sql:"SELECT COUNT(*) FROM action")) }
    #expect(before.0==after.0);#expect(before.1==after.1)
    let expected: [String:Any] = ["balances":Dictionary(uniqueKeysWithValues:before.0.rows.map { ($0.participantName,NSDecimalNumber(decimal:$0.net.decimal)) }),"expenses":4,"lines":10]
    try JSONSerialization.data(withJSONObject:expected,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent("expected.json"))
    // Removing access leaves the local data exportable without permitting ledger mutation.
    try store.markShared(ledgerId:ledger.id);try store.setSyncState(ledgerId:ledger.id,.removed)
    try store.exportXLSX(ledgerId:ledger.id,to:directory.appendingPathComponent("readonly.xlsx"))
    print("EXPORT_FIXTURES=\(directory.path)")
}

@Test func exportWritesDateOnlyExpensesWithoutATime() throws {
    let store = try LedgerStore.inMemory()
    let (ledger,a) = try store.createLedger(name:"Dates",currency:"JPY",myName:"A")
    func add(_ merchant:String,_ time:String) throws {
        try store.createExpense(ExpenseDraft(ledgerId:ledger.id,merchant:merchant,occurredAt:LocalClock.instant("2026-10-05",time,"Asia/Tokyo")!,timeZone:"Asia/Tokyo",currency:"JPY",
                                             lines:[LineDraft(name:merchant,amountMinor:100,consumers:[ConsumerDraft(a.id)])],payments:[PaymentDraft(a.id,amountMinor:100)]))
    }
    try add("imported","00:00");try add("dinner","19:30")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".xlsx")
    defer { try? FileManager.default.removeItem(at:url) }
    try store.exportXLSX(ledgerId:ledger.id,to:url)
    let archive = String(decoding:try Data(contentsOf:url),as:UTF8.self)
    #expect(archive.contains(">2026-10-05</t>"))
    #expect(!archive.contains("2026-10-05 00:00"))
    #expect(archive.contains(">2026-10-05 19:30</t>"))
}

@Test func exportMissingRatesFailsWithoutCreatingPartialFileAndEmptyLedgerExports() throws {
    let store = try LedgerStore.inMemory()
    let (ledger,a) = try store.createLedger(name:"空账本",currency:"JPY",myName:"A")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".xlsx")
    defer { try? FileManager.default.removeItem(at:url) }
    try store.exportXLSX(ledgerId:ledger.id,to:url)
    #expect(FileManager.default.fileExists(atPath:url.path))
    try FileManager.default.removeItem(at:url)
    try store.createExpense(ExpenseDraft(ledgerId:ledger.id,merchant:"missing rate",occurredAt:Date(),currency:"USD",lines:[LineDraft(name:"USD",amountMinor:100,consumers:[ConsumerDraft(a.id)])],payments:[PaymentDraft(a.id,amountMinor:100)]))
    #expect(throws:(any Error).self) { try store.exportXLSX(ledgerId:ledger.id,to:url) }
    #expect(!FileManager.default.fileExists(atPath:url.path))
}

@Test func exportCancellationAndWriteFailureDoNotReportSuccess() async throws {
    let store = try LedgerStore.inMemory()
    let (ledger,_) = try store.createLedger(name:"Cancel QA",currency:"CNY",myName:"A")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".xlsx")
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try store.exportXLSX(ledgerId:ledger.id,to:url)
    }
    do { try await task.value;Issue.record("Cancelled export succeeded") } catch { #expect(error is CancellationError) }
    #expect(!FileManager.default.fileExists(atPath:url.path))
    #expect(throws:(any Error).self) { try store.exportXLSX(ledgerId:ledger.id,to:url.appendingPathComponent("missing/report.xlsx")) }
    #expect(!FileManager.default.fileExists(atPath:url.path))
}

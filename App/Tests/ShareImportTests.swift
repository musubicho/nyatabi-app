import LedgerDomain
import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ShareImportTests: XCTestCase {
    private var inbox: URL!

    override func setUpWithError() throws {
        inbox = FileManager.default.temporaryDirectory.appending(path: "share-inbox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: inbox)
    }

    func testImportsPagesInOrderIntoTheChosenLedgerAndClearsTheItem() throws {
        let store = try LedgerStore.inMemory()
        let (chosen, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Me")
        let (other, _) = try store.createLedger(name: "Home", type: "daily", currency: "CNY", myName: "Me")
        let colors: [UIColor] = [.red, .green, .blue]
        let directory = try makeItem(ledgerId: chosen.id.description, note: "split with Kobayashi", colors: colors)
        XCTAssertEqual(ShareImport.pending(in: inbox).map(\.lastPathComponent), [directory.lastPathComponent])

        let imported = try XCTUnwrap(ShareImport.importItem(at: directory, store: store, fallback: other))

        XCTAssertEqual(imported.ledger.id, chosen.id)
        XCTAssertEqual(imported.note, "split with Kobayashi")
        XCTAssertEqual(try store.receiptImages(id: imported.receiptId), colors.map(Self.png))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertTrue(ShareImport.pending(in: inbox).isEmpty)
    }

    func testFallsBackWhenTheSharedLedgerIsGone() throws {
        let store = try LedgerStore.inMemory()
        let (fallback, _) = try store.createLedger(name: "Home", type: "daily", currency: "CNY", myName: "Me")
        let directory = try makeItem(ledgerId: EntityID().description, note: "", colors: [.red])

        let imported = try XCTUnwrap(ShareImport.importItem(at: directory, store: store, fallback: fallback))

        XCTAssertEqual(imported.ledger.id, fallback.id)
    }

    func testKeepsTheItemWhenThereIsNoLedger() throws {
        let store = try LedgerStore.inMemory()
        let directory = try makeItem(ledgerId: nil, note: "", colors: [.red])

        XCTAssertNil(try ShareImport.importItem(at: directory, store: store, fallback: nil))
        XCTAssertEqual(ShareImport.pending(in: inbox).map(\.lastPathComponent), [directory.lastPathComponent])
    }

    func testBrokenItemKeepsTheScreenshots() throws {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Me")
        let directory = try makeItem(ledgerId: ledger.id.description, note: "", colors: [.red])
        try Data("{".utf8).write(to: directory.appending(path: ShareInbox.itemFile))

        XCTAssertThrowsError(try ShareImport.importItem(at: directory, store: store, fallback: ledger))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appending(path: "page-1").path))
    }

    func testIgnoresFoldersTheExtensionHasNotFinishedWriting() throws {
        let unfinished = inbox.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: unfinished, withIntermediateDirectories: true)
        try Self.png(.red).write(to: unfinished.appending(path: "page-1"))

        XCTAssertTrue(ShareImport.pending(in: inbox).isEmpty)
    }

    private func makeItem(ledgerId: String?, note: String, colors: [UIColor]) throws -> URL {
        let directory = inbox.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let names = colors.indices.map { "page-\($0 + 1)" }
        for (color, name) in zip(colors, names) {
            try Self.png(color).write(to: directory.appending(path: name))
        }
        let item = ShareInbox.Item(ledgerId: ledgerId, note: note, pages: names, createdAt: Date())
        try JSONEncoder().encode(item).write(to: directory.appending(path: ShareInbox.itemFile))
        return directory
    }

    private static func png(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 80)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 80))
        }
    }
}

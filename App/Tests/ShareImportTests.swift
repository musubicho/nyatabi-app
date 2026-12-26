import LedgerDomain
import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

private struct FakeResolver: ShareResolving {
    var place: Candidate?
    var page: SharePage?
    var intent: SharedSource.Hint?
    var geocoded: Candidate?

    func place(from url: URL, ledger: Ledger) async throws -> Candidate {
        guard let place else { throw URLError(.notConnectedToInternet) }
        return place
    }

    func page(at url: URL) async -> SharePage? { page }
    func intent(of page: SharePage, url: URL, note: String, ledger: Ledger) async -> SharedSource.Hint? { intent }
    func geocode(_ name: String, near ledger: Ledger) async -> Candidate? { geocoded }
}

private let fushimi = Candidate(name: "Fushimi Inari Taisha", address: "68 Fukakusa Yabunouchicho, Kyoto", latitude: 34.9671, longitude: 135.7727,
                                providerId: "I123")

@MainActor
final class ShareImportTests: XCTestCase {
    private var inbox: URL!
    private var store: LedgerStore!
    private var trip: Ledger!
    private var daily: Ledger!

    override func setUpWithError() throws {
        inbox = FileManager.default.temporaryDirectory.appending(path: "share-inbox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        store = try LedgerStore.inMemory()
        trip = try store.createLedger(name: "Kyoto", currency: "JPY", startsOn: "2026-10-14", endsOn: "2026-10-18", myName: "Me").0
        daily = try store.createLedger(name: "Home", type: "daily", currency: "CNY", myName: "Me").0
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: inbox)
    }

    func testImportsPagesInOrderIntoTheChosenLedgerAndClearsTheItem() async throws {
        let colors: [UIColor] = [.red, .green, .blue]
        let directory = try makeItem(trip, note: "split with Kobayashi", content: .pages(try writePages(colors)))
        XCTAssertEqual(ShareImport.pending(in: inbox).map(\.lastPathComponent), [directory.lastPathComponent])

        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: daily, resolver: FakeResolver()))

        XCTAssertEqual(imported.ledger.id, trip.id)
        guard case .receipt(let receiptId, let note) = imported.landing else { return XCTFail("\(imported.landing)") }
        XCTAssertEqual(note, "split with Kobayashi")
        XCTAssertEqual(try store.receiptImages(id: receiptId), colors.map(Self.png))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertTrue(ShareImport.pending(in: inbox).isEmpty)
    }

    func testFallsBackWhenTheSharedLedgerIsGone() async throws {
        let directory = try makeItem(nil, ledgerId: EntityID().description, note: "", content: .text("hello"))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: daily, resolver: FakeResolver()))
        XCTAssertEqual(imported.ledger.id, daily.id)
    }

    func testKeepsTheItemWhenThereIsNoLedger() async throws {
        let empty = try LedgerStore.inMemory()
        let directory = try makeItem(nil, ledgerId: nil, note: "", content: .text("hello"))
        let imported = try await ShareImport.importItem(at: directory, store: empty, fallback: nil, resolver: FakeResolver())
        XCTAssertNil(imported)
        XCTAssertEqual(ShareImport.pending(in: inbox).map(\.lastPathComponent), [directory.lastPathComponent])
    }

    func testDeniedLedgerAccessKeepsTheShareQueuedUntilUnlocked() async throws {
        let directory = try makeItem(trip, note: "", content: .pages(try writePages([.red])))
        var landed = false
        let denied = await ShareImport.importNext(in: inbox, store: store, fallback: daily, resolver: FakeResolver(),
                                                 authorize: { _ in false }) { _ in landed = true }
        XCTAssertNil(denied)
        XCTAssertFalse(landed)
        XCTAssertEqual(ShareImport.pending(in: inbox).map(\.lastPathComponent), [directory.lastPathComponent])

        let imported = await ShareImport.importNext(in: inbox, store: store, fallback: daily, resolver: FakeResolver(),
                                                   authorize: { _ in true }) { _ in landed = true }
        XCTAssertEqual(imported?.ledger.id, trip.id)
        XCTAssertTrue(landed)
        XCTAssertTrue(ShareImport.pending(in: inbox).isEmpty)
    }

    func testBrokenItemKeepsItsFiles() async throws {
        let directory = try makeItem(trip, note: "", content: .pages(try writePages([.red])))
        try Data("{".utf8).write(to: directory.appending(path: ShareInbox.itemFile))
        do {
            _ = try await ShareImport.importItem(at: directory, store: store, fallback: trip, resolver: FakeResolver())
            XCTFail("expected a decoding error")
        } catch {}
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appending(path: "page-1").path))
    }

    func testIgnoresFoldersTheExtensionHasNotFinishedWriting() throws {
        let unfinished = inbox.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: unfinished, withIntermediateDirectories: true)
        try Self.png(.red).write(to: unfinished.appending(path: "page-1"))
        XCTAssertTrue(ShareImport.pending(in: inbox).isEmpty)
    }

    func testTextOpensAChatAndStaysInTheInboxUntilSent() async throws {
        let directory = try makeItem(trip, note: "already paid", content: .text("Check-in 14 Oct\nBooking KY-204918"))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver()))
        XCTAssertEqual(imported.landing, .chat(text: "already paid\nCheck-in 14 Oct\nBooking KY-204918", places: [], sources: []))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        ShareImport.finish(imported)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testSharedTableOpensAChatCarryingTheFile() async throws {
        let directory = try makeItem(trip, note: "", content: .table(file: "table.csv", name: "Splitwise export.csv"))
        let csv = Data("Date,Description,Cost\n2026-10-14,Ramen,2980\n".utf8)
        try csv.write(to: directory.appending(path: "table.csv"))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver()))
        XCTAssertEqual(imported.landing, .chat(text: String(localized: "Import this file"), places: [], sources: [],
                                               files: [AgentFile(name: "Splitwise export.csv", kind: .csv, data: csv)]))
    }

    func testLongSharedTitlesAreClampedToFitTheMessage() async throws {
        let title = String(repeating: "t", count: 600)
        let directory = try makeItem(trip, note: "", content: .link(url: "https://example.com/" + String(repeating: "p", count: 5000), title: title))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver()))
        guard case .chat(_, _, let sources, _) = imported.landing, let source = sources.first else { return XCTFail("\(imported.landing)") }
        XCTAssertNoThrow(try MessageAttachments(sources: [source]))
        XCTAssertEqual(source.title.count, 512)
    }

    func testLandsOneItemPerActivationAndLeavesTheRest() async throws {
        let first = try makeItem(trip, note: "", content: .text("first"))
        let second = try makeItem(trip, note: "", content: .text("second"))
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: first.path)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 2)], ofItemAtPath: second.path)
        var landedIn: [EntityID] = []
        let imported = await ShareImport.importNext(in: inbox, store: store, fallback: nil, resolver: FakeResolver()) { landedIn.append($0.id) }
        XCTAssertEqual(imported?.landing, .chat(text: "first", places: [], sources: []))
        XCTAssertEqual(landedIn, [trip.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testQuietPlacesLandBeforeTheNextItemWithoutNavigating() async throws {
        let place = try makeItem(trip, note: "", content: .link(url: "https://maps.apple.com/place?place-id=I123", title: nil))
        let text = try makeItem(daily, note: "", content: .text("hello"))
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: place.path)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 2)], ofItemAtPath: text.path)
        var landedIn: [EntityID] = []
        let imported = await ShareImport.importNext(in: inbox, store: store, fallback: nil, resolver: FakeResolver(place: fushimi)) { landedIn.append($0.id) }
        XCTAssertEqual(imported?.ledger.id, daily.id)
        XCTAssertEqual(landedIn, [daily.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path))
    }

    func testUnreadableDocumentIsDroppedInsteadOfRetried() async throws {
        let directory = try makeItem(trip, note: "", content: .pdf(file: "document.pdf", name: "broken.pdf"))
        try Data("not a pdf".utf8).write(to: directory.appending(path: "document.pdf"))
        let imported = await ShareImport.importNext(in: inbox, store: store, fallback: nil, resolver: FakeResolver()) { _ in }
        XCTAssertNil(imported)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testMapsPlaceSharedToATripBecomesAnIdeaWithoutAChat() async throws {
        let directory = try makeItem(trip, note: "early morning", content: .link(url: "https://maps.apple.com/place?place-id=I123", title: nil))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver(place: fushimi)))
        guard case .idea(let planId, let silent) = imported.landing else { return XCTFail("\(imported.landing)") }
        XCTAssertTrue(silent)
        let found = try await store.writer.read { try Plan.fetchOne($0, key: planId.description) }
        let plan = try XCTUnwrap(found)
        XCTAssertEqual(plan.title, "Fushimi Inari Taisha")
        XCTAssertNil(plan.startDate)
        XCTAssertEqual(plan.note, "early morning")
        let placeId = try XCTUnwrap(plan.placeId)
        let stored = try await store.writer.read { try Place.fetchOne($0, key: placeId.description) }
        let place = try XCTUnwrap(stored)
        XCTAssertEqual(place.latitude, fushimi.latitude)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testMapsPlaceThatCannotBeResolvedStaysInTheInbox() async throws {
        let directory = try makeItem(trip, note: "", content: .link(url: "https://maps.apple.com/place?place-id=I123", title: nil))
        let imported = try await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver())
        XCTAssertNil(imported)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }

    func testMapsPlaceSharedToAnEverydayLedgerOpensAChatWithThePlace() async throws {
        let directory = try makeItem(daily, note: "", content: .link(url: "https://maps.app.goo.gl/AbCd1234", title: nil))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver(place: fushimi)))
        XCTAssertEqual(imported.landing, .chat(text: String(localized: "Take a look at this"), places: [fushimi], sources: []))
    }

    func testWebPageOpensAChatWithTheReadPageAndJevHint() async throws {
        let url = "https://booking.example-air.com/confirm/8KQ2TX"
        let page = SharePage(title: "Booking confirmation · NH 920", type: "website", text: "Departure 18 Oct 18:30")
        let directory = try makeItem(trip, note: "return flight", content: .link(url: url, title: nil))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil,
                                                                              resolver: FakeResolver(page: page, intent: .booking)))
        let source = SharedSource(kind: .link, title: page.title, url: url, excerpt: page.text, hint: .booking)
        XCTAssertEqual(imported.landing, .chat(text: "return flight", places: [], sources: [source]))
    }

    func testWebPageAboutAPlaceInATripBecomesAnIdea() async throws {
        let page = SharePage(title: "Kyoto Ramen Koji", type: "restaurant", text: "Ramen street in Kyoto Station")
        let ramen = Candidate(name: "Kyoto Ramen Koji", latitude: 34.985, longitude: 135.758)
        let directory = try makeItem(trip, note: "", content: .link(url: "https://example.com/ramen", title: nil))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil,
                                                                              resolver: FakeResolver(page: page, intent: .place, geocoded: ramen)))
        guard case .idea(let planId, let silent) = imported.landing else { return XCTFail("\(imported.landing)") }
        XCTAssertFalse(silent)
        let title = try await store.writer.read { try Plan.fetchOne($0, key: planId.description)?.title }
        XCTAssertEqual(title, "Kyoto Ramen Koji")
    }

    func testUnreadablePageStillOpensAChatWithItsLink() async throws {
        let directory = try makeItem(trip, note: "", content: .link(url: "https://example.com/members/order", title: "Your order"))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver()))
        let source = SharedSource(kind: .link, title: "Your order", url: "https://example.com/members/order", excerpt: "", hint: nil)
        XCTAssertEqual(imported.landing, .chat(text: String(localized: "Take a look at this"), places: [], sources: [source]))
    }

    func testPDFWithReadableTextOpensAChatWithTheDocument() async throws {
        let directory = try makeItem(trip, note: "", content: .pdf(file: "document.pdf", name: "E-ticket_NH920.pdf"))
        try Self.textPDF(["E-TICKET RECEIPT", "Passenger HANAKO YAMADA", "Flight NH920 Tokyo Haneda to Osaka Itami",
                          "Departure 2026-10-18 18:30", "Booking reference 8KQ2TX", "Fare JPY 18450"])
            .write(to: directory.appending(path: "document.pdf"))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver()))
        guard case .chat(_, _, let sources, _) = imported.landing, let source = sources.first else { return XCTFail("\(imported.landing)") }
        XCTAssertEqual(source.kind, .document)
        XCTAssertEqual(source.title, "E-ticket_NH920.pdf")
        XCTAssertTrue(source.excerpt.contains("8KQ2TX"))
    }

    func testScannedPDFIsReadAsReceiptPages() async throws {
        let directory = try makeItem(trip, note: "", content: .pdf(file: "document.pdf", name: "scan.pdf"))
        try Self.imagePDF(pages: 2).write(to: directory.appending(path: "document.pdf"))
        let imported = try await XCTUnwrapAsync(await ShareImport.importItem(at: directory, store: store, fallback: nil, resolver: FakeResolver()))
        guard case .receipt(let receiptId, _) = imported.landing else { return XCTFail("\(imported.landing)") }
        XCTAssertEqual(try store.receiptImages(id: receiptId).count, 2)
    }

    private func makeItem(_ ledger: Ledger?, ledgerId: String? = nil, note: String, content: ShareInbox.Content) throws -> URL {
        let directory = pendingDirectory ?? inbox.appending(path: UUID().uuidString)
        pendingDirectory = nil
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let item = ShareInbox.Item(ledgerId: ledger?.id.description ?? ledgerId, note: note, content: content, createdAt: Date())
        try JSONEncoder().encode(item).write(to: directory.appending(path: ShareInbox.itemFile))
        return directory
    }

    private var pendingDirectory: URL?

    private func writePages(_ colors: [UIColor]) throws -> [String] {
        let directory = inbox.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        pendingDirectory = directory
        let names = colors.indices.map { "page-\($0 + 1)" }
        for (color, name) in zip(colors, names) { try Self.png(color).write(to: directory.appending(path: name)) }
        return names
    }

    private static func png(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 80)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 80))
        }
    }

    private static func textPDF(_ lines: [String]) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
            context.beginPage()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 48, y: 60 + index * 40), withAttributes: [.font: UIFont.systemFont(ofSize: 22)])
            }
        }
    }

    private static func imagePDF(pages: Int) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
            for _ in 0..<pages {
                context.beginPage()
                UIColor.lightGray.setFill()
                context.fill(CGRect(x: 40, y: 40, width: 500, height: 700))
            }
        }
    }
}

private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}

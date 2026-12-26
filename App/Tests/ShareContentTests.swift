import UniformTypeIdentifiers
import XCTest
@testable import Nyatabi

final class ShareContentTests: XCTestCase {
    func testItemsRoundTripEveryKindOfContent() throws {
        let contents: [ShareInbox.Content] = [
            .pages(["page-1", "page-2"]),
            .pdf(file: "document.pdf", name: "E-ticket_NH920.pdf"),
            .table(file: "table.csv", name: "Splitwise export.csv"),
            .link(url: "https://maps.apple.com/place?name=Fushimi", title: "Fushimi Inari Taisha"),
            .text("ご予約ありがとうございます"),
        ]
        for content in contents {
            let item = ShareInbox.Item(ledgerId: "1", note: "n", content: content, createdAt: Date(timeIntervalSince1970: 1))
            XCTAssertEqual(try JSONDecoder().decode(ShareInbox.Item.self, from: JSONEncoder().encode(item)), item)
        }
    }

    func testPicksOneKindByPriority() {
        let image = [UTType.png.identifier], pdf = [UTType.pdf.identifier], url = [UTType.url.identifier], text = [UTType.plainText.identifier]
        XCTAssertEqual(ShareInbox.kind(of: [text, url, image]), .pages)
        XCTAssertEqual(ShareInbox.kind(of: [url, pdf]), .pdf)
        XCTAssertEqual(ShareInbox.kind(of: [text, url]), .link)
        // Files offers a CSV as text too; the table wins, so the assistant can read every row.
        XCTAssertEqual(ShareInbox.kind(of: [text, [UTType.commaSeparatedText.identifier]]), .table)
        XCTAssertEqual(ShareInbox.kind(of: [["org.openxmlformats.spreadsheetml.sheet"]]), .table)
        XCTAssertEqual(ShareInbox.kind(of: [text]), .text)
        XCTAssertNil(ShareInbox.kind(of: [[UTType.vCard.identifier]]))
    }

    func testRecognisesAppleAndGoogleMapsLinksOnly() {
        let cases: [(String, ShareInbox.MapProvider?)] = [
            ("https://maps.apple.com/place?name=Fushimi&coordinate=34.96,135.77", .apple),
            ("https://maps.apple/p/abc123", .apple),
            ("https://maps.app.goo.gl/AbCd1234", .google),
            ("https://www.google.com/maps/place/Fushimi+Inari+Taisha/@34.96,135.77,17z", .google),
            ("https://maps.google.com/?q=Fushimi+Inari", .google),
            ("https://www.google.com/search?q=maps", nil),
            ("https://booking.example-air.com/confirm", nil),
            ("http://maps.apple.evil.com/place", nil),
        ]
        for (link, provider) in cases {
            XCTAssertEqual(ShareInbox.mapProvider(URL(string: link)!), provider, link)
        }
    }

    func testPreviewsAPlaceFromTheLinkOrItsSharedText() {
        let apple = ShareInbox.placePreview(url: URL(string: "https://maps.apple.com/place?name=Fushimi%20Inari%20Taisha&address=68%20Fukakusa%20Yabunouchicho")!, text: nil)
        XCTAssertEqual(apple, .init(name: "Fushimi Inari Taisha", address: "68 Fukakusa Yabunouchicho"))
        let google = ShareInbox.placePreview(url: URL(string: "https://www.google.com/maps/place/Fushimi+Inari+Taisha/@34.96,135.77,17z")!, text: nil)
        XCTAssertEqual(google, .init(name: "Fushimi Inari Taisha", address: nil))
        let short = ShareInbox.placePreview(url: URL(string: "https://maps.app.goo.gl/AbCd1234")!,
                                            text: "Fushimi Inari Taisha\n68 Fukakusa Yabunouchicho, Kyoto\nhttps://maps.app.goo.gl/AbCd1234")
        XCTAssertEqual(short, .init(name: "Fushimi Inari Taisha", address: "68 Fukakusa Yabunouchicho, Kyoto"))
        XCTAssertEqual(ShareInbox.placePreview(url: URL(string: "https://maps.apple/p/abc123")!, text: nil), .init(name: nil, address: nil))
        let percent = ShareInbox.placePreview(url: URL(string: "https://www.google.com/maps/place/100%25+Cafe/@34.9,135.7,17z")!, text: nil)
        XCTAssertEqual(percent.name, "100% Cafe")
    }
}

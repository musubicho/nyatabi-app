import XCTest
@testable import Nyatabi

final class SharePDFTests: XCTestCase {
    private let ticket = """
        E-TICKET RECEIPT
        Passenger HANAKO YAMADA
        Flight NH920 Tokyo Haneda to Osaka Itami
        Departure 2026-10-18 18:30
        Booking reference 8KQ2TX
        """

    func testAcceptsAGeneratedTextLayer() {
        XCTAssertTrue(SharePDF.textLayerLooksUsable([ticket]))
    }

    func testRejectsPagesWithAlmostNoText() {
        XCTAssertFalse(SharePDF.textLayerLooksUsable(["Page 1", ""]))
    }

    func testRejectsMojibake() {
        let broken = String(repeating: "\u{E012}\u{E0A4}\u{FFFD}", count: 10) + ticket
        XCTAssertFalse(SharePDF.textLayerLooksUsable([broken]))
    }

    func testRejectsTextBrokenIntoSingleCharacters() {
        let fragments = ticket.filter { !$0.isWhitespace }.map(String.init).joined(separator: "\n")
        XCTAssertFalse(SharePDF.textLayerLooksUsable([fragments]))
    }

    func testKeysFromOCRMustAppearInTheTextLayer() {
        let ocr = "Flight NH 920\nBooking reference 8KQ2TX\nDeparture 2026-10-18"
        XCTAssertEqual(SharePDF.keyTokens(ocr), ["920", "8KQ2TX", "2026"])
        XCTAssertTrue(SharePDF.keysMatch(textLayer: ticket, ocr: ocr))
        XCTAssertFalse(SharePDF.keysMatch(textLayer: "E-TICKET RECEIPT Passenger", ocr: ocr))
        XCTAssertTrue(SharePDF.keysMatch(textLayer: ticket, ocr: "no numbers here"))
    }

    func testToleratesOCRMisreadsOnAGoodTextLayer() {
        let ocr = "Flight NH 920\nBooking reference 8KQ2TX\nDeparture 2026-10-18\nSeat 3O2K"
        XCTAssertTrue(SharePDF.keysMatch(textLayer: ticket, ocr: ocr))
    }
}


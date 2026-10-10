import XCTest
@testable import Nyatabi

final class SharePageTests: XCTestCase {
    func testPrefersOpenGraphAndJSONLDOverTheTitleTag() {
        let html = """
            <html><head>
            <title>ANA | Reservation</title>
            <meta property="og:title" content="Booking confirmation &middot; NH 920">
            <meta content="website" property="og:type">
            <meta name="description" content="Your flight on 18 Oct">
            <script type="application/ld+json">{"@context":"https://schema.org","@type":"FlightReservation","reservationNumber":"8KQ2TX"}</script>
            <style>.x{color:red}</style>
            </head><body><nav>Menu</nav><h1>Thanks!</h1><p>Departure&nbsp;18 Oct 18:30 &amp; seat 32K</p><script>var a = 1;</script></body></html>
            """
        let page = SharePage.extract(html: html)
        XCTAssertEqual(page.title, "Booking confirmation · NH 920")
        XCTAssertEqual(page.type, "FlightReservation")
        XCTAssertTrue(page.text.hasPrefix("Your flight on 18 Oct"))
        XCTAssertTrue(page.text.contains("Departure 18 Oct 18:30 & seat 32K"))
        XCTAssertTrue(page.text.contains("\"reservationNumber\":\"8KQ2TX\""))
        XCTAssertFalse(page.text.contains("color:red"))
        XCTAssertFalse(page.text.contains("var a"))
    }

    func testFallsBackToTheTitleTagAndOpenGraphType() {
        let page = SharePage.extract(html: "<title>  Kyoto Ramen Koji  </title><meta property='og:type' content='restaurant.restaurant'><body>Ramen street</body>")
        XCTAssertEqual(page.title, "Kyoto Ramen Koji")
        XCTAssertEqual(page.type, "restaurant.restaurant")
        XCTAssertEqual(page.text, "Ramen street")
    }

    func testUnclosedTagsDoNotStallExtraction() {
        let hostile = String(repeating: "<meta <script <svg <a ", count: 25_000)
        let started = Date()
        _ = SharePage.extract(html: hostile)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testDecodesTheDeclaredCharset() throws {
        let html = "<html><head><meta charset=\"Shift_JIS\"><title>京都ホテル 予約確認</title></head><body>チェックイン 10月14日</body></html>"
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.shiftJIS.rawValue)))
        let data = try XCTUnwrap(html.data(using: encoding))
        XCTAssertEqual(SharePage.decode(data, charset: nil).contains("京都ホテル 予約確認"), true)
        XCTAssertEqual(SharePage.decode(data, charset: "shift_jis").contains("チェックイン"), true)
    }

    func testOnlyPublicWebAddressesAreFetched() {
        for blocked in ["http://localhost:3000/", "http://127.0.0.1/", "http://192.168.1.20/admin", "http://10.0.0.1/", "http://172.20.1.1/",
                        "http://169.254.169.254/latest", "http://[::1]/", "http://printer.local/", "file:///etc/hosts", "ftp://example.com/"] {
            XCTAssertFalse(SharePage.isPublicWeb(URL(string: blocked)!), blocked)
        }
        for allowed in ["https://example.com/a", "http://booking.example-air.com/confirm", "https://172.32.0.1/"] {
            XCTAssertTrue(SharePage.isPublicWeb(URL(string: allowed)!), allowed)
        }
    }

    func testCapsTheTextAtTheExcerptLimit() {
        let page = SharePage.extract(html: "<body>" + String(repeating: "word ", count: 5000) + "</body>")
        XCTAssertLessThanOrEqual(page.text.count, 8000)
    }
}

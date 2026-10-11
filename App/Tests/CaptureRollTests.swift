import CoreLocation
import XCTest
@testable import Nyatabi

@MainActor
final class CaptureRollTests: XCTestCase {
    private func photo(_ location: CLLocation? = nil, at date: Date? = nil) -> CapturedPhoto {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 80)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 80))
        }
        return CapturedPhoto(image: image, original: nil, capturedAt: date, location: location)
    }

    func testRollCountsDownToItsLimit() {
        var roll = CaptureRoll(limit: 3)
        XCTAssertEqual(roll.remaining, 3)
        XCTAssertEqual(roll.add([photo()]), 0)
        XCTAssertEqual(roll.remaining, 2)
        XCTAssertFalse(roll.isFull)
        XCTAssertEqual(roll.add([photo(), photo()]), 0)
        XCTAssertTrue(roll.isFull)
    }

    func testRollDropsWhatDoesNotFit() {
        var roll = CaptureRoll(limit: 2)
        roll.add([photo()])
        XCTAssertEqual(roll.add([photo(), photo(), photo()]), 2)
        XCTAssertEqual(roll.shots.count, 2)
        XCTAssertEqual(roll.add([photo()]), 1)
    }

    func testEachReceiptPageKeepsItsOwnCaptureLocation() throws {
        let first = Date(timeIntervalSince1970: 1_780_000_000)
        let second = first.addingTimeInterval(120)
        let kyoto = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 35.0037, longitude: 135.7681), altitude: 0,
                               horizontalAccuracy: 12, verticalAccuracy: -1, timestamp: second)
        let pages = try LedgerViewController.receiptPages([photo(at: first), photo(kyoto, at: second)])
        XCTAssertEqual(pages.count, 2)
        XCTAssertNil(ReceiptPhotoMetadata.location(in: pages[0].image, occurredAt: first))
        let found = try XCTUnwrap(ReceiptPhotoMetadata.location(in: pages[1].image, occurredAt: second))
        XCTAssertEqual(found.coordinate.latitude, 35.0037, accuracy: 0.0001)
        XCTAssertEqual(found.coordinate.longitude, 135.7681, accuracy: 0.0001)
    }
}

import XCTest
@testable import Nyatabi

final class WatchOutingTests: XCTestCase {
    func testAWatchRecordingStopsAfterFourHours() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let recording = WatchRecording(id: UUID(), startedAt: start)
        XCTAssertEqual(recording.expiresAt, start.addingTimeInterval(4 * 3_600))
        XCTAssertFalse(recording.isExpired(at: start.addingTimeInterval(4 * 3_600 - 1)))
        XCTAssertTrue(recording.isExpired(at: start.addingTimeInterval(4 * 3_600)))
    }

    func testTheWorkoutSettingTravelsAsItsOwnKey() {
        XCTAssertEqual(WatchWorkoutsSetting.read(["readWorkouts": true]), true)
        XCTAssertEqual(WatchWorkoutsSetting.read(["readWorkouts": false]), false)
        XCTAssertNil(WatchWorkoutsSetting.read(["journey": Data()]))
        XCTAssertEqual(WatchWorkoutsSetting.payload(true) as? [String: Bool], ["readWorkouts": true])
    }
}

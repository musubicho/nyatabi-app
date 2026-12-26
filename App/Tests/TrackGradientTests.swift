import LedgerDomain
import UIKit
import XCTest
@testable import Nyatabi

final class TrackGradientTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let light = UITraitCollection(userInterfaceStyle: .light)

    private func sample(_ east: Double, _ north: Double, minute: Double) -> TrackSample {
        TrackSample(latitude: 35 + north / 111_195, longitude: 139 + east / (111_195 * cos(35 * .pi / 180)), at: start.addingTimeInterval(minute * 60))
    }

    private func same(_ a: UIColor, _ b: UIColor) -> Bool {
        var ra: CGFloat = 0, ga: CGFloat = 0, ba: CGFloat = 0, aa: CGFloat = 0, rb: CGFloat = 0, gb: CGFloat = 0, bb: CGFloat = 0, ab: CGFloat = 0
        a.resolvedColor(with: light).getRed(&ra, green: &ga, blue: &ba, alpha: &aa)
        b.resolvedColor(with: light).getRed(&rb, green: &gb, blue: &bb, alpha: &ab)
        return abs(ra - rb) < 0.01 && abs(ga - gb) < 0.01 && abs(ba - bb) < 0.01
    }

    func testClockStopsGoMorningGoldAfternoonVermilionNightIndigo() {
        XCTAssertTrue(same(TrackPalette.color(atHour: 8), .kin))
        XCTAssertTrue(same(TrackPalette.color(atHour: 14), .accent))
        XCTAssertTrue(same(TrackPalette.color(atHour: 2), TrackPalette.night))
        XCTAssertTrue(same(TrackPalette.color(atHour: 23), TrackPalette.night))
        XCTAssertFalse(same(TrackPalette.color(atHour: 11), .kin))
    }

    func testClockColourReadsTheTrackTimeZone() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")), london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        // 05:00 UTC is 14:00 in Tokyo and 05:00 in London (winter, no DST).
        let instant = Date(timeIntervalSince1970: 1_799_971_200 + 5 * 3_600)
        XCTAssertEqual(TrackPalette.hour(instant, in: tokyo), 14, accuracy: 0.01)
        XCTAssertTrue(same(TrackPalette.clock(instant, in: london), TrackPalette.night))
    }

    func testSmoothingBendsACornerThroughTheRecordedFixes() {
        let raw = [sample(0, 0, minute: 0), sample(60, 0, minute: 1), sample(60, 60, minute: 2)]
        let smooth = TrackSmoothing.smooth(raw)
        XCTAssertGreaterThan(smooth.count, raw.count)
        XCTAssertEqual(smooth.first?.at, raw.first?.at)
        XCTAssertEqual(smooth.last?.at, raw.last?.at)
        XCTAssertTrue(smooth.contains { $0.at == raw[1].at && abs($0.latitude - raw[1].latitude) < 1e-9 })
        XCTAssertEqual(smooth.map(\.at), smooth.map(\.at).sorted())
        // The curve stays near the corner's box instead of swinging wide.
        for point in smooth {
            XCTAssertLessThan(point.latitude, 35 + 66 / 111_195.0)
            XCTAssertGreaterThan(point.latitude, 35 - 6 / 111_195.0)
        }
    }

    func testSmoothingKeepsALongJumpStraight() {
        let raw = [sample(0, 0, minute: 0), sample(40, 0, minute: 1), sample(40, 2_000, minute: 60), sample(80, 2_000, minute: 61)]
        let smooth = TrackSmoothing.smooth(raw)
        let jump = smooth.filter { $0.at > raw[1].at && $0.at < raw[2].at }
        XCTAssertTrue(jump.isEmpty)
    }

    func testSmoothingDropsJitterAlongAStraightWalk() {
        let raw = (0...10).map { sample(Double($0) * 20, $0.isMultiple(of: 2) ? 1 : -1, minute: Double($0)) }
        let smooth = TrackSmoothing.smooth(raw)
        let north = smooth.map { ($0.latitude - 35) * 111_195 }
        XCTAssertLessThan(north.map(abs).max() ?? 0, 1.01)
        XCTAssertEqual(smooth.count, 2)
    }

    func testDayRunsCarryEachFixTime() {
        let points = (0..<6).map { TrackPoint(at: start.addingTimeInterval(Double($0) * 60), latitude: 35, longitude: 139 + Double($0) / 1_000, accuracy: 5, source: .fine) }
        let runs = DayTrackStyle.runs(points)
        XCTAssertEqual(runs.first?.samples.map(\.at), points.map(\.at))
        let thinned = DayTrackStyle.thinned(runs, budget: 3)
        XCTAssertEqual(thinned.first?.samples.map(\.at), [points[0].at, points[2].at, points[4].at, points[5].at])
    }

    func testEndpointsMarkTheFirstAndLastFixOfTheDrawnPieces() {
        let pieces = [[sample(0, 0, minute: 0)], [sample(0, 0, minute: 1), sample(10, 0, minute: 2)], [sample(20, 0, minute: 3), sample(30, 0, minute: 4)]]
        let ends = TrackEndpointAnnotation.pair(pieces, coloring: .clock(.gmt))
        XCTAssertEqual(ends.map(\.kind), [.start, .end])
        XCTAssertEqual(ends.first?.coordinate.longitude, pieces[1][0].longitude)
        XCTAssertEqual(ends.last?.coordinate.longitude, pieces[2][1].longitude)
        XCTAssertTrue(TrackEndpointAnnotation.pair([[sample(0, 0, minute: 0)]], coloring: .clock(.gmt)).isEmpty)
    }

    func testSpanColouringRunsFromMorningToNightAcrossTheRange() {
        let span = TrackColoring.span(DateInterval(start: start, duration: 3 * 86_400))
        XCTAssertTrue(same(span.color(start), TrackPalette.color(atHour: 7)))
        XCTAssertTrue(same(span.color(start.addingTimeInterval(3 * 86_400)), TrackPalette.night))
    }
}

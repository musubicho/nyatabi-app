import Foundation
import LedgerDomain
import Testing

private func at(_ minute: Double, latitude: Double, stay minutes: Double = 0, scene: FootprintScene = .everyday, role: FootprintRole = .routine) -> FootprintAssessment {
    let point = TrackPoint(at: Date(timeIntervalSince1970: minute * 60), latitude: latitude, longitude: 121, accuracy: 10, source: .coarse)
    return FootprintAssessment(fix: FootprintFix(point), center: GeoPoint(latitude: latitude, longitude: 121), scene: scene, role: role,
                               evidence: .stopped, staySeconds: minutes * 60)
}

@Test func staysAndMovesFollowEachOther() {
    let timeline = FootprintTimeline.make([
        at(0, latitude: 31, stay: 30), at(30, latitude: 31, stay: 30), at(60, latitude: 31.01), at(70, latitude: 31.02), at(80, latitude: 31.03, stay: 40),
    ])
    #expect(timeline.map(\.kind) == [.stay, .move, .stay])
    #expect(timeline.first?.range == DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 3_600)))
    #expect(abs((timeline.last?.range.duration ?? 0) - 40 * 60) < 0.001)
}

@Test func aLongSilenceBecomesAGap() {
    let timeline = FootprintTimeline.make([at(0, latitude: 31, stay: 30), at(200, latitude: 32, stay: 30)])
    #expect(timeline.map(\.kind) == [.stay, .gap, .stay])
    #expect(timeline.dropFirst().first?.range == DateInterval(start: Date(timeIntervalSince1970: 30 * 60), end: Date(timeIntervalSince1970: 200 * 60)))
}

@Test func aStayKeepsTheTypeOfItsLongestPart() {
    let timeline = FootprintTimeline.make([at(0, latitude: 31, stay: 10, scene: .uncertain, role: .visit), at(10, latitude: 31, stay: 50, scene: .trip, role: .temporary)])
    #expect(timeline.count == 1)
    #expect(timeline.first?.scene == .trip)
    #expect(timeline.first?.isUndetermined == false)
}

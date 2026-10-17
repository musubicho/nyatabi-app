import Foundation
import LedgerDomain
import Testing

private let here = GeoPoint(latitude: 31, longitude: 121)
private let day = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 86_400)
private let stay = DateInterval(start: Date(timeIntervalSince1970: 3_600), duration: 3_600)

private func assessment() -> FootprintAssessment {
    let point = TrackPoint(at: Date(timeIntervalSince1970: 4_000), latitude: here.latitude, longitude: here.longitude, accuracy: 10, source: .coarse)
    return FootprintAssessment(fix: FootprintFix(point), center: here, scene: .uncertain, role: .visit, evidence: .stopped)
}

@Test func aCorrectionForOnePlaceWinsOverOneForEverywhere() {
    let everywhere = FootprintCorrection(range: day, scene: .trip, role: .temporary)
    let place = FootprintCorrection(range: day, center: here, scene: .everyday, role: .routine)
    #expect(!FootprintCorrection.hasConflicts([everywhere, place]))
    let result = FootprintCorrection.apply([everywhere, place], to: assessment())
    #expect(result.scene == .everyday && result.role == .routine && result.evidence == .manual)
}

@Test func aShorterCorrectionWinsOverALongerOne() {
    let whole = FootprintCorrection(range: day, center: here, scene: .trip, role: .temporary)
    let short = FootprintCorrection(range: stay, center: here, scene: .everyday, role: .routine)
    #expect(!FootprintCorrection.hasConflicts([whole, short]))
    #expect(FootprintCorrection.apply([whole, short], to: assessment()).scene == .everyday)
}

@Test func equallySpecificCorrectionsThatDisagreeStillConflict() {
    let first = FootprintCorrection(range: day, scene: .trip)
    let second = FootprintCorrection(range: day, scene: .everyday)
    #expect(FootprintCorrection.hasConflicts([first, second]))
    #expect(FootprintCorrection.apply([first, second], to: assessment()).evidence == .conflict)
}

@Test func aRowCoversTheCorrectionsInsideItAtItsPlace() {
    let home = GeoPoint(latitude: 31, longitude: 121), elsewhere = GeoPoint(latitude: 35, longitude: 139)
    let hour = { (value: Int) in Date(timeIntervalSince1970: Double(value * 3_600)) }
    let stay = FootprintCorrection(range: DateInterval(start: hour(10), end: hour(12)), center: home, scene: .trip)
    let other = FootprintCorrection(range: DateInterval(start: hour(10), end: hour(12)), center: elsewhere, scene: .trip)
    let day = FootprintCorrection(range: DateInterval(start: hour(0), end: hour(24)), scene: .everyday)
    let move = FootprintCorrection(range: DateInterval(start: hour(14), end: hour(15)), role: .transit)
    let all = [stay, other, day, move]
    #expect(FootprintCorrection.covered(by: DateInterval(start: hour(10), end: hour(13)), at: GeoPoint(latitude: 31.0005, longitude: 121), in: all) == [stay])
    #expect(FootprintCorrection.covered(by: DateInterval(start: hour(0), end: hour(24)), at: nil, in: all) == [day, move])
    #expect(FootprintCorrection.covered(by: DateInterval(start: hour(14), end: hour(15)), at: nil, in: all) == [move])
}

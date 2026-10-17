import Foundation
import LedgerDomain
import Testing

private func stop(_ day: Int, latitude: Double, hours: Int = 8) -> [TrackPoint] {
    stride(from: 0, through: hours * 60, by: 30).map {
        TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + $0 * 60)), latitude: latitude, longitude: 121,
                   accuracy: 10, source: .imported, segmentID: "\(day)-\(latitude)")
    }
}

private func days(_ first: Int, _ last: Int) -> DateInterval {
    DateInterval(start: Date(timeIntervalSince1970: Double(first * 86_400)), end: Date(timeIntervalSince1970: Double(last * 86_400)))
}

private let home = GeoPoint(latitude: 31, longitude: 121)

@Test func stopsAtAHomeDuringItsPeriodAreEverydayResidence() throws {
    let input = FootprintAnalysisInput(points: stop(3, latitude: 31), homes: [FootprintHome(center: home, radius: 150, period: days(0, 10))])
    let results = try FootprintClassifier.analyze(input)
    #expect(!results.isEmpty)
    #expect(results.allSatisfy { $0.scene == .everyday && $0.role == .residence && $0.evidence == .home })
}

@Test func aHomeOutranksTripDatesFromTheLedger() throws {
    let input = FootprintAnalysisInput(points: stop(3, latitude: 31), trips: [days(2, 5)],
                                       homes: [FootprintHome(center: home, radius: 150, period: days(0, 10))])
    #expect(try FootprintClassifier.analyze(input).allSatisfy { $0.scene == .everyday && $0.role == .residence })
}

@Test func aLongStayFarFromAHomeIsATripWithoutLearnedHabits() throws {
    let input = FootprintAnalysisInput(points: stop(3, latitude: 31) + stop(4, latitude: 32), homes: [FootprintHome(center: home, radius: 150, period: days(0, 10))])
    let away = try FootprintClassifier.analyze(input).filter { $0.fix.point.latitude == 32 }
    #expect(!away.isEmpty)
    #expect(away.allSatisfy { $0.scene == .trip })
}

@Test func aHomeOutsideItsPeriodIsIgnored() throws {
    let input = FootprintAnalysisInput(points: stop(30, latitude: 31), homes: [FootprintHome(center: home, radius: 150, period: days(0, 10))])
    #expect(try FootprintClassifier.analyze(input).allSatisfy { $0.role != .residence })
}

import Foundation
import LedgerDomain
import Testing

private func bucketPoint(_ day: Int, minute: Int, latitude: Double, segment: String? = nil) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + minute * 60)), latitude: latitude, longitude: 121,
               accuracy: -1, source: .imported, segmentID: segment ?? "day-\(day)")
}

private func bucketVisit(_ day: Int, minute: Int = 0, latitude: Double = 31) -> [TrackPoint] {
    (0..<3).map { bucketPoint(day, minute: minute + $0 * 30, latitude: latitude + Double($0 % 2) * 0.005) }
}

@Test func repeatedReturnsRecognizeSeveralDailyDestinationsInAnotherCity() throws {
    let visits = [35, 49, 63, 77, 91]
    let home = (0..<105).flatMap { bucketVisit($0) }
    let away = visits.enumerated().flatMap { index, day in
        bucketVisit(day, minute: 300, latitude: 32 + Double(index % 2) * 0.08) + bucketVisit(day, minute: 600)
    }
    let input = FootprintAnalysisInput(points: home + away)
    let results = try FootprintClassifier.analyze(input)
    let destinations = results.filter { $0.fix.point.latitude >= 32 }
    #expect(destinations.count == 15)
    #expect(destinations.allSatisfy { $0.scene == .everyday && $0.role != .residence && $0.staySeconds == 0 })
    var declared = input
    declared.contexts = Dictionary(uniqueKeysWithValues: away.filter { $0.at.timeIntervalSince1970 < 36 * 86_400 && $0.latitude >= 32 }
        .map { (FootprintFix($0), FootprintContext.trip) })
    #expect(try FootprintClassifier.analyze(declared).filter { declared.contexts[$0.fix] == .trip }.allSatisfy { $0.scene == .trip })
}

private func intercityDay(_ day: Int) -> [TrackPoint] {
    let start = bucketVisit(day)
    let road = (1...60).map { bucketPoint(day, minute: 60 + $0, latitude: 31 + Double($0) / 60) }
    let end = bucketVisit(day, minute: 150, latitude: 32)
    return start + road + end
}

@Test func highwaysBetweenDailyAreasAreDailyTransitWithoutBecomingDailyPlaces() throws {
    let points = stride(from: 0, through: 42, by: 3).flatMap { intercityDay($0) }
    let isolatedStop = bucketVisit(44, latitude: 31.5)
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points + isolatedStop))
    let middle = results.filter { (31.4...31.6).contains($0.fix.point.latitude) && $0.fix.at.timeIntervalSince1970 < 43 * 86_400 }
    #expect(!middle.isEmpty)
    #expect(middle.allSatisfy { $0.scene == .everyday && $0.role == .transit && $0.staySeconds == 0 })
    #expect(results.filter { $0.fix.at.timeIntervalSince1970 >= 44 * 86_400 }.allSatisfy { $0.scene == .uncertain })
}

@Test func aGapInAnIntercityRouteDoesNotPropagateItsScene() throws {
    let repeated = stride(from: 0, through: 42, by: 3).flatMap { intercityDay($0) }
    let broken = intercityDay(44).filter {
        let minute = Int($0.at.timeIntervalSince1970 / 60) - 44 * 1_440
        return minute <= 90 || minute >= 125
    }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: repeated + broken))
    let beforeGap = results.filter { $0.fix.at.timeIntervalSince1970 >= 44 * 86_400 && (31.4...31.5).contains($0.fix.point.latitude) }
    #expect(!beforeGap.isEmpty && beforeGap.allSatisfy { $0.scene == .uncertain && $0.role == .transit })
}

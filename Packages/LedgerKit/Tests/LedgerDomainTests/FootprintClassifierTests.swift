import Foundation
import LedgerDomain
import Testing

private let home = GeoPoint(latitude: 31.2, longitude: 121.4)
private let away = GeoPoint(latitude: 35, longitude: 135)

private func stop(day: Int, center: GeoPoint = home, hours: Int = 8, step: Int = 30, segment: String? = nil) -> [TrackPoint] {
    stride(from: 0, through: hours * 60, by: step).map { minute in
        TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + minute * 60)), latitude: center.latitude, longitude: center.longitude,
                   accuracy: 10, source: .imported, segmentID: segment)
    }
}

private var routine: [TrackPoint] { stride(from: 0, through: 39, by: 3).flatMap { stop(day: $0) } }

@Test func aWeekInAHotelDoesNotBecomeHome() throws {
    let points = (0..<7).flatMap { stop(day: $0, center: away) }
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    #expect(result.allSatisfy { $0.scene == .uncertain && $0.role == .temporary })
}

@Test func distantStayIsATripAfterRepeatedDailyActivity() throws {
    let points = routine + stop(day: 40, center: away)
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    #expect(result.last?.scene == .trip)
    #expect(result.last?.role == .temporary)
    #expect(result.contains { $0.role == .routine })
}

@Test func sampleDensityDoesNotReplaceRepeatedDates() throws {
    for step in [1, 10, 30] {
        let points = stride(from: 0, through: 39, by: 3).flatMap { stop(day: $0, step: step) }
        let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
        #expect(result.last?.scene == .everyday)
        #expect(result.last?.role == .routine)
    }
}

@Test func disconnectedEndpointsCannotInventAnOvernightStay() throws {
    let endpoints = [stop(day: 0).first, stop(day: 0).last].compactMap(\.self)
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: endpoints))
    #expect(result.allSatisfy { $0.role == .uncertain && $0.staySeconds == 0 })
}

@Test func segmentBoundariesAndBadAccuracyDoNotCreateStays() throws {
    var points = stop(day: 0, hours: 1)
    for index in points.indices { points[index].segmentID = String(index) }
    #expect(try FootprintClassifier.analyze(FootprintAnalysisInput(points: points)).allSatisfy { $0.staySeconds == 0 })
    for index in points.indices { points[index].accuracy = 1_000; points[index].segmentID = nil }
    #expect(try FootprintClassifier.analyze(FootprintAnalysisInput(points: points)).allSatisfy { $0.role == .uncertain })
}

@Test func explicitTripBackgroundCannotTrainADailyPlace() throws {
    let points = routine
    let contexts = Dictionary(uniqueKeysWithValues: points.map { (FootprintFix($0), FootprintContext.trip) })
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points, contexts: contexts))
    #expect(result.allSatisfy { $0.scene == .trip && $0.role == .temporary })
}

@Test func declaredTripAppliesOnlyToMemberPoints() throws {
    let points = stop(day: 0) + stop(day: 1, center: away)
    let contexts = Dictionary(uniqueKeysWithValues: points.filter { $0.point == away }.map { (FootprintFix($0), FootprintContext.trip) })
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points, contexts: contexts))
    #expect(result.first?.scene == .uncertain)
    #expect(result.last?.scene == .trip)
}

@Test func twoRecurringCitiesDoNotBecomeTripsDueToDistance() throws {
    let points = (routine + stride(from: 1, through: 40, by: 3).flatMap { stop(day: $0, center: away) }).sorted { $0.at < $1.at }
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    #expect(result.last?.scene == .everyday)
}

@Test func residencyNeedsLocalNightEvidence() throws {
    let points = routine
    let zones = [FootprintAnalysisInput.geocodeKey(home): "GMT"]
    let known = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points, timeZones: zones))
    let unknown = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    #expect(known.last?.role == .residence)
    #expect(unknown.last?.role == .routine)
    #expect(known.first?.role == .residence)
}

@Test func historicalResidenceCorrectionHasAnExplicitValidityPeriod() throws {
    let points = stop(day: 40, center: away)
    let correction = FootprintCorrection(range: DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 86_400)),
                                         center: home, role: .residence)
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points, corrections: [correction]))
    #expect(result.last?.scene == .uncertain)
}

@Test func conflictingManualChoicesRemainVisibleAndCanBeRemoved() throws {
    let assessment = try #require(FootprintClassifier.analyze(FootprintAnalysisInput(points: stop(day: 0))).first)
    let range = DateInterval(start: .distantPast, end: .distantFuture)
    let daily = FootprintCorrection(range: range, scene: .everyday)
    let trip = FootprintCorrection(range: range, scene: .trip)
    #expect(FootprintCorrection.apply([daily, trip], to: assessment).evidence == .conflict)
    #expect(FootprintCorrection.apply([trip], to: assessment).scene == .trip)
    #expect(FootprintCorrection.apply([], to: assessment) == assessment)
}

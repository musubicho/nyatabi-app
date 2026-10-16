import Foundation
import LedgerDomain
import Testing

@Test func classifiedAndLegacyHistoryAreVisibleWithoutMixingTimeDimensions() throws {
    let points = [0.0, 0.5, 1, 24].map {
        TrackPoint(at: Date(timeIntervalSince1970: $0 * 3_600), latitude: 31, longitude: 121, accuracy: 10, source: .imported)
    }
    var assessments = try FootprintClassifier.analyze(FootprintAnalysisInput(points: Array(points.prefix(3))))
    assessments[0].scene = .everyday
    assessments[1].scene = .trip
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: DateInterval(start: .distantPast, end: .distantFuture),
                                          timeZone: .gmt, assessments: assessments)
    #expect(insights.days["1970-01-01"] == .trip)
    #expect(insights.days["1970-01-02"] == .everyday)
    #expect(insights.sceneTime[.everyday] == 1_800)
    #expect(insights.sceneTime[.trip] == 1_800)
    #expect(insights.roleTime[.visit] == 3_600)
    #expect(insights.legacyPoints == 1)
    #expect(insights.time.isEmpty)
}

@Test func uncertaintyIsDifferentFromAnUnrecordedDayAndFromDailyActivity() throws {
    let point = TrackPoint(at: Date(timeIntervalSince1970: 0), latitude: 31, longitude: 121, accuracy: 10, source: .imported)
    let assessments = try FootprintClassifier.analyze(FootprintAnalysisInput(points: [point]))
    let insights = FootprintInsights.make(points: [point], trips: [], places: [], cities: [], range: DateInterval(start: .distantPast, end: .distantFuture),
                                          timeZone: .gmt, assessments: assessments)
    #expect(insights.days["1970-01-01"] == .uncertain)
    #expect(insights.days["1970-01-02"] == nil)
    #expect(insights.legacyPoints == 0)
}

@Test func anAnalyzedIntervalIsClippedAtTheStatisticsBoundary() {
    let point = TrackPoint(at: Date(timeIntervalSince1970: 0), latitude: 31, longitude: 121, accuracy: 10, source: .imported)
    let assessment = FootprintAssessment(fix: FootprintFix(point), center: point.point, scene: .trip, role: .temporary, evidence: .extended, staySeconds: 3_600)
    let insights = FootprintInsights.make(points: [point], trips: [], places: [], cities: [],
                                          range: DateInterval(start: point.at, duration: 600), timeZone: .gmt, assessments: [assessment])
    #expect(insights.sceneTime[.trip] == 600)
    #expect(insights.roleTime[.temporary] == 600)
}

@Test func aCorrectionSplitsAnObservedStayAtItsExactDates() {
    let point = TrackPoint(at: Date(timeIntervalSince1970: 0), latitude: 31, longitude: 121, accuracy: 10, source: .imported)
    let original = FootprintAssessment(fix: FootprintFix(point), center: point.point, scene: .everyday, role: .routine, evidence: .repeated, staySeconds: 1_800)
    let correction = FootprintCorrection(range: DateInterval(start: Date(timeIntervalSince1970: 600), duration: 600), scene: .trip)
    let parts = FootprintCorrection.fragments([correction], of: original)
    #expect(parts.map(\.scene) == [.everyday, .trip, .everyday])
    let insights = FootprintInsights.make(points: [point], trips: [], places: [], cities: [],
                                          range: DateInterval(start: point.at, duration: 1_800), timeZone: .gmt, assessments: parts)
    #expect(insights.sceneTime[.trip] == 600)
    #expect(insights.sceneTime[.everyday] == 1_200)
    #expect(insights.roleTime[.routine] == 1_800)
    let clipped = FootprintInsights.make(points: [], trips: [], places: [], cities: [],
                                         range: DateInterval(start: Date(timeIntervalSince1970: 900), duration: 600), timeZone: .gmt, assessments: parts)
    #expect(clipped.sceneTime[.trip] == 300)
    #expect(clipped.sceneTime[.everyday] == 300)
}

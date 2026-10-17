import Foundation
import LedgerDomain
import Testing

private func stop(_ day: Int, latitude: Double, from hour: Int = 0, hours: Int = 8) -> [TrackPoint] {
    stride(from: hour * 60, through: (hour + hours) * 60, by: 30).map {
        TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + $0 * 60)), latitude: latitude, longitude: 121,
                   accuracy: 10, source: .imported, segmentID: "\(day)-\(latitude)")
    }
}

private func year() -> [TrackPoint] {
    (0..<400).flatMap { day -> [TrackPoint] in
        if (200..<206).contains(day) { return stop(day, latitude: 35) }
        let work = day % 7 < 5 ? stop(day, latitude: 31.02, from: 9, hours: 8) : []
        return stop(day, latitude: 31, hours: 7) + work
    }
}

private func days(_ range: Range<Int>) -> DateInterval {
    DateInterval(start: Date(timeIntervalSince1970: Double(range.lowerBound * 86_400)), end: Date(timeIntervalSince1970: Double(range.upperBound * 86_400)))
}

@Test(arguments: [300..<330, 195..<212, 0..<20])
func classifyingAWindowMatchesTheFullHistoryInsideIt(_ window: Range<Int>) throws {
    let input = FootprintAnalysisInput(points: year())
    let range = days(window)
    let full = try FootprintClassifier.analyze(input).filter { range.contains($0.fix.at) && $0.fix.at < range.end }
    let windowed = try FootprintClassifier.analyze(input, within: range)
    #expect(!windowed.isEmpty)
    #expect(windowed == full)
}

@Test func classifyingAWindowOnlyReturnsPointsInsideIt() throws {
    let range = days(300..<301)
    let windowed = try FootprintClassifier.analyze(FootprintAnalysisInput(points: year()), within: range)
    #expect(windowed.allSatisfy { range.start <= $0.fix.at && $0.fix.at < range.end })
}

@Test func aPassThatStartsInsideAStayRedoesTheStayFromItsStart() throws {
    let points = year()
    let cut = Date(timeIntervalSince1970: Double(300 * 86_400 + 4 * 3_600))
    let earlier = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points.filter { $0.at < cut }))
    let unclassified = DateInterval(start: cut, end: try #require(points.last).at.addingTimeInterval(1))
    let pass = FootprintClassifier.passRange(for: unclassified)
    let later = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points), within: pass)
    let merged = earlier.filter { $0.fix.at < pass.start } + later
    let day = days(300..<301)
    let full = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points)).filter { day.start <= $0.fix.at && $0.fix.at < day.end }
    #expect(merged.filter { day.start <= $0.fix.at && $0.fix.at < day.end } == full)
}

@Test func changedTripsGiveTheRangeToSortAgain() {
    let kept = days(10..<20), removed = days(40..<45), added = days(60..<70), moved = days(80..<85), movedTo = days(82..<90)
    #expect(FootprintClassifier.changedRange(from: [kept, removed, moved], to: [kept, added, movedTo]) == DateInterval(start: removed.start, end: movedTo.end))
    #expect(FootprintClassifier.changedRange(from: [kept], to: [kept]) == nil)
}

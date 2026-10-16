import Foundation
import LedgerDomain
import Testing

private func historyFix(_ day: Int, minute: Int = 0, latitude: Double = 31) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + minute * 60)), latitude: latitude, longitude: 121,
               accuracy: -1, source: .imported, segmentID: "\(day)-\(latitude)")
}

@Test func completeHistoryRecognizesATripBetweenSparseDailyRecords() throws {
    let home = (0..<120).filter { !(40..<45).contains($0) }.map { historyFix($0) }
    let trip = (40..<45).flatMap { day in
        [0, 60, 120].map { historyFix(day, minute: $0, latitude: 35) }
    }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: home + trip))
    #expect(results.filter { $0.fix.point.latitude == 31 }.allSatisfy { $0.scene == .everyday })
    #expect(results.filter { $0.fix.point.latitude == 35 }.allSatisfy { $0.scene == .trip })
    #expect(results.allSatisfy { $0.staySeconds == 0 && $0.role != .residence })
}

@Test func aSparseHomeSurvivesATemporaryAbsenceAndInputOrderDoesNotMatter() throws {
    let points = stride(from: 0, through: 180, by: 7).filter { !(60..<80).contains($0) }.map { historyFix($0) }
    let forward = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    let reverse = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points.reversed()))
    #expect(forward == reverse)
    #expect(forward.allSatisfy { $0.scene == .everyday && $0.staySeconds == 0 })
}

@Test func AFutureHomeDoesNotRewriteADistantEarlierVisit() throws {
    let oldHome = (0..<100).map { historyFix($0) }
    let earlyVisit = [historyFix(10, minute: 600, latitude: 35)]
    let newHome = (730..<830).map { historyFix($0, latitude: 35) }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: oldHome + earlyVisit + newHome))
    #expect(results.first { $0.fix == FootprintFix(earlyVisit[0]) }?.scene == .uncertain)
    #expect(results.filter { $0.fix.at.timeIntervalSince1970 >= 730 * 86_400 }.allSatisfy { $0.scene == .everyday })
}

@Test func sparseHighwaySamplesDoNotBecomeActivityAreas() throws {
    let road = stride(from: 0, through: 39, by: 3).flatMap { day in
        (0...6).map { step in
            var point = historyFix(day, minute: step * 10, latitude: 31 + Double(step) / 6)
            point.segmentID = "road-\(day)"
            return point
        }
    }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: road))
    #expect(results.allSatisfy { $0.scene == .uncertain && $0.role == .transit && $0.staySeconds == 0 })
}

@Test func aTripCanReturnToADifferentEstablishedDailyArea() throws {
    let daily = (0..<40).flatMap { day in
        [historyFix(day, latitude: 32), historyFix(day, minute: 600)]
    }
    let away = (40..<43).flatMap { day in
        [0, 60, 120].map { historyFix(day, minute: $0, latitude: 35) }
    }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: daily + away + [historyFix(43, latitude: 32)]))
    #expect(results.filter { $0.fix.point.latitude == 35 }.allSatisfy { $0.scene == .trip })
}

@Test func aLongContinuousCommuteBetweenDailyAreasRemainsDailyTransit() throws {
    let daily = (0..<40).flatMap { day in
        [historyFix(day), historyFix(day, minute: 600, latitude: 34)]
    }
    let road = (0...240).map { minute in
        TrackPoint(at: Date(timeIntervalSince1970: Double(40 * 86_400 + minute * 60)),
                   latitude: 31 + Double(minute) / 80, longitude: 121, accuracy: -1, source: .imported, segmentID: "road")
    }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: daily + road))
    #expect(results.filter { $0.fix.at.timeIntervalSince1970 >= 40 * 86_400 }.allSatisfy {
        $0.scene == .everyday && $0.role == .transit && $0.staySeconds == 0
    })
}

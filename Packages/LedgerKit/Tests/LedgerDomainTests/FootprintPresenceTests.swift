import Foundation
import LedgerDomain
import Testing

private func presence(_ day: Int, latitude: Double = 31, startHour: Int = 0) -> [TrackPoint] {
    (0..<7).map { step in
        TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + startHour * 3_600 + step * 1_800)),
                   latitude: latitude, longitude: 121 + Double(step % 2) * 0.005, accuracy: -1,
                   source: .imported, segmentID: "\(day)-\(latitude)")
    }
}

private var repeatedPresence: [TrackPoint] { stride(from: 0, through: 39, by: 3).flatMap { presence($0) } }

@Test func recurringMovementEstablishesAnAreaWithoutInventingStaysOrResidence() throws {
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: repeatedPresence))
    #expect(results.allSatisfy { $0.scene == .everyday })
    #expect(results.allSatisfy { $0.staySeconds == 0 && $0.role != .residence && $0.role != .routine })
}

@Test func aReturningExcursionDoesNotNeedSixHoursOfStationaryTime() throws {
    let points = repeatedPresence + presence(40, latitude: 35) + presence(41, latitude: 35) + presence(42)
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    let away = results.filter { $0.fix.point.latitude == 35 }
    #expect(!away.isEmpty && away.allSatisfy { $0.scene == .trip && $0.staySeconds == 0 })
    #expect(results.last?.scene == .everyday)
}

@Test func aSingleRemoteFixAndARecordingGapCannotBecomeAnExcursion() throws {
    let points = repeatedPresence + [presence(40, latitude: 35)[0]] + presence(41)
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    #expect(results.first { $0.fix.point.latitude == 35 }?.scene == .uncertain)
    let gap = repeatedPresence + presence(50, latitude: 35) + presence(51, latitude: 35) + presence(80)
    #expect(try FootprintClassifier.analyze(FootprintAnalysisInput(points: gap)).filter { $0.fix.point.latitude == 35 }.allSatisfy { $0.scene == .uncertain })
}

@Test func recurringCrossCityMovementStaysEveryday() throws {
    let points = (repeatedPresence + stride(from: 1, through: 40, by: 3).flatMap { presence($0, latitude: 35) }).sorted { $0.at < $1.at }
    #expect(try FootprintClassifier.analyze(FootprintAnalysisInput(points: points)).allSatisfy { $0.scene == .everyday })
}

@Test func aMonthAwayBetweenReturnsIsNotANewDailyArea() throws {
    let points = repeatedPresence + (40..<72).flatMap { presence($0, latitude: 35) } + stride(from: 72, through: 111, by: 3).flatMap { presence($0) }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    #expect(results.filter { $0.fix.point.latitude == 35 }.allSatisfy { $0.scene == .trip && $0.role != .residence })
}

@Test func repeatedSparseFixesEstablishAnAreaWithoutResidenceAndDeclaredTripsStayTrips() throws {
    let isolated = (0..<40).map { presence($0)[0] }
    #expect(try FootprintClassifier.analyze(FootprintAnalysisInput(points: isolated)).allSatisfy {
        $0.scene == .everyday && $0.role != .residence && $0.staySeconds == 0
    })
    let declared = Dictionary(uniqueKeysWithValues: repeatedPresence.map { (FootprintFix($0), FootprintContext.trip) })
    let input = FootprintAnalysisInput(points: repeatedPresence, contexts: declared)
    #expect(try FootprintClassifier.analyze(input).allSatisfy { $0.scene == .trip && $0.role != .routine && $0.role != .residence })
}

@Test func denseAndSparseSamplesBothRecognizeMovement() throws {
    for step in [6, 60] {
        let points = stride(from: 0, through: 1_800, by: step).map { second in
            TrackPoint(at: Date(timeIntervalSince1970: Double(second)), latitude: 31, longitude: 121 + Double(second) * 0.00001,
                       accuracy: -1, source: .imported, segmentID: "route")
        }
        let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
        #expect(results.allSatisfy { $0.role == .transit && $0.staySeconds == 0 })
    }
}

@Test func aMonthAtOneRemoteHotelDoesNotBecomeRoutine() throws {
    let hotel = (40..<72).flatMap { day in
        (0..<7).map { step in
            TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + step * 1_800)), latitude: 35, longitude: 121,
                       accuracy: -1, source: .imported, segmentID: "hotel-\(day)")
        }
    }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: repeatedPresence + hotel + presence(72)))
    #expect(results.filter { $0.fix.point.latitude == 35 }.allSatisfy { $0.scene == .trip && $0.role == .visit })
}

@Test func anEstablishedMoveEventuallyBecomesEveryday() throws {
    let points = repeatedPresence + (40..<120).flatMap { presence($0, latitude: 35) }
    let results = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    #expect(results.filter { $0.fix.at.timeIntervalSince1970 >= 101 * 86_400 }.allSatisfy { $0.scene == .everyday })
    #expect(results.allSatisfy { $0.staySeconds == 0 && $0.role != .residence })
}

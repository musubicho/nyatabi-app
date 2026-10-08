import Foundation
import LedgerDomain
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = tokyo
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
}

private func point(_ date: Date, _ latitude: Double, _ longitude: Double) -> TrackPoint {
    TrackPoint(at: date, latitude: latitude, longitude: longitude, accuracy: 20, source: .fine)
}

private func linger(_ day: Int, _ hour: Int, minutes: Int, _ spot: (Double, Double)) -> [TrackPoint] {
    stride(from: 0, through: minutes, by: 10).map { point(at(day, hour, $0), spot.0 + Double($0) * 0.000_01, spot.1) }
}

private func walk(_ day: Int, _ hour: Int, from: (Double, Double), to: (Double, Double)) -> [TrackPoint] {
    (1...4).map { step in
        let t = Double(step) / 5
        return point(at(day, hour, step * 5), from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t)
    }
}

private let spots = [(35.0094, 135.6672), (35.0170, 135.6737), (35.0394, 135.7292), (35.0050, 135.7649), (34.9671, 135.7727), (34.9949, 135.7850)]

private func day(_ day: Int, stops: Int) -> [TrackPoint] {
    (0..<stops).flatMap { index in
        linger(day, 8 + index * 2, minutes: 40, spots[index]) + (index + 1 < stops ? walk(day, 9 + index * 2, from: spots[index], to: spots[index + 1]) : [])
    }
}

@Test func eachDayBecomesAChapterWithItsBusiestStopsInOrder() {
    let points = day(20, stops: 6) + day(21, stops: 2)
    let board = RecapStoryboard.make(points: points, zone: tokyo, expenses: [RecapExpense(at: at(20, 18, 20), value: 12_400)])
    #expect(board.chapters.count == 2)
    #expect(board.chapters[0].stops.count == RecapStoryboard.maxStops)
    #expect(board.chapters[0].stops.contains { $0.stay.start == at(20, 18) && $0.expenses == [0] })
    #expect(board.chapters[0].stops.map(\.stay.start) == board.chapters[0].stops.map(\.stay.start).sorted())
    #expect(board.chapters[1].stops.count == 2)
}

@Test func cuesRunBackToBackFromOpeningToEnding() {
    let board = RecapStoryboard.make(points: day(20, stops: 3) + day(21, stops: 3), zone: tokyo, expenses: [])
    #expect(board.cues.first?.beat == .opening)
    #expect(board.cues.last?.beat == .ending)
    for (a, b) in zip(board.cues, board.cues.dropFirst()) { #expect(abs(a.end - b.start) < 0.000_1) }
    #expect(board.duration > 15 && board.duration < 60)
    let draws = board.cues.compactMap { if case .draw(0, let from, let to) = $0.beat { (from, to) } else { nil } }
    #expect(draws.first?.0 == Double(board.chapters[0].points.lowerBound))
    #expect(draws.last?.1 == Double(board.chapters[0].points.upperBound - 1))
}

@Test func longTripsMergeQuietDaysToStayUnderAMinute() {
    let points = (1...20).flatMap { day($0, stops: $0 % 5 == 0 ? 4 : 1) }
    let board = RecapStoryboard.make(points: points, zone: tokyo, expenses: [])
    #expect(board.chapters.count == RecapStoryboard.maxChapters)
    #expect(board.chapters.flatMap { Array($0.days) } == Array(0..<20))
    #expect(board.chapters.allSatisfy { $0.stops.count <= 2 })
    #expect(board.duration <= 62)
}

@Test func photoAtAStopIsShownAfterItAndOthersAreDropped() {
    let points = day(20, stops: 2)
    let photos = [
        RecapPhoto(id: "plain", at: at(20, 8, 20), latitude: spots[0].0, longitude: spots[0].1, score: 0.2),
        RecapPhoto(id: "best", at: at(20, 8, 25), latitude: spots[0].0, longitude: spots[0].1, score: 0.9),
        RecapPhoto(id: "receipt", at: at(20, 8, 26), score: 1, utility: true),
        RecapPhoto(id: "faraway", at: at(20, 10, 10), latitude: 35.68, longitude: 139.76, score: 1),
    ]
    let board = RecapStoryboard.make(points: points, zone: tokyo, expenses: [], photos: photos)
    #expect(board.chapters[0].stops[0].photos == ["best", "plain"])
    #expect(board.chapters[0].stops[0].photo == "best")
    #expect(board.chapters[0].stops[1].photo == nil)
    let beats = board.cues.map(\.beat)
    let stop = beats.firstIndex(of: .stop(chapter: 0, stop: 0))!
    #expect(beats[stop + 1] == .photo(chapter: 0, stop: 0))
}

@Test func photoWithoutLocationMatchesThroughTheTrackAndBurstsCollapse() {
    let photos = [
        RecapPhoto(id: "burst-1", at: at(20, 8, 10, 0), score: 0.3),
        RecapPhoto(id: "burst-2", at: at(20, 8, 10, 2), score: 0.8),
        RecapPhoto(id: "fav", at: at(20, 8, 30), favorite: true, score: 0.1),
    ]
    let board = RecapStoryboard.make(points: day(20, stops: 1), zone: tokyo, expenses: [], photos: photos)
    #expect(board.chapters[0].stops[0].photos == ["fav", "burst-2"])
}

@Test func excludedPhotoFallsBackToTheNextOne() {
    let photos = [RecapPhoto(id: "a", at: at(20, 8, 10), score: 0.9), RecapPhoto(id: "b", at: at(20, 8, 30), score: 0.5)]
    let board = RecapStoryboard.make(points: day(20, stops: 1), zone: tokyo, expenses: [], photos: photos, excluded: ["a"])
    #expect(board.chapters[0].stops[0].photo == "b")
}

@Test func atMostTwelvePhotosMakeTheCut() {
    let points = (1...5).flatMap { day($0, stops: 4) }
    let photos = (1...5).flatMap { day in (0..<4).map { RecapPhoto(id: "\(day)-\($0)", at: at(day, 8 + $0 * 2, 20), score: 0.5) } }
    let board = RecapStoryboard.make(points: points, zone: tokyo, expenses: [], photos: photos)
    #expect(board.photoCount == RecapStoryboard.maxPhotos)
}

@Test func cueLookupClampsToTheEnds() {
    let board = RecapStoryboard.make(points: day(20, stops: 2), zone: tokyo, expenses: [])
    #expect(board.cue(at: 0)?.cue.beat == .opening)
    #expect(board.cue(at: board.duration + 5)?.progress == 1)
}

@Test func overnightStaysAreCutFromTheVideo() {
    let hotel = spots[3]
    let night = stride(from: 20, through: 23, by: 1).map { point(at(20, $0), hotel.0, hotel.1) } + (0...7).map { point(at(21, $0), hotel.0 + 0.000_1, hotel.1) }
    let points = day(20, stops: 2) + night + day(21, stops: 2)
    #expect(RecapStoryboard.lodgings(points, zone: tokyo).count == 1)
    let hidden = RecapStoryboard.hidingLodgings(points, zone: tokyo)
    #expect(hidden.count == day(20, stops: 2).count + day(21, stops: 2).count)
    let board = RecapStoryboard.make(points: hidden, zone: tokyo, expenses: [])
    #expect(board.chapters.allSatisfy { $0.stops.allSatisfy { abs($0.stay.latitude - hotel.0) > 0.003 } })
}

@Test func onlyPhotosTakenAtAStayAreWorthScoring() {
    let photos = [
        RecapPhoto(id: "stop", at: at(20, 8, 20)),
        RecapPhoto(id: "walking", at: at(20, 9, 40)),
        RecapPhoto(id: "elsewhere", at: at(20, 10, 10), latitude: 35.68, longitude: 139.76),
        RecapPhoto(id: "night", at: at(20, 23)),
    ]
    #expect(RecapStoryboard.placed(photos, points: day(20, stops: 2), zone: tokyo).map(\.id) == ["stop"])
}

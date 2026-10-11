import Foundation

public struct RecapExpense: Hashable, Sendable {
    public var at: Date
    public var value: Int64

    public init(at: Date, value: Int64) {
        self.at = at
        self.value = value
    }
}

public struct RecapPhoto: Hashable, Sendable {
    public var id: String
    public var at: Date
    public var latitude: Double?
    public var longitude: Double?
    public var favorite: Bool
    public var score: Double
    public var utility: Bool

    public init(id: String, at: Date, latitude: Double? = nil, longitude: Double? = nil, favorite: Bool = false, score: Double = 0, utility: Bool = false) {
        self.id = id
        self.at = at
        self.latitude = latitude
        self.longitude = longitude
        self.favorite = favorite
        self.score = score
        self.utility = utility
    }
}

public struct RecapStop: Hashable, Sendable {
    public var stay: TrailStay
    public var expenses: [Int]
    public var photos: [String]
    public var photo: String?
    public var score: Double
}

public struct RecapChapter: Hashable, Sendable {
    public var days: ClosedRange<Int>
    public var points: Range<Int>
    public var meters: Double
    public var stops: [RecapStop]
}

public enum RecapBeat: Hashable, Sendable {
    case opening
    case overview(chapter: Int)
    case draw(chapter: Int, from: Double, to: Double)
    case stop(chapter: Int, stop: Int)
    case photo(chapter: Int, stop: Int)
    case settle(chapter: Int)
    case ending
}

public struct RecapCue: Hashable, Sendable {
    public var beat: RecapBeat
    public var start: TimeInterval
    public var duration: TimeInterval

    public var end: TimeInterval { start + duration }
}

public struct RecapStoryboard: Hashable, Sendable {
    public static let maxChapters = 12
    public static let maxStops = 4
    public static let maxPhotos = 12
    public static let photoWindow: TimeInterval = 10 * 60
    public static let photoRadius: Double = 500
    public static let photoStray: Double = 2_000
    public static let burstWindow: TimeInterval = 5

    public static let openingLength: TimeInterval = 2.2
    public static let endingLength: TimeInterval = 3.6
    public static let overviewLength: TimeInterval = 0.9
    public static let stopLength: TimeInterval = 0.6
    public static let photoLength: TimeInterval = 1.2
    public static let settleLength: TimeInterval = 0.6

    public var chapters: [RecapChapter]
    public var cues: [RecapCue]

    public var duration: TimeInterval { cues.last?.end ?? 0 }
    public var photoCount: Int { chapters.reduce(0) { $0 + $1.stops.filter { $0.photo != nil }.count } }

    public func cue(at time: TimeInterval) -> (cue: RecapCue, progress: Double)? {
        guard let cue = cues.first(where: { time < $0.end }) ?? cues.last else { return nil }
        return (cue, min(1, max(0, (time - cue.start) / cue.duration)))
    }

    public static func make(points: [TrackPoint], zone: TimeZone, expenses: [RecapExpense], photos: [RecapPhoto] = [],
                            excluded: Set<String> = []) -> RecapStoryboard {
        let days = TrailRecap.days(points, in: zone)
        let topSpend = Double(max(1, expenses.map(\.value).max() ?? 1))
        var chapters = days.indices.map { index in
            let day = days[index]
            let stays = TrailRecap.stays(points, in: day.points)
            let stops = stays.map { stop($0, points: points, expenses: expenses, photos: photos, excluded: excluded, topSpend: topSpend) }
            return RecapChapter(days: index...index, points: day.points, meters: day.meters, stops: stops)
        }
        while chapters.count > maxChapters {
            let weights = chapters.map(weight)
            let pairs: [Double] = zip(weights, weights.dropFirst()).map { $0 + $1 }
            guard let merge = pairs.indices.min(by: { pairs[$0] < pairs[$1] }) else { break }
            let next = chapters.remove(at: merge + 1)
            chapters[merge].days = chapters[merge].days.lowerBound...next.days.upperBound
            chapters[merge].points = chapters[merge].points.lowerBound..<next.points.upperBound
            chapters[merge].meters += next.meters
            chapters[merge].stops += next.stops
        }
        let stops = chapters.count > 8 ? 2 : chapters.count > 5 ? 3 : maxStops
        chapters = chapters.map { chapter in
            var chapter = chapter
            chapter.stops = Array(chapter.stops.sorted { $0.score > $1.score }.prefix(stops)).sorted { $0.stay.start < $1.stay.start }
            return chapter
        }
        limitPhotos(&chapters)
        return RecapStoryboard(chapters: chapters, cues: cues(chapters))
    }

    public static func placed(_ photos: [RecapPhoto], points: [TrackPoint], zone: TimeZone) -> [RecapPhoto] {
        let stays = TrailRecap.days(points, in: zone).flatMap { TrailRecap.stays(points, in: $0.points) }
        var ids: Set<String> = []
        for stay in stays {
            let window = stay.start.addingTimeInterval(-photoWindow)...stay.end.addingTimeInterval(photoWindow)
            ids.formUnion(matches(photos.filter { window.contains($0.at) && !ids.contains($0.id) }, stay: stay, points: points, keepsBursts: true).map(\.id))
        }
        return photos.filter { ids.contains($0.id) }
    }

    public static let lodgingRadius: Double = 400

    public static func lodgings(_ points: [TrackPoint], zone: TimeZone) -> [TrailStay] {
        TrailRecap.stays(points, in: points.indices).filter { LocalClock.string($0.start, in: zone) != LocalClock.string($0.end, in: zone) }
    }

    public static func hidingLodgings(_ points: [TrackPoint], zone: TimeZone) -> [TrackPoint] {
        let spots = lodgings(points, zone: zone).map {
            TrackPoint(at: $0.start, latitude: $0.latitude, longitude: $0.longitude, accuracy: 0, source: .fine)
        }
        return points.filter { point in spots.allSatisfy { TrailRecap.meters($0, point) > lodgingRadius } }
    }

    private static func weight(_ chapter: RecapChapter) -> Double {
        chapter.stops.map(\.score).sorted(by: >).prefix(maxStops).reduce(0, +)
    }

    private static func stop(_ stay: TrailStay, points: [TrackPoint], expenses: [RecapExpense], photos: [RecapPhoto],
                             excluded: Set<String>, topSpend: Double) -> RecapStop {
        let window = stay.start.addingTimeInterval(-photoWindow)...stay.end.addingTimeInterval(photoWindow)
        let spent = expenses.indices.filter { window.contains(expenses[$0].at) }
        let candidates = matches(photos.filter { !excluded.contains($0.id) && window.contains($0.at) }, stay: stay, points: points)
        let spend = spent.reduce(0) { $0 + Double(expenses[$1].value) }
        let score = stay.duration / 3_600 + 2 * spend / topSpend + (candidates.isEmpty ? 0 : 1.5)
        return RecapStop(stay: stay, expenses: spent, photos: candidates.map(\.id), photo: candidates.first?.id, score: score)
    }

    private static func matches(_ photos: [RecapPhoto], stay: TrailStay, points: [TrackPoint], keepsBursts: Bool = false) -> [RecapPhoto] {
        let center = TrackPoint(at: stay.start, latitude: stay.latitude, longitude: stay.longitude, accuracy: 0, source: .fine)
        let placed = photos.filter { photo in
            guard !photo.utility, let track = nearest(points, to: photo.at) else { return false }
            guard let latitude = photo.latitude, let longitude = photo.longitude else {
                return TrailRecap.meters(track, center) <= photoRadius
            }
            let spot = TrackPoint(at: photo.at, latitude: latitude, longitude: longitude, accuracy: 0, source: .fine)
            return TrailRecap.meters(spot, center) <= photoRadius && TrailRecap.meters(spot, track) <= photoStray
        }
        if keepsBursts { return placed }
        var kept: [RecapPhoto] = []
        for photo in placed.sorted(by: { $0.at < $1.at }) {
            if let last = kept.last, photo.at.timeIntervalSince(last.at) < burstWindow {
                if rank(photo, last) { kept[kept.count - 1] = photo }
            } else {
                kept.append(photo)
            }
        }
        return kept.sorted(by: rank)
    }

    private static func rank(_ a: RecapPhoto, _ b: RecapPhoto) -> Bool {
        a.favorite != b.favorite ? a.favorite : a.score > b.score
    }

    private static func nearest(_ points: [TrackPoint], to date: Date) -> TrackPoint? {
        points.min { abs($0.at.timeIntervalSince(date)) < abs($1.at.timeIntervalSince(date)) }
    }

    private static func limitPhotos(_ chapters: inout [RecapChapter]) {
        let ranked = chapters.indices.flatMap { chapter in
            chapters[chapter].stops.indices.filter { chapters[chapter].stops[$0].photo != nil }.map { (chapter, $0) }
        }
        .sorted { chapters[$0.0].stops[$0.1].score > chapters[$1.0].stops[$1.1].score }
        for (chapter, stop) in ranked.dropFirst(maxPhotos) { chapters[chapter].stops[stop].photo = nil }
    }

    private static func cues(_ chapters: [RecapChapter]) -> [RecapCue] {
        var cues: [RecapCue] = []
        var clock: TimeInterval = 0
        func add(_ beat: RecapBeat, _ duration: TimeInterval) {
            cues.append(RecapCue(beat: beat, start: clock, duration: duration))
            clock += duration
        }
        let budget = min(7, max(4.5, 48 / Double(max(1, chapters.count))))
        add(.opening, openingLength)
        for (index, chapter) in chapters.enumerated() {
            add(.overview(chapter: index), overviewLength)
            let holds = Double(chapter.stops.count) * stopLength + Double(chapter.stops.filter { $0.photo != nil }.count) * photoLength
            let drawing = max(1.6, budget - overviewLength - settleLength - holds)
            let first = Double(chapter.points.lowerBound), last = Double(chapter.points.upperBound - 1)
            let marks = chapter.stops.map { Double($0.stay.points.lowerBound) } + [last]
            let span = max(1, last - first)
            var from = first
            for (stopIndex, mark) in marks.enumerated() {
                let share = (mark - from) / span
                if mark > from { add(.draw(chapter: index, from: from, to: mark), max(0.25, drawing * share)) }
                from = mark
                guard stopIndex < chapter.stops.count else { break }
                add(.stop(chapter: index, stop: stopIndex), stopLength)
                if chapter.stops[stopIndex].photo != nil { add(.photo(chapter: index, stop: stopIndex), photoLength) }
            }
            add(.settle(chapter: index), settleLength)
        }
        add(.ending, endingLength)
        return cues
    }
}

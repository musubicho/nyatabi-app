import Foundation

public struct FootprintSegment: Hashable, Sendable {
    public enum Kind: Sendable { case stay, move, gap }

    public var kind: Kind
    public var range: DateInterval
    public var center: GeoPoint
    public var scene: FootprintScene
    public var role: FootprintRole
    public var evidence: FootprintEvidence

    public var isUndetermined: Bool { kind == .stay && scene == .uncertain }

    public init(kind: Kind, range: DateInterval, center: GeoPoint, scene: FootprintScene, role: FootprintRole, evidence: FootprintEvidence) {
        self.kind = kind
        self.range = range
        self.center = center
        self.scene = scene
        self.role = role
        self.evidence = evidence
    }
}

public enum FootprintTimeline {
    public static let gap: TimeInterval = 30 * 60

    public static func make(_ assessments: [FootprintAssessment]) -> [FootprintSegment] {
        var segments: [FootprintSegment] = [], longest: [TimeInterval] = []
        for value in assessments.sorted(by: { $0.fix.at < $1.fix.at }) {
            let kind: FootprintSegment.Kind = value.staySeconds > 0 ? .stay : .move
            let end = value.fix.at.addingTimeInterval(value.staySeconds)
            if let last = segments.last, value.fix.at.timeIntervalSince(last.range.end) > gap {
                segments.append(FootprintSegment(kind: .gap, range: DateInterval(start: last.range.end, end: value.fix.at), center: value.center,
                                                 scene: .uncertain, role: .uncertain, evidence: .insufficient))
                longest.append(0)
            }
            if let last = segments.last, last.kind == kind, kind == .move || last.center == value.center {
                segments[segments.count - 1].range = DateInterval(start: last.range.start, end: max(last.range.end, end))
                if value.staySeconds > longest[longest.count - 1] {
                    longest[longest.count - 1] = value.staySeconds
                    segments[segments.count - 1].scene = value.scene
                    segments[segments.count - 1].role = value.role
                    segments[segments.count - 1].evidence = value.evidence
                }
            } else {
                segments.append(FootprintSegment(kind: kind, range: DateInterval(start: value.fix.at, end: end), center: value.center,
                                                 scene: value.scene, role: value.role, evidence: value.evidence))
                longest.append(value.staySeconds)
            }
        }
        return segments
    }

    // The stays touching the window, newest first; more says older ones were cut.
    public static func recall(_ assessments: [FootprintAssessment], in window: DateInterval, limit: Int = 20) -> (stays: [FootprintSegment], more: Bool) {
        let stays = make(assessments).filter { $0.kind == .stay && $0.range.end > window.start && $0.range.start < window.end }.reversed()
        return (Array(stays.prefix(limit)), stays.count > limit)
    }
}

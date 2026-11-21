import Foundation

public enum MotionKind: Hashable, Sendable {
    case foot, cycle, still, vehicle, unknown

    var isSelfPowered: Bool { self == .foot || self == .cycle }
}

public struct MotionSample: Hashable, Sendable {
    public var kind: MotionKind
    public var startDate: Date

    public init(kind: MotionKind, startDate: Date) {
        self.kind = kind
        self.startDate = startDate
    }
}

public enum FootprintAutoFine {
    public static let onAfter: TimeInterval = 3 * 60
    public static let offAfter: TimeInterval = 5 * 60

    public static func decide(samples: [MotionSample], wasFine: Bool, now: Date) -> Bool {
        let ordered = samples.sorted { $0.startDate < $1.startDate }
        guard let last = ordered.last else { return wasFine }
        if wasFine {
            guard !last.kind.isSelfPowered, last.kind != .unknown else { return true }
            let since = trailingStart(ordered) { !$0.isSelfPowered && $0 != .unknown }
            return now.timeIntervalSince(since) < offAfter
        }
        guard last.kind.isSelfPowered else { return false }
        return now.timeIntervalSince(trailingStart(ordered, \.isSelfPowered)) >= onAfter
    }

    private static func trailingStart(_ ordered: [MotionSample], _ matches: (MotionKind) -> Bool) -> Date {
        var start = ordered[ordered.count - 1].startDate
        for sample in ordered.reversed() {
            guard matches(sample.kind) else { break }
            start = sample.startDate
        }
        return start
    }
}

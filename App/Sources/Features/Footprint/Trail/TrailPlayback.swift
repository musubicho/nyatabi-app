import LedgerDomain
import QuartzCore
import SwiftUI

@MainActor @Observable
final class TrailPlayback {
    let trip: TrailTrip
    var motion: TrailMotion { didSet { if motion != oldValue { keys = Self.keys(trip, motion) } } }
    var progress = 0.0
    var speed = 1.0
    private(set) var isPlaying = false
    private(set) var keys: [Double]
    let stays: [TrailStay]
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTick: CFTimeInterval?

    static let speeds = [0.5, 1, 2, 4]
    private static let fullLength: TimeInterval = 36

    init(trip: TrailTrip, motion: TrailMotion = .drawOn) {
        self.trip = trip
        self.motion = motion
        keys = Self.keys(trip, motion)
        stays = TrailRecap.stays(trip.points, in: trip.points.indices)
        #if DEBUG
        if PromoScene.launched != nil { speed = 4 }
        #endif
    }

    // Saver tracks sit silent for hours; capping each step keeps nights and gaps from eating the timeline.
    private static func keys(_ trip: TrailTrip, _ motion: TrailMotion) -> [Double] {
        let points = trip.points
        guard points.count > 1 else { return points.map { _ in 0 } }
        var total = 0.0
        var keys = [0.0]
        for index in points.indices.dropFirst() {
            let a = points[index - 1], b = points[index]
            if motion == .realTime {
                total += min(b.at.timeIntervalSince(a.at), 20 * 60)
            } else {
                total += TrailRecap.isBreak(a, b) ? 600 : TrailRecap.meters(a, b)
            }
            keys.append(total)
        }
        return keys.map { $0 / max(total, 1) }
    }

    func index(at progress: Double) -> Double {
        guard keys.count > 1 else { return 0 }
        let target = min(max(progress, 0), 1)
        var low = 0, high = keys.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if keys[mid] <= target { low = mid } else { high = mid }
        }
        let span = keys[high] - keys[low]
        return Double(low) + (span > 0 ? (target - keys[low]) / span : 0)
    }

    var head: Double { index(at: progress) }
    var tailStart: Double? { motion == .comet ? index(at: progress - 0.06) : nil }

    var headTime: Date {
        let head = head, lower = Int(head.rounded(.down)), upper = min(lower + 1, trip.points.count - 1)
        let a = trip.points[lower].at, b = trip.points[upper].at
        return a.addingTimeInterval(b.timeIntervalSince(a) * (head - Double(lower)))
    }

    var dayIndex: Int { trip.dayIndex(of: Int(head.rounded(.down))) }

    func progress(ofPoint index: Int) -> Double { keys[min(max(index, 0), keys.count - 1)] }

    var currentExpense: TrailExpense? {
        let now = headTime
        return trip.expenses.last { $0.at <= now && now.timeIntervalSince($0.at) < 40 * 60 }
    }

    var currentStay: TrailStay? {
        let head = Int(head.rounded(.down))
        return stays.first { $0.points.contains(head) }
    }

    func frame(style: TrailLineStyle, showsRemaining: Bool = true) -> TrailFrame {
        TrailFrame(style: style, head: head, tailStart: tailStart, showsRemaining: showsRemaining)
    }

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        if progress >= 1 { progress = 0 }
        isPlaying = true
        lastTick = nil
        let link = CADisplayLink(target: LinkTarget { [weak self] link in MainActor.assumeIsolated { self?.tick(link) } }, selector: #selector(LinkTarget.step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func pause() {
        isPlaying = false
        link?.invalidate()
        link = nil
    }

    func seek(_ value: Double) {
        progress = min(max(value, 0), 1)
    }

    func skip(forward: Bool) {
        let marks = stays.map { progress(ofPoint: $0.points.lowerBound) } + trip.days.map { progress(ofPoint: $0.points.lowerBound) }
        let target = forward ? marks.filter { $0 > progress + 0.001 }.min() ?? 1 : marks.filter { $0 < progress - 0.01 }.max() ?? 0
        seek(target)
    }

    private func tick(_ link: CADisplayLink) {
        defer { lastTick = link.timestamp }
        guard let lastTick else { return }
        progress = min(1, progress + (link.timestamp - lastTick) * speed / Self.fullLength)
        if progress >= 1 { pause() }
    }
}

private final class LinkTarget: NSObject {
    let action: (CADisplayLink) -> Void

    init(_ action: @escaping (CADisplayLink) -> Void) {
        self.action = action
    }

    @objc func step(_ link: CADisplayLink) { action(link) }
}

import LedgerDomain
import UIKit

enum DayTimelineLayout {
    struct Bar: Equatable {
        var index: Int
        var x: Double
        var width: Double
    }

    static let todayWindow: TimeInterval = 4 * 3_600

    static func span(segments: [DateInterval], day: DateInterval, now: Date) -> DateInterval {
        if day.contains(now) { return DateInterval(start: day.start, end: max(day.start, now)) }
        guard let first = segments.map(\.start).min(), let last = segments.map(\.end).max(), first < last else { return day }
        return DateInterval(start: max(first, day.start), end: min(last, day.end))
    }

    static func visibleFraction(span: DateInterval, today: Bool) -> Double {
        guard today, span.duration > todayWindow else { return 1 }
        return todayWindow / span.duration
    }

    static func isNewSpan(old: DateInterval, new: DateInterval) -> Bool {
        old.start != new.start
    }

    static func bars(_ segments: [DateInterval], span: DateInterval) -> [Bar] {
        guard span.duration > 0 else { return [] }
        return segments.enumerated().compactMap { index, range in
            let start = max(range.start, span.start), end = min(range.end, span.end)
            guard start < end else { return nil }
            return Bar(index: index, x: start.timeIntervalSince(span.start) / span.duration, width: end.timeIntervalSince(start) / span.duration)
        }
    }
}

final class FootprintDayTimelineView: UIView {
    var onSelect: (Int) -> Void = { _ in }
    var playhead: Date? { didSet { setNeedsLayout() } }

    private let scroll = UIScrollView()
    private let track = UIView()
    private let nowLine = UIView()
    private let playheadLine = UIView()
    private var bars: [(DayTimelineLayout.Bar, UIButton, String?)] = []
    private var ticks: [(Date, UILabel)] = []
    private var span = DateInterval()
    private var visible = 1.0
    private var now: Date?
    private var pinnedToEnd = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = false
        scroll.clipsToBounds = false
        addSubview(scroll)
        track.backgroundColor = .tertiarySystemFill.withAlphaComponent(0.5)
        track.layer.cornerRadius = 7
        track.layer.cornerCurve = .continuous
        scroll.addSubview(track)
        nowLine.backgroundColor = .systemBlue
        playheadLine.backgroundColor = .label
        playheadLine.layer.cornerRadius = 1.5
        scroll.addSubview(nowLine)
        scroll.addSubview(playheadLine)
        accessibilityIdentifier = "footprint-day-timeline"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 48) }

    func update(_ segments: [FootprintSegment], span: DateInterval, visibleFraction: Double, now: Date?, selected: Int?) {
        let changedSpan = DayTimelineLayout.isNewSpan(old: self.span, new: span)
        self.span = span
        self.now = now
        visible = max(0.05, min(1, visibleFraction))
        for (_, button, _) in bars { button.removeFromSuperview() }
        bars = DayTimelineLayout.bars(segments.map(\.range), span: span).map { bar in
            let button = UIButton(type: .custom)
            let segment = segments[bar.index]
            let label = DayTimelineLayout.showsLabel(kind: segment.kind, duration: segment.range.duration) ? segment.presetTitle : nil
            style(button, segment, selected: bar.index == selected)
            button.addAction(UIAction { [weak self] _ in self?.onSelect(bar.index) }, for: .primaryActionTriggered)
            button.accessibilityLabel = Self.accessibilityLabel(segment)
            button.accessibilityIdentifier = "footprint-timeline-\(bar.index)"
            scroll.insertSubview(button, aboveSubview: track)
            return (bar, button, label)
        }
        rebuildTicks()
        if changedSpan { pinnedToEnd = true }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        let width = bounds.width / visible, barHeight: CGFloat = 26
        scroll.contentSize = CGSize(width: width, height: bounds.height)
        track.frame = CGRect(x: 0, y: 0, width: width, height: barHeight)
        for (bar, button, label) in bars {
            let frame = CGRect(x: width * bar.x, y: 0, width: max(3, width * bar.width), height: barHeight)
            button.frame = button.tag == 1 ? frame.insetBy(dx: 0, dy: 11) : frame
            let fits = label.map { ($0 as NSString).size(withAttributes: [.font: Self.labelFont]).width + 10 <= frame.width } ?? false
            button.setTitle(fits ? label : nil, for: .normal)
        }
        place(nowLine, at: now, width: width, height: barHeight + 6, thickness: 2)
        place(playheadLine, at: playhead, width: width, height: barHeight + 10, thickness: 3)
        for (date, label) in ticks {
            label.sizeToFit()
            let x = width * date.timeIntervalSince(span.start) / max(span.duration, 1)
            label.frame.origin = CGPoint(x: min(max(0, x - label.bounds.width / 2), width - label.bounds.width), y: barHeight + 6)
        }
        if pinnedToEnd {
            scroll.contentOffset.x = max(0, width - bounds.width)
            pinnedToEnd = false
        }
    }

    func reveal(_ date: Date) {
        let width = bounds.width / visible
        let x = width * date.timeIntervalSince(span.start) / max(span.duration, 1)
        guard x < scroll.contentOffset.x || x > scroll.contentOffset.x + bounds.width else { return }
        scroll.setContentOffset(CGPoint(x: min(max(0, x - bounds.width / 2), max(0, width - bounds.width)), y: 0), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func place(_ line: UIView, at date: Date?, width: CGFloat, height: CGFloat, thickness: CGFloat) {
        guard let date, span.duration > 0, span.contains(date) || date == span.end else { line.isHidden = true; return }
        line.isHidden = false
        let x = width * date.timeIntervalSince(span.start) / span.duration
        line.frame = CGRect(x: x - thickness / 2, y: (26 - height) / 2, width: thickness, height: height)
    }

    private func style(_ button: UIButton, _ segment: FootprintSegment, selected: Bool) {
        button.tag = segment.kind == .gap ? 1 : 0
        button.layer.cornerRadius = segment.kind == .gap ? 2 : 4
        button.layer.cornerCurve = .continuous
        button.backgroundColor = switch segment.kind {
        case .move: .accent
        case .stay: .accent.withAlphaComponent(0.2)
        case .gap: .tertiaryLabel
        }
        button.titleLabel?.font = Self.labelFont
        button.titleLabel?.lineBreakMode = .byClipping
        button.setTitleColor(.accent, for: .normal)
        button.layer.borderWidth = selected ? 2 : 0
        button.layer.borderColor = UIColor.label.cgColor
    }

    private func rebuildTicks() {
        for (_, label) in ticks { label.removeFromSuperview() }
        ticks = []
        guard span.duration > 0 else { ticks = []; return }
        let step: TimeInterval = span.duration > 8 * 3_600 ? 3 * 3_600 : 3_600
        var calendar = Calendar.current
        calendar.timeZone = .current
        var date = calendar.dateInterval(of: .hour, for: span.start)?.end ?? span.start
        var dates: [Date] = []
        while date < span.end { dates.append(date); date = date.addingTimeInterval(step) }
        ticks = dates.map { date in
            let label = UILabel()
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabel
            label.text = date.formatted(date: .omitted, time: .shortened)
            label.isAccessibilityElement = false
            scroll.addSubview(label)
            return (date, label)
        }
    }

    private static let labelFont = UIFont.systemFont(ofSize: 11, weight: .semibold)

    private static func accessibilityLabel(_ segment: FootprintSegment) -> String {
        let time = segment.range.start.formatted(date: .omitted, time: .shortened) + "–" + segment.range.end.formatted(date: .omitted, time: .shortened)
        let kind = switch segment.kind {
        case .stay: String(localized: "Stay")
        case .move: String(localized: "Moving")
        case .gap: String(localized: "No record")
        }
        return "\(kind), \(time)"
    }
}

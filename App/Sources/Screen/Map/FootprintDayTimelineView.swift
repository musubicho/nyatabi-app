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

    private static let barHeight: CGFloat = 26
    private let scroll = UIScrollView()
    private let track = UIView()
    private let ring = CALayer()
    private let ringGap = CALayer()
    private let nowLine = UIView()
    private let playheadLine = UIView()
    private var bars: [(DayTimelineLayout.Bar, UIButton)] = []
    private var ticks: [(Date, UILabel)] = []
    private var span = DateInterval()
    private var visible = 1.0
    private var now: Date?
    private var selected: Int?
    private var pinnedToEnd = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = false
        addSubview(scroll)
        track.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        track.layer.cornerRadius = 7
        track.layer.cornerCurve = .continuous
        track.clipsToBounds = true
        scroll.addSubview(track)
        for layer in [ringGap, ring] {
            layer.cornerRadius = 6
            layer.cornerCurve = .continuous
            layer.borderWidth = 2
            scroll.layer.addSublayer(layer)
        }
        nowLine.backgroundColor = .systemBlue
        nowLine.layer.cornerRadius = 1
        playheadLine.backgroundColor = .label
        playheadLine.layer.cornerRadius = 1.5
        scroll.addSubview(nowLine)
        scroll.addSubview(playheadLine)
        accessibilityIdentifier = "footprint-day-timeline"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.barHeight + 18) }

    func update(_ segments: [FootprintSegment], span: DateInterval, visibleFraction: Double, now: Date?, selected: Int?) {
        let changedSpan = DayTimelineLayout.isNewSpan(old: self.span, new: span)
        self.span = span
        self.now = now
        self.selected = selected
        visible = max(0.05, min(1, visibleFraction))
        for (_, button) in bars { button.removeFromSuperview() }
        bars = DayTimelineLayout.bars(segments.map(\.range), span: span).map { bar in
            let button = UIButton(type: .custom)
            let segment = segments[bar.index]
            style(button, segment, selected: bar.index == selected)
            button.addAction(UIAction { [weak self] _ in self?.onSelect(bar.index) }, for: .primaryActionTriggered)
            button.accessibilityLabel = Self.accessibilityLabel(segment)
            button.accessibilityIdentifier = "footprint-timeline-\(bar.index)"
            if bar.index == selected { button.accessibilityTraits.insert(.selected) }
            track.addSubview(button)
            return (bar, button)
        }
        rebuildTicks()
        if changedSpan { pinnedToEnd = true }
        setNeedsLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        let width = bounds.width / visible, height = Self.barHeight
        scroll.contentSize = CGSize(width: width, height: bounds.height)
        track.frame = CGRect(x: 0, y: 0, width: width, height: height)
        var selectedFrame: CGRect?
        for (bar, button) in bars {
            let frame = CGRect(x: width * bar.x, y: 0, width: max(3, width * bar.width), height: height)
            button.frame = button.tag == 1 ? frame.insetBy(dx: 0, dy: 11) : frame
            if bar.index == selected { selectedFrame = frame }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.borderColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
        ringGap.borderColor = UIColor.cardBackground.resolvedColor(with: traitCollection).cgColor
        ring.isHidden = selectedFrame == nil
        ringGap.isHidden = selectedFrame == nil
        if let selectedFrame {
            ring.frame = selectedFrame.insetBy(dx: -4, dy: -4)
            ringGap.frame = selectedFrame.insetBy(dx: -2, dy: -2)
        }
        CATransaction.commit()
        place(nowLine, at: now, width: width, extra: 4, thickness: 2)
        place(playheadLine, at: playhead, width: width, extra: 10, thickness: 3)
        for (date, label) in ticks {
            label.sizeToFit()
            let x = width * date.timeIntervalSince(span.start) / max(span.duration, 1)
            label.frame.origin = CGPoint(x: min(max(0, x - label.bounds.width / 2), width - label.bounds.width), y: height + 5)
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

    private func place(_ line: UIView, at date: Date?, width: CGFloat, extra: CGFloat, thickness: CGFloat) {
        guard let date, span.duration > 0, span.contains(date) || date == span.end else { line.isHidden = true; return }
        line.isHidden = false
        let x = min(max(thickness / 2, width * date.timeIntervalSince(span.start) / span.duration), width - thickness / 2)
        line.frame = CGRect(x: x - thickness / 2, y: -extra / 2, width: thickness, height: Self.barHeight + extra)
    }

    private func style(_ button: UIButton, _ segment: FootprintSegment, selected: Bool) {
        button.tag = segment.kind == .gap ? 1 : 0
        button.layer.cornerCurve = .continuous
        switch segment.kind {
        case .move:
            button.backgroundColor = .accent
            button.layer.cornerRadius = 4
        case .stay:
            button.backgroundColor = selected ? UIColor.accent.withAlphaComponent(0.18) : UIColor.kin.withAlphaComponent(0.22)
            button.layer.cornerRadius = selected ? 4 : 0
        case .gap:
            button.backgroundColor = .tertiaryLabel
            button.layer.cornerRadius = 0
        }
    }

    private func rebuildTicks() {
        for (_, label) in ticks { label.removeFromSuperview() }
        ticks = []
        guard span.duration > 0 else { return }
        let step: TimeInterval = span.duration > 8 * 3_600 ? 3 * 3_600 : 3_600
        var date = Calendar.current.dateInterval(of: .hour, for: span.start)?.end ?? span.start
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

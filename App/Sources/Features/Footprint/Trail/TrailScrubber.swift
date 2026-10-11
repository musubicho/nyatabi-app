import LedgerDomain
import SwiftUI

struct TrailScrubber: View {
    let playback: TrailPlayback

    private struct Span: Identifiable {
        var id: Int
        var start: Double
        var end: Double
    }

    var body: some View {
        let stays = playback.stays.enumerated().map { Span(id: $0.offset, start: playback.progress(ofPoint: $0.element.points.lowerBound), end: playback.progress(ofPoint: $0.element.points.upperBound)) }
        let days = playback.trip.days.enumerated().map { Span(id: $0.offset, start: playback.progress(ofPoint: $0.element.points.lowerBound), end: playback.progress(ofPoint: $0.element.points.upperBound - 1)) }
        let segments = TrailDaySegments(boundaries: days.dropFirst().map(\.start))
        let progress = playback.progress
        let current = playback.dayIndex
        let labeled = days.filter { $0.id == current || days.count <= 4 }
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.kin.opacity(0.14))
                        Rectangle().fill(Color.kin).frame(width: width * progress)
                    }
                    .frame(height: 6)
                    .mask(segments)
                    ZStack(alignment: .leading) {
                        ForEach(stays) { stay in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.kin.opacity(stay.start <= progress ? 1 : 0.32))
                                .frame(width: max(3, width * (stay.end - stay.start)))
                                .offset(x: width * stay.start)
                        }
                    }
                    .frame(width: width, height: 12, alignment: .leading)
                    .mask(segments)
                    Capsule()
                        .fill(Color.primary)
                        .overlay(Capsule().strokeBorder(Color.cardBackground, lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .frame(width: 6, height: 28)
                        .offset(x: width * progress - 3)
                }
                .frame(height: 28)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    playback.pause()
                    playback.seek(value.location.x / max(width, 1))
                })
            }
            .frame(height: 28)
            TrailDayLabels(centers: labeled.map { ($0.start + $0.end) / 2 }) {
                ForEach(labeled) { day in
                    Text(label(day.id, current: day.id == current))
                        .font(.caption.weight(day.id == current ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(day.id == current ? .primary : .secondary)
                }
            }
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { playback.progress }, set: { playback.seek($0) })) { Text("Replay Position") }
        }
    }

    private func label(_ day: Int, current: Bool) -> String {
        let date = shortDate(playback.trip.days[day])
        return current ? "\(date) · \(playback.trip.clock(playback.headTime))" : date
    }

    private func shortDate(_ day: TrailDay) -> String {
        guard let date = LocalClock.instant(day.date, "12:00", playback.trip.timeZone.identifier) else { return day.date }
        var style = Date.FormatStyle.dateTime.month(.defaultDigits).day()
        style.timeZone = playback.trip.timeZone
        return date.formatted(style)
    }
}

private struct TrailDaySegments: Shape {
    var boundaries: [Double]
    var gap: CGFloat = 4

    func path(in rect: CGRect) -> Path {
        let edges = [rect.minX] + boundaries.map { rect.minX + rect.width * $0 } + [rect.maxX]
        var path = Path()
        for index in edges.indices.dropLast() {
            let lead = edges[index] + (index == 0 ? 0 : gap / 2)
            let trail = edges[index + 1] - (index + 1 == edges.count - 1 ? 0 : gap / 2)
            let radius = min(rect.height / 2, 3)
            path.addRoundedRect(in: CGRect(x: lead, y: rect.minY, width: max(0, trail - lead), height: rect.height),
                                cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        }
        return path
    }
}

private struct TrailDayLabels: Layout {
    var centers: [Double]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, center) in zip(subviews, centers) {
            let half = subview.sizeThatFits(.unspecified).width / 2
            let x = min(max(bounds.minX + bounds.width * center, bounds.minX + half), bounds.maxX - half)
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: .unspecified)
        }
    }
}

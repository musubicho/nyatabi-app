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
        let progress = playback.progress
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.kin.opacity(0.14)).frame(height: 6)
                    Capsule().fill(Color.kin).frame(width: max(6, width * progress), height: 6)
                    ForEach(stays) { stay in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.kin.opacity(stay.start <= progress ? 1 : 0.32))
                            .frame(width: max(3, width * (stay.end - stay.start)), height: 12)
                            .offset(x: width * stay.start)
                    }
                    ForEach(days.dropFirst()) { day in
                        Rectangle().fill(Color(uiColor: .separator)).frame(width: 1, height: 28).offset(x: width * day.start)
                    }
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
            GeometryReader { proxy in
                ForEach(days) { day in
                    Text(shortDate(playback.trip.days[day.id]))
                        .font(.caption.weight(day.id == playback.dayIndex ? .semibold : .regular))
                        .foregroundStyle(day.id == playback.dayIndex ? .primary : .secondary)
                        .position(x: proxy.size.width * (day.start + day.end) / 2, y: 8)
                }
            }
            .frame(height: 16)
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { playback.progress }, set: { playback.seek($0) })) { Text("Replay Position") }
        }
    }

    private func shortDate(_ day: TrailDay) -> String {
        guard let date = LocalClock.instant(day.date, "12:00", playback.trip.timeZone.identifier) else { return day.date }
        var style = Date.FormatStyle.dateTime.month(.defaultDigits).day()
        style.timeZone = playback.trip.timeZone
        return date.formatted(style)
    }
}

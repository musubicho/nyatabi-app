import LedgerDomain
import SwiftUI

struct TrailDayRecapView: View {
    let trip: TrailTrip
    var onExport: (String?) -> Void = { _ in }
    @State private var selected = 0
    @State private var jumping = false
    @AppStorage("trail.lineStyle") private var style = TrailLineStyle.solid
    @Environment(\.trailPro) private var pro

    var body: some View {
        let day = trip.days[selected]
        let entries = TrailRecap.entries(trip.points, in: day.points)
        let stays = entries.compactMap { if case .stay(let stay) = $0 { stay } else { nil } }
        let spent = trip.expenses.filter { LocalClock.string($0.at, in: trip.timeZone) == day.date }
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                TrailDayStrip(trip: trip, selected: $selected)
                TrailMap(trip: trip, frame: TrailFrame(style: style.available(pro: pro), focus: day.points, markers: stays.map(\.points.lowerBound)),
                         interactive: false, fitRange: day.points, fitKey: day.date, insets: UIEdgeInsets(top: 28, left: 28, bottom: 28, right: 28))
                    .frame(height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(trip.dayTitle(day)).font(.headline)
                    Text("\(TrailTrip.distance(day.meters)) · \(stays.count) stops · \(spent.count) expenses")
                        .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.horizontal, Spacing.xs)
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        TrailEntryRow(trip: trip, entry: entry, firstArrival: firstArrival(in: entry))
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.xl)
        }
        .background(Color.pageBackground)
        .navigationTitle("By Day")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if trip.days.count > 7 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { jumping = true } label: { Image(musubiGlyph: "calendar", side: 18) }
                        .accessibilityLabel("Go to Day")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Export This Day", menuMusubi: "calendar") { onExport(day.date) }
                    Button("Export Whole Trip", menuMusubi: "point.bottomleft.forward.to.point.topright.scurvepath") { onExport(nil) }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Export Track")
            }
        }
        .sheet(isPresented: $jumping) { TrailDayJumpSheet(trip: trip, selected: $selected) }
    }

    private func firstArrival(in entry: TrailEntry) -> String? {
        guard case .stay(let stay) = entry else { return nil }
        return trip.checkIns.first { $0.at >= stay.start.addingTimeInterval(-15 * 60) && $0.at <= stay.end }?.name
    }
}

private struct TrailEntryRow: View {
    let trip: TrailTrip
    let entry: TrailEntry
    let firstArrival: String?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Text(trip.clock(entry.start))
                .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
                .padding(.top, 10)
            rail.frame(width: 12)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Spacing.s) {
                    Text(title).font(isStay ? .body.weight(.medium) : .subheadline).foregroundStyle(isStay ? .primary : .secondary)
                    if let firstArrival {
                        Text("First time in \(firstArrival)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, Spacing.xs)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 1))
                    }
                }
                Text(detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                ForEach(trip.expenses(from: entry.start, to: entry.end.addingTimeInterval(isStay ? 60 : 0))) { expense in
                    HStack(spacing: Spacing.s) {
                        MusubiIcon(symbol: CategoryStyle.symbol(for: expense.category), size: 14, monochrome: true)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: CategoryStyle.color(for: expense.category)))
                        Text(expense.title).font(.footnote).lineLimit(1)
                        Text(expense.amount).font(.system(.footnote, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, Spacing.s).padding(.vertical, Spacing.xs)
                    .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                }
            }
            .padding(.vertical, Spacing.s)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
    }

    private var isStay: Bool { if case .stay = entry { true } else { false } }

    @ViewBuilder private var rail: some View {
        switch entry {
        case .stay:
            VStack(spacing: 0) {
                Circle().fill(Color.kin).frame(width: 10, height: 10).padding(.top, 14)
                Rectangle().fill(Color.kin).frame(width: 2)
            }
        case .move:
            Rectangle().fill(.clear).frame(width: 2)
                .overlay(Line().stroke(Color.kin.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [4, 4])))
        case .gap:
            Rectangle().fill(.clear).frame(width: 2)
                .overlay(Line().stroke(Color(uiColor: .separator), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.5, 5])))
        }
    }

    private var title: String {
        switch entry {
        case .stay(let stay): trip.stopName(stay.latitude, stay.longitude)
        case .move(_, _, _, let meters): String(localized: "Moved \(TrailTrip.distance(meters))")
        case .gap(_, _, let meters) where meters > TrailRecap.jumpDistance: String(localized: "Long hop \(TrailTrip.distance(meters))")
        case .gap: String(localized: "No record")
        }
    }

    private var detail: String {
        switch entry {
        case .stay(let stay): TrailTrip.duration(stay.duration)
        case .move(_, let start, let end, _): TrailTrip.duration(end.timeIntervalSince(start))
        case .gap(let start, let end, let meters) where meters > TrailRecap.jumpDistance:
            String(localized: "Train or flight · \(TrailTrip.duration(end.timeIntervalSince(start)))")
        case .gap(let start, let end, _): String(localized: "Location stayed quiet for \(TrailTrip.duration(end.timeIntervalSince(start)))")
        }
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}

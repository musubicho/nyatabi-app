import LedgerDomain
import SwiftUI

struct TrailDayStrip: View {
    let trip: TrailTrip
    @Binding var selected: Int

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(trip.days.indices, id: \.self) { index in
                        cell(index)
                            .containerRelativeFrame(.horizontal, count: min(trip.days.count, 7), spacing: 0)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { withAnimation(.snappy) { proxy.scrollTo(selected, anchor: .center) } }
        }
        .padding(.vertical, Spacing.xs)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func cell(_ index: Int) -> some View {
        let day = trip.days[index]
        let on = index == selected
        let date = LocalClock.instant(day.date, "12:00", trip.timeZone.identifier)
        return Button { withAnimation(.snappy) { selected = index } } label: {
            VStack(spacing: Spacing.xs) {
                Text(caption(date, monthStart: index == 0 || day.date.hasSuffix("-01")))
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(on ? .primary : .secondary)
                Text(String(Int(day.date.suffix(2)) ?? 0))
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(on ? Color.white : .primary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(on ? Color.accentColor : .clear))
                Text(TrailTrip.distance(day.meters)).font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(trip.dayTitle(day))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func caption(_ date: Date?, monthStart: Bool) -> String {
        guard let date else { return "" }
        var style = monthStart ? Date.FormatStyle.dateTime.month(.abbreviated) : Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = trip.timeZone
        return date.formatted(style)
    }
}

struct TrailDayJumpSheet: View {
    let trip: TrailTrip
    @Binding var selected: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let first = noon(trip.days.first), last = noon(trip.days.last)
        NavigationStack {
            DatePicker("Day", selection: Binding(get: { noon(trip.days[selected]) }, set: { pick($0) }), in: first...last, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .environment(\.timeZone, trip.timeZone)
                .padding(.horizontal, Spacing.l)
                .navigationTitle("Go to Day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.pageBackground)
    }

    private func noon(_ day: TrailDay?) -> Date {
        LocalClock.instant(day?.date, "12:00", trip.timeZone.identifier) ?? .now
    }

    private func pick(_ date: Date) {
        let target = LocalClock.string(date, in: trip.timeZone)
        guard let index = trip.days.firstIndex(where: { $0.date >= target }) ?? trip.days.indices.last else { return }
        selected = index
        dismiss()
    }
}

struct TrailSkipDaysSheet: View {
    let trip: TrailTrip
    let from: Date
    let to: Date
    @Binding var skipped: Set<String>
    @Environment(\.dismiss) private var dismiss

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = trip.timeZone
        return calendar
    }

    var body: some View {
        let end = calendar.date(byAdding: .day, value: 1, to: to) ?? to
        NavigationStack {
            VStack(alignment: .leading, spacing: Spacing.m) {
                MultiDatePicker("Skip Days", selection: selection, in: from..<end)
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, trip.timeZone)
                Text("Tap the days to leave out of the file.").font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.xs)
            }
            .padding(.horizontal, Spacing.l)
            .navigationTitle("Skip Days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { skipped.removeAll() }.disabled(skipped.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.pageBackground)
    }

    private var selection: Binding<Set<DateComponents>> {
        Binding(get: {
            Set(skipped.compactMap { LocalClock.day($0) }.map { DateComponents(calendar: calendar, year: $0.year, month: $0.month, day: $0.day) })
        }, set: { components in
            skipped = Set(components.compactMap { component in
                guard let year = component.year, let month = component.month, let day = component.day else { return nil }
                return String(format: "%04d-%02d-%02d", year, month, day)
            })
        })
    }
}

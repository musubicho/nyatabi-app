import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ExpenseRowView: View {
    var row: LedgerRow
    var leadsWithTime = false

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: row.kind == .transfer ? "arrow.left.arrow.right" : CategoryStyle.symbol(for: row.category, merchant: row.merchant),
                     color: Color(uiColor: CategoryStyle.color(for: row.category)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(row.merchant).font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: Spacing.xs)
                    Text(row.total.formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                }
                subtitle.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if row.placeId != nil {
                    Label { Text(placeLabel) } icon: {
                        MusubiIcon(symbol: "mappin.and.ellipse", size: 14, monochrome: true)
                    }
                        .font(.caption).lineLimit(1)
                        .labelStyle(PlaceLabelStyle())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private struct PlaceLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: Spacing.xs) {
                configuration.icon.imageScale(.small)
                configuration.title
            }
        }
    }

    private var placeLabel: String {
        let names = [row.placeName, row.placeBranch].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !names.isEmpty { return names.joined(separator: " · ") }
        return row.placeAddress.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Location recorded")
    }

    private var subtitle: Text {
        let zone = TimeZone(identifier: row.timeZone) ?? .current
        let time = LocalClock.isDateOnly(row.occurredAt, in: row.timeZone) ? nil : ExpenseDates.time(row.occurredAt, timeZone: zone)
        let span = row.endsAt.map { ExpenseDates.label(row.occurredAt, $0, timeZone: zone) }
        let rest = [payers, span].compactMap { $0 }.joined(separator: " · ")
        guard leadsWithTime else { return Text(verbatim: [payers, span ?? time].compactMap { $0 }.joined(separator: " · ")) }
        guard let time else { return Text(verbatim: rest) }
        let token = Text(time).fontWeight(.semibold).monospacedDigit().foregroundStyle(.primary)
        return Text("\(token) · \(rest)")
    }

    private var payers: String {
        switch (row.kind, row.consumerCount) {
        case (.transfer, _): String(localized: "Repayment")
        case _ where row.treaterName != nil: TreatText.whole(row.treaterName ?? "", count: row.presentCount)
        case (_, 0): row.payerNames
        case (_, 1): String(localized: "Paid by \(row.payerNames) · personal")
        default: String(localized: "Paid by \(row.payerNames) · shared by \(row.presentCount)")
        }
    }
}

struct FilterResultView: View {
    var summary: ExpenseFilter.Summary
    var onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(Text("\(summary.count) expenses").fontWeight(.semibold)) · \(summary.approximate ? "≈ " : "")\(summary.total.formatted)")
                    .font(.subheadline).monospacedDigit()
                Spacer()
                Button("Clear", action: onClear).font(.subheadline).frame(minHeight: 32)
            }
            if !summary.missingRates.isEmpty {
                Text(CurrencyPresets.missingRatesNotice(summary.missingRates))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, Spacing.xs)
    }
}

enum ExpenseDates {
    // A start at local midnight in `timeZone` is a date-only expense, labelled without a time.
    static func label(_ start: Date, _ end: Date?, timeZone: TimeZone = .current) -> String {
        guard let end else {
            let date = day(start, timeZone: timeZone, weekday: true)
            return LocalClock.isDateOnly(start, in: timeZone.identifier) ? date : "\(date) \(time(start, timeZone: timeZone))"
        }
        return range(start, end, timeZone: timeZone)
    }

    static func day(_ date: Date, timeZone: TimeZone = .current, weekday: Bool = false) -> String {
        var style = dayStyle(date, timeZone: timeZone)
        if weekday { style = style.weekday(.abbreviated) }
        return date.formatted(style)
    }

    static func range(_ start: Date, _ end: Date, timeZone: TimeZone = .current) -> String {
        var style = Date.IntervalFormatStyle().month().day()
        if !isThisYear(start, timeZone: timeZone) { style = style.year() }
        style.timeZone = timeZone
        return (min(start, end)..<max(start, end)).formatted(style)
    }

    static func time(_ date: Date, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func zoneName(_ zone: TimeZone, at date: Date) -> String? {
        guard zone.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) else { return nil }
        return zone.localizedName(for: .shortGeneric, locale: .current) ?? zone.identifier
    }

    private static func dayStyle(_ date: Date, timeZone: TimeZone) -> Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.month().day()
        if !isThisYear(date, timeZone: timeZone) { style = style.year() }
        style.timeZone = timeZone
        return style
    }

    private static func isThisYear(_ date: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.isDate(date, equalTo: .now, toGranularity: .year)
    }
}

struct DayHeaderView: View {
    var day: DateComponents
    var rows: [LedgerRow] = []
    var tripDay: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(label).foregroundStyle(Color(uiColor: .label))
            if let tripDay {
                Text(TripDayText.day(tripDay)).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
            }
            Spacer(minLength: 0)
            Text(LedgerRow.expenseTotals(rows).map(\.formatted).joined(separator: " · "))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private var label: String { Self.label(for: day) }

    static func label(for day: DateComponents) -> String {
        let calendar = Calendar.current
        let today = calendar.dateComponents([.year, .month, .day], from: .now)
        let yesterday = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: -1, to: .now) ?? .now)
        if day == today { return String(localized: "Today") }
        if day == yesterday { return String(localized: "Yesterday") }
        guard let date = calendar.date(from: day) else { return "" }
        return ExpenseDates.day(date, timeZone: calendar.timeZone, weekday: true)
    }
}

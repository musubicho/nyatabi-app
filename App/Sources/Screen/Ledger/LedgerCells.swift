import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ExpenseRowView: View {
    var row: LedgerRow
    var leadsWithTime = false

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(decorative: row.kind == .transfer ? "musubi-transfer" : CategoryStyle.illustration(for: row.category))
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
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
        let time = ExpenseDates.time(row.occurredAt, timeZone: zone)
        let span = row.endsAt.map { ExpenseDates.label(row.occurredAt, $0, timeZone: zone) }
        guard leadsWithTime else { return Text(verbatim: "\(payers) · \(span ?? time)") }
        let rest = [payers, span].compactMap { $0 }.joined(separator: " · ")
        return Text(time).fontWeight(.semibold).monospacedDigit().foregroundStyle(.primary) + Text(verbatim: " · \(rest)")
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

struct BalanceCardView: View {
    var settlement: Settlement
    var myParticipantId: EntityID?
    var participants: [Participant] = []
    var onSettle: (PlannedTransfer) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let mine {
                Text(mine.net.minor == 0 ? "You're settled up" : mine.net.minor > 0 ? "You're owed" : "You owe")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(Money(minor: abs(mine.net.minor), currency: mine.net.currency).formatted)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(mine.net.minor == 0 ? Color.primary : mine.net.minor > 0 ? Color.matcha : Color.accentColor)
            }
            if !settlement.missingRates.isEmpty {
                Label(CurrencyPresets.missingRatesNotice(settlement.missingRates), systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if settlement.transfers.isEmpty {
                if !settlement.rows.isEmpty && settlement.missingRates.isEmpty {
                    HStack(spacing: Spacing.m) {
                        Image(.mascot).resizable().scaledToFit().frame(width: 72, height: 72).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("Everyone's settled up").font(.headline)
                            Text("No repayments needed").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        SettledStamp()
                    }
                }
            } else {
                Divider()
                Text("How to settle up · \(settlement.transfers.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(orderedTransfers, id: \.self) { transfer in
                    let mine = transfer.from == myParticipantId || transfer.to == myParticipantId
                    VStack(alignment: .trailing, spacing: Spacing.xs) {
                        Button { onSettle(transfer) } label: {
                            TransferRow(
                                from: settlement.name(transfer.from), fromAvatar: avatar(transfer.from),
                                to: settlement.name(transfer.to), toAvatar: avatar(transfer.to),
                                amount: Money(minor: transfer.minor, currency: settlement.currency),
                                involvesMe: mine
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Record this repayment")
                        if mine {
                            Button("Record Repayment") { onSettle(transfer) }
                                .buttonStyle(.borderedProminent)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var mine: SettlementRow? {
        settlement.rows.first { $0.participantId == myParticipantId }
    }

    private var orderedTransfers: [PlannedTransfer] {
        let involves = { (transfer: PlannedTransfer) in transfer.from == myParticipantId || transfer.to == myParticipantId }
        return settlement.transfers.filter(involves) + settlement.transfers.filter { !involves($0) }
    }

    private func avatar(_ id: EntityID) -> String? {
        participants.first { $0.id == id }?.avatar
    }
}

private struct TransferRow: View {
    var from: String
    var fromAvatar: String?
    var to: String
    var toAvatar: String?
    var amount: Money
    var involvesMe: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            HStack(spacing: 3) {
                AvatarView(name: from, avatar: fromAvatar, size: 26)
                Image(systemName: "arrow.right").font(.caption2.weight(.bold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                AvatarView(name: to, avatar: toAvatar, size: 26)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(from).font(.subheadline.weight(involvesMe ? .semibold : .regular))
                    .foregroundStyle(involvesMe ? Color(uiColor: .label) : Color(uiColor: .secondaryLabel))
                Text("To \(to)").font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            .lineLimit(1)
            Spacer(minLength: Spacing.s)
            Text(amount.formatted)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(involvesMe ? Color.accentColor : Color.primary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(from) pays \(to) \(amount.formatted)")
    }
}

enum ExpenseDates {
    static func label(_ start: Date, _ end: Date?, timeZone: TimeZone = .current) -> String {
        guard let end else { return "\(day(start, timeZone: timeZone, weekday: true)) \(time(start, timeZone: timeZone))" }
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
        let yesterday = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: -1, to: .now)!)
        if day == today { return String(localized: "Today") }
        if day == yesterday { return String(localized: "Yesterday") }
        guard let date = calendar.date(from: day) else { return "" }
        return ExpenseDates.day(date, timeZone: calendar.timeZone, weekday: true)
    }
}

import LedgerDomain
import LedgerPersistence
import SwiftUI

struct PlanTile: View {
    static let width: CGFloat = 32

    var kind: PlanKind
    var size: CGFloat = width

    var body: some View {
        MusubiIcon(symbol: PlanStyle.symbol(for: kind), size: size * 0.75)
            .font(size < 32 ? .caption2.weight(.semibold) : .footnote.weight(.semibold))
            .frame(width: size, height: size)
            .background(MusubiIcon.tileBackground, in: RoundedRectangle(cornerRadius: size < 32 ? 6 : Spacing.s, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct PlanRowView: View {
    enum Variant: Hashable { case start, checkout, arrival, night(index: Int, count: Int), idea }

    var plan: Plan
    var variant: Variant
    var places: [EntityID: Place]
    var ledgerTimeZone: String

    private var canceled: Bool { plan.canceledAt != nil }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            PlanTile(kind: plan.kind)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(title).font(.body.weight(.semibold)).strikethrough(canceled).lineLimit(2)
                    Spacer(minLength: Spacing.xs)
                    if canceled { Text("Canceled").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
                }
                ForEach(Array(detailLines.enumerated()), id: \.offset) { _, line in
                    line.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .opacity(canceled ? 0.5 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("journey-plan")
    }

    private var detailLines: [Text] {
        var lines = details.map { Text($0) }
        guard let time else { return lines }
        let token = Text(time).fontWeight(.semibold).monospacedDigit().foregroundStyle(.primary).strikethrough(canceled)
        guard let first = lines.first else { return [token] }
        lines[0] = Text("\(token) · \(first)")
        return lines
    }

    private var time: String? {
        switch variant {
        case .start where plan.kind == .lodging:
            return plan.startTime
        case .start:
            let end = plan.kind.isTransport || plan.endDate == plan.startDate ? arrival : nil
            switch (plan.startTime, end) {
            case let (start?, end?): return "\(start) – \(end)"
            case let (start?, nil): return start
            case let (nil, end?) where plan.kind.isTransport: return "→ \(end)"
            default: return nil
            }
        case .checkout: return plan.endTime
        case .arrival: return arrival
        case .night, .idea: return nil
        }
    }

    private var title: String {
        switch variant {
        case .start where plan.kind == .lodging: String(localized: "Check in at \(plan.title)")
        case .checkout: String(localized: "Check out of \(plan.title)")
        case .arrival: String(localized: "Arrival · \(plan.title)")
        default: plan.title
        }
    }

    private var nights: Int? {
        guard let start = plan.startDate, let end = plan.endDate else { return nil }
        return LocalClock.days(from: start, to: end)
    }

    private var details: [String] {
        let place = plan.placeId.flatMap { places[$0] }.map(Self.name)
        switch variant {
        case .night(let index, let count):
            return [([String(localized: "Night \(index) of \(count)"), place].compactMap { $0 }).joined(separator: " · ")]
        case .checkout:
            return [([String(localized: "Check-out"), place].compactMap { $0 }).joined(separator: " · ")]
        case .arrival:
            return [[plan.endPlaceId.flatMap { places[$0] }.map(Self.name), plan.confirmation].compactMap { $0 }.joined(separator: " · ")].filter { !$0.isEmpty }
        case .start where plan.kind == .lodging:
            return [([nights.map { String(localized: "Stay \($0) nights") }, place, plan.confirmation.map { String(localized: "Confirmation \($0)") }].compactMap { $0 }).joined(separator: " · ")]
        case .start where plan.kind.isTransport:
            let destination = plan.endPlaceId.flatMap { places[$0] }.map(Self.name)
            let lines = [[place, destination].compactMap { $0 }.joined(separator: " → "),
                         [plan.confirmation, plan.note].compactMap { $0 }.joined(separator: " · ")].filter { !$0.isEmpty }
            return lines.isEmpty ? [PlanStyle.label(for: plan.kind)] : lines
        default:
            return [([PlanStyle.label(for: plan.kind), place, plan.note].compactMap { $0 }).joined(separator: " · ")]
        }
    }

    private var arrival: String? {
        guard let endTime = plan.endTime else { return nil }
        var text = endTime
        let zone = plan.endTimeZone ?? plan.timeZone
        if let zone, zone != ledgerTimeZone, let name = TimeZone(identifier: zone)?.localizedName(for: .shortGeneric, locale: .current) {
            text += " (\(name))"
        }
        if let start = plan.startDate, let end = plan.endDate, let days = LocalClock.days(from: start, to: end), days > 0 { text += " " + String(localized: "+\(days) days") }
        return text
    }

    static func name(_ place: Place) -> String {
        [place.name, place.branch].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

struct LinkedExpenseRowView: View {
    var row: LedgerRow
    var planDate: String?

    var body: some View {
        HStack(spacing: Spacing.s) {
            MusubiIcon(symbol: CategoryStyle.symbol(for: row.category, merchant: row.merchant), size: 18)
                .frame(width: 20, height: 20)
                .background(MusubiIcon.tileBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
            Text(label).font(.subheadline).lineLimit(1)
            Spacer(minLength: Spacing.xs)
            Text(row.total.formatted).font(.system(.subheadline, design: .rounded, weight: .medium)).monospacedDigit()
        }
        .padding(.leading, PlanTile.width + Spacing.m)
        .alignmentGuide(.listRowSeparatorLeading) { _ in PlanTile.width + Spacing.m }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("journey-linked-expense")
    }

    private var label: String {
        let zone = TimeZone(identifier: row.timeZone) ?? .current
        let split = row.treaterName.map(TreatText.short) ?? (row.presentCount > 1 ? String(localized: "Shared by \(row.presentCount)") : String(localized: "Personal"))
        var parts = [row.merchant, split]
        if LocalClock.string(row.occurredAt, in: zone) != planDate { parts.append(ExpenseDates.day(row.occurredAt, timeZone: zone)) }
        return parts.joined(separator: " · ")
    }
}

struct JourneyDayHeaderView: View {
    var date: String
    var tripDay: Int?
    var totals: [Money]
    var onAdd: (() -> Void)?
    var onMap: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            Text(LocalClock.day(date).map(DayHeaderView.label(for:)) ?? date).foregroundStyle(Color(uiColor: .label))
            if let tripDay {
                Text(TripDayText.day(tripDay)).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
            }
            Spacer(minLength: 0)
            Text(totals.map(\.formatted).joined(separator: " · ")).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            if let onMap {
                Button(action: onMap) { MusubiIcon(symbol: "map", size: 22).frame(width: 32, height: 32) }
                    .foregroundStyle(.secondary).accessibilityLabel("Open day map")
                    .accessibilityIdentifier("journey-day-map-\(date)")
            }
            if let onAdd {
                Button(action: onAdd) {
                    Image(systemName: "plus").font(.footnote.weight(.bold)).frame(width: 28, height: 28)
                        .background(Color.cardBackground, in: Circle())
                }
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("Add a plan on this day")
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
    }
}

struct EmptyDayView: View {
    var daytimeOnly: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text(daytimeOnly ? "Daytime not planned" : "Not planned").foregroundStyle(.secondary)
            Text(verbatim: " · ").foregroundStyle(.secondary)
            Text("Add Plan").foregroundStyle(Color.accentColor).fontWeight(.medium)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, minHeight: 28)
    }
}

struct BlankRunView: View {
    var first: String
    var last: String
    var count: Int
    var stays: [String]

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(DayFormat.range(first, last) ?? "") · \(String(localized: "\(count) days not planned"))").font(.subheadline.weight(.medium))
                if !stays.isEmpty {
                    Text("Staying in \(stays.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.formatted(.list(type: .and)))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("journey-blank-run")
    }
}

struct PastDaysRow: View {
    var title: String
    var detail: String

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.subheadline.weight(.semibold))
                Text(verbatim: detail).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("journey-past-days")
    }
}

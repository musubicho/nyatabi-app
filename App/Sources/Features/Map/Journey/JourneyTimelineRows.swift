import LedgerDomain
import LedgerPersistence
import SwiftUI

struct JourneyTimelineEventRow: View {
    var model: JourneyMapModel
    var day: JourneyMapDay
    var event: JourneyMapDay.Event
    var incoming: JourneyRail.Style?
    var outgoing: JourneyRail.Style?
    var selected: Bool
    var onSelect: (JourneyMapSelection) -> Void
    var onEdit: (Plan) -> Void
    var onExpense: (LedgerRow) -> Void
    var onReveal: (Plan?) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static func rail(_ day: JourneyMapDay, from event: JourneyMapDay.Event, to next: JourneyMapDay.Event?) -> JourneyRail.Style? {
        guard let next else { return nil }
        if let leg = day.legs.first(where: { $0.from.id == event.id && $0.to.id == next.id }) { return leg.transport == nil ? .route : .gap }
        return event.number != nil && next.number != nil ? .gap : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button { onSelect(.event(event.id)) } label: {
                HStack(alignment: .top, spacing: Spacing.m) {
                    Group {
                        if let number = event.number { StopPin(number: number, selected: selected, unresolved: event.place == nil) }
                        else { PlanTile(kind: event.plan.kind) }
                    }.frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        titleLine
                        Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                        if event.plan.kind.isTransport { transport }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("journey-event-\(event.id)")
            Group {
                if event.place == nil, event.instant != nil, !model.readOnly {
                    Button { onEdit(event.plan) } label: { Label { Text("Add location") } icon: { Image(musubiGlyph: "mappin.and.ellipse", side: 17) } }
                        .buttonStyle(.glass).tint(.accentColor)
                }
                if day.conflicts.contains(event.id) {
                    Label("Check overlapping times", musubi: "clock.badge.exclamationmark", size: 14).font(.caption).foregroundStyle(.secondary)
                }
                if selected { JourneyPlanDetails(model: model, plan: event.plan, place: event.place, day: day, onEdit: onEdit, onExpense: onExpense, onReveal: onReveal) }
            }
            .padding(.leading, 32 + Spacing.m)
        }
        .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.s)
        .background(alignment: .topLeading) {
            VStack(spacing: 0) {
                JourneyRail(style: incoming).frame(height: Spacing.s + 3)
                Color.clear.frame(height: 26)
                JourneyRail(style: outgoing)
            }
            .frame(width: 32).padding(.leading, Spacing.m)
        }
        .padding(.horizontal, Spacing.xs)
    }

    @ViewBuilder private var titleLine: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.xs))
        layout {
            Text(event.plan.title).font(.body.weight(selected ? .semibold : .medium)).fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: Spacing.xs) }
            if let time = event.time { Text(time).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
        }
    }

    private var subtitle: String {
        var parts = [PlanStyle.label(for: event.plan.kind)]
        if event.roleLabel != parts[0] { parts.append(event.roleLabel) }
        if !event.plan.kind.isTransport, let place = event.place?.name, place != event.plan.title { parts.append(place) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var transport: some View {
        let plan = event.plan
        let route = [plan.placeId, plan.endPlaceId].compactMap { $0.flatMap { model.places[$0]?.name } }
        if !route.isEmpty { Text(route.joined(separator: " → ")).font(.footnote).foregroundStyle(.secondary) }
        if let schedule { Text(schedule).font(.footnote).monospacedDigit().foregroundStyle(.secondary) }
    }

    private var schedule: String? {
        let plan = event.plan
        guard let startTime = plan.startTime else { return nil }
        let ledgerZone = model.ledger.timeZone ?? TimeZone.current.identifier
        let crossesDays = plan.endDate != nil && plan.endDate != plan.startDate
        func stamp(_ date: String?, _ time: String, _ zone: String?) -> String {
            var text = time
            if crossesDays, let date, let weekday = LocalClock.day(date).flatMap(Calendar.current.date(from:)) {
                text = weekday.formatted(.dateTime.weekday(.abbreviated)) + " " + time
            }
            if let zone, zone != ledgerZone, let name = TimeZone(identifier: zone)?.localizedName(for: .shortGeneric, locale: .current) {
                text += " (\(name))"
            }
            return text
        }
        var text = stamp(plan.startDate, startTime, plan.timeZone)
        if let endTime = plan.endTime { text += " → " + stamp(plan.endDate ?? plan.startDate, endTime, plan.endTimeZone ?? plan.timeZone) }
        if let start = plan.draft.startInstant(defaultTimeZone: ledgerZone), let end = plan.draft.endInstant(defaultTimeZone: ledgerZone), end > start {
            text += " · " + String(localized: "scheduled \(TravelModeStyle.duration(end.timeIntervalSince(start)))")
        }
        return text
    }
}

struct JourneyTimelineLegRow: View {
    var model: JourneyMapModel
    var leg: JourneyMapDay.Leg

    var body: some View {
        HStack(spacing: Spacing.m) {
            Color.clear.frame(width: 32, height: 1)
            if let transport = leg.transport {
                if let seconds = leg.plannedDuration {
                    Label("Scheduled \(TravelModeStyle.duration(seconds))", musubi: PlanStyle.symbol(for: transport), size: 14, monochrome: true)
                        .font(.footnote).foregroundStyle(.secondary).padding(.vertical, Spacing.s)
                } else { Color.clear.frame(height: Spacing.s) }
            } else { JourneyLegMenu(model: model, leg: leg) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.m)
        .background(alignment: .leading) { JourneyRail(style: leg.transport == nil ? .route : .gap).frame(width: 32).padding(.leading, Spacing.m) }
        .padding(.horizontal, Spacing.xs)
    }
}

struct JourneyRail: View {
    enum Style { case route, gap }
    var style: Style?

    var body: some View {
        if let style {
            Line().stroke(style == .route ? Color.accentColor.opacity(0.4) : Color(uiColor: .tertiaryLabel),
                          style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: style == .route ? [5, 4] : [0.5, 5]))
        } else { Color.clear }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            }
        }
    }
}

struct JourneyPlanDetails: View {
    var model: JourneyMapModel
    var plan: Plan
    var place: Place?
    var day: JourneyMapDay?
    var onEdit: (Plan) -> Void
    var onExpense: (LedgerRow) -> Void
    var onReveal: (Plan?) -> Void
    var schedule: (title: String, action: () -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let note = plan.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.s))
            layout { actions }
                .buttonBorderShape(.capsule).controlSize(.regular).tint(.accentColor).lineLimit(1)
            ForEach(model.linkedExpenses(plan.id)) { row in
                Button { onExpense(row) } label: {
                    HStack(spacing: Spacing.s) {
                        IconTile(symbol: CategoryStyle.symbol(for: row.category, merchant: row.merchant), color: Color(uiColor: CategoryStyle.color(for: row.category)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.merchant).font(.subheadline)
                            if let own = row.placeId.flatMap({ model.places[$0] }), own.id != place?.id {
                                Text(own.name).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: Spacing.s)
                        Text(row.total.formatted).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, Spacing.xs)
    }

    @ViewBuilder private var actions: some View {
        if let schedule { primary(schedule.title, symbol: "calendar.badge.plus", action: schedule.action) }
        if let place {
            let leg = day?.legs.first { $0.to.plan.id == plan.id && $0.to.place?.id == place.id && $0.transport == nil }
            let directions = MapsDirections(destination: place, mode: leg.flatMap(model.mode))
            if schedule == nil {
                DirectionsMenu(directions: directions) { primaryLabel(String(localized: "Directions"), symbol: "arrow.triangle.turn.up.right.diamond") }
                    .buttonStyle(.glassProminent)
            } else {
                DirectionsMenu(directions: directions) { roundLabel("arrow.triangle.turn.up.right.diamond") }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                    .accessibilityLabel("Directions")
            }
        }
        if !model.readOnly { round("Edit", symbol: "pencil") { onEdit(plan) } }
        if plan.startDate != nil, schedule == nil {
            Menu {
                Button { onReveal(plan) } label: { Label("View in Journey", menuMusubi: "list.bullet") }
            } label: {
                Image(systemName: "ellipsis").frame(width: 22, height: 22)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityLabel("More actions")
        }
    }

    private func primary(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { primaryLabel(title, symbol: symbol) }
            .buttonStyle(.glassProminent)
    }

    private func round(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { roundLabel(symbol) }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityLabel(title)
    }

    private func primaryLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            MusubiIcon(symbol: symbol, size: 18, monochrome: true)
            Text(title)
        }
        .foregroundStyle(.white)
    }

    private func roundLabel(_ symbol: String) -> some View {
        MusubiIcon(symbol: symbol, size: 22).frame(width: 22, height: 22)
    }
}

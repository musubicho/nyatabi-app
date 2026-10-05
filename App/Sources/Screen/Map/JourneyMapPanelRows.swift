import LedgerDomain
import LedgerPersistence
import SwiftUI

struct JourneyMapPanelHeader: View {
    var title: String
    var subtitle: String
    var showsClose: Bool
    var onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if showsClose {
                Button(action: onClose) { Image(systemName: "xmark").frame(width: 24, height: 24) }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                    .accessibilityLabel("Close").accessibilityIdentifier("journey-map-done")
            }
        }
        .padding(.horizontal, Spacing.xl).padding(.top, Spacing.xl).padding(.bottom, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct JourneyOverviewRow: View {
    var model: JourneyMapModel
    var day: JourneyMapDay
    var onDate: (String) -> Void

    var body: some View {
        let stops = day.events.filter { $0.number != nil }
        Button { onDate(day.date) } label: {
            TileRow(title: LocalClock.day(day.date).map(DayHeaderView.label(for:)) ?? day.date, subtitle: route(stops), chevron: true) {
                Text(model.dayBadge(day.date)).font(.footnote.weight(.bold)).monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(MusubiIcon.tileBackground, in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            } trailing: {
                Text("\(stops.count) stops").font(.subheadline)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("journey-overview-\(day.date)")
    }

    private func route(_ stops: [JourneyMapDay.Event]) -> String? {
        guard let first = stops.first?.plan.title, let last = stops.last?.plan.title else { return nil }
        return first == last ? first : "\(first) → \(last)"
    }
}

struct JourneyIdeaRow: View {
    var model: JourneyMapModel
    var plan: Plan
    var date: String?
    var selected: Bool
    var onSelect: (JourneyMapSelection) -> Void
    var onEdit: (Plan) -> Void
    var onExpense: (LedgerRow) -> Void
    var onSchedule: (Plan, String) -> Void

    var body: some View {
        let place = plan.placeId.flatMap { model.places[$0] }
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button { onSelect(.idea(plan.id)) } label: {
                TileRow(plan.title, subtitle: place?.name, symbol: "star.fill", color: .kin)
            }
            .buttonStyle(.plain)
            if selected {
                let schedule = date.flatMap { date in
                    model.readOnly ? nil : (title: String(localized: "Add to \(dayTitle(date))"), action: { onSchedule(plan, date) })
                }
                JourneyPlanDetails(model: model, plan: plan, place: place, day: nil, onEdit: onEdit, onExpense: onExpense,
                                   onReveal: { _ in }, schedule: schedule)
                    .padding(.leading, 32 + Spacing.m)
            }
        }
    }
}

private extension JourneyIdeaRow {
    func dayTitle(_ date: String) -> String {
        model.tripDay(date).map(TripDayText.day) ?? LocalClock.day(date).map(DayHeaderView.label(for:)) ?? date
    }
}

struct JourneyExpenseRow: View {
    var model: JourneyMapModel
    var row: LedgerRow
    var selected: Bool
    var onSelect: (JourneyMapSelection) -> Void
    var onExpense: (LedgerRow) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button { onSelect(.expense(row.id)) } label: {
                TileRow(row.merchant, subtitle: row.placeId.flatMap { model.places[$0]?.name },
                        symbol: CategoryStyle.symbol(for: row.category, merchant: row.merchant), color: Color(uiColor: CategoryStyle.color(for: row.category))) {
                    Text(row.total.formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
            if selected {
                Button { onExpense(row) } label: { Label("Expense Details", musubi: "receipt") }
                    .buttonStyle(.glass).tint(.accentColor)
                    .padding(.leading, 32 + Spacing.m)
            }
        }
    }
}

struct JourneyChoiceRow: View {
    var model: JourneyMapModel
    var target: JourneyMapSelection
    var showsDate: Bool
    var onSelect: (JourneyMapSelection) -> Void

    var body: some View {
        Button { onSelect(target) } label: {
            HStack(spacing: Spacing.m) {
                marker.frame(width: 32, height: 32)
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("journey-choice-\(target)")
    }

    @ViewBuilder private var marker: some View {
        switch target {
        case .event(let id):
            if let event = model.days.flatMap(\.events).first(where: { $0.id == id }) {
                if let number = event.number { StopPin(number: number) } else { PlanTile(kind: event.plan.kind) }
            }
        case .idea: IconTile(symbol: "star.fill", color: .kin)
        case .expense(let id):
            let category = model.expenses.first { $0.id == id }?.category
            IconTile(symbol: CategoryStyle.symbol(for: category), color: Color(uiColor: CategoryStyle.color(for: category)))
        }
    }

    private var title: String {
        switch target {
        case .event(let id):
            model.days.flatMap(\.events).first(where: { $0.id == id }).map { event in
                ([event.plan.title] + (showsDate ? [model.dayBadge(event.date)] : []) + [event.roleLabel]).joined(separator: " · ")
            } ?? ""
        case .idea(let id): model.ideas.first { $0.id == id }?.title ?? ""
        case .expense(let id): model.expenses.first { $0.id == id }?.merchant ?? ""
        }
    }
}

struct JourneyCanceledHeaderRow: View {
    var count: Int
    var expanded: Bool
    var onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack {
                Text("Canceled Plans").font(.subheadline.weight(.medium))
                Text("\(count)").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct JourneyCanceledRow: View {
    var plan: Plan
    var canRestore: Bool
    var onRestore: () -> Void

    var body: some View {
        HStack {
            Text(plan.title).strikethrough().foregroundStyle(.secondary)
            Spacer()
            if canRestore {
                Button("Restore", action: onRestore).buttonStyle(.glass).tint(.accentColor)
            }
        }
    }
}

struct JourneyMessageRow: View {
    var text: String
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { Label(text, musubi: "calendar") }
                .buttonStyle(.glass).tint(.accentColor)
        } else {
            Text(text).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

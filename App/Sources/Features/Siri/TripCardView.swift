import AppIntents
import LedgerDomain
import SwiftUI

struct TripCardView: View {
    let card: TripCard
    let lookup: SiriTrip.Lookup
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            switch lookup {
            case .none:
                Text("You don't have a trip going on.").font(.subheadline).foregroundStyle(.secondary)
            case .locked(let ledger):
                Label(ledger.name, systemImage: "lock.fill").font(.body.weight(.medium))
                Text("This trip is locked.").font(.footnote).foregroundStyle(.secondary)
                Button(intent: OpenTripIntent(ledgerId: ledger.id)) { Text("Open Nyatabi") }
                    .buttonStyle(.capsule(.primary))
                    .controlSize(.small)
            case .trip(let trip):
                Text(trip.ledger.name).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                switch card {
                case .today: today(trip)
                case .next: next(trip)
                }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func today(_ trip: SiriTrip) -> some View {
        let items = trip.agenda(now: now).today
        if items.isEmpty {
            Text("Nothing planned today.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            ForEach(items, id: \.plan.id) { item in
                TripPlanRow(item: item, place: trip.place(of: item.plan), time: item.localTime == nil ? String(localized: "All day") : TripSpeech.when(item, trip: trip, now: now),
                        done: item.localTime != nil && item.start <= now)
            }
        }
    }

    @ViewBuilder private func next(_ trip: SiriTrip) -> some View {
        if let item = trip.agenda(now: now).next {
            let place = trip.place(of: item.plan)
            TripPlanRow(item: item, place: place, time: TripSpeech.when(item, trip: trip, now: now), done: false)
            if let place {
                HStack(spacing: Spacing.s) {
                    if let distance = SiriTrip.distance(to: place) {
                        Text(distance.formatted(.measurement(width: .abbreviated, usage: .road)))
                            .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                    Button(intent: NavigateToPlanIntent(planId: item.plan.id)) { Text("Directions") }
                        .buttonStyle(.capsule(.tint))
                        .controlSize(.small)
                }
            }
        } else {
            Text("No plans coming up.").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct TripPlanRow: View {
    let item: TripAgenda.Item
    let place: Place?
    let time: String
    let done: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            PlanTile(kind: item.plan.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.plan.title).font(.body.weight(.medium)).lineLimit(1)
                    .foregroundStyle(done ? .secondary : .primary)
                Text(place.map { "\(time) · \($0.name)" } ?? time)
                    .font(.footnote).foregroundStyle(done ? .tertiary : .secondary).lineLimit(1)
            }
        }
    }
}

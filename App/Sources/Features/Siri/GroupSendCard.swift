import AppIntents
import LedgerDomain
import SwiftUI

struct GroupSendCard: View {
    let trip: SiriTrip?
    let message: String?
    let delivered: Bool
    let showsNext: Bool
    let problem: String?
    let ledgerId: EntityID?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let problem {
                Text(problem).font(.subheadline)
                if let ledgerId {
                    Button(intent: OpenTripIntent(ledgerId: ledgerId)) { Text("Open Nyatabi") }
                        .buttonStyle(.capsule(.primary))
                        .controlSize(.small)
                }
            } else {
                if let trip {
                    Text(delivered ? String(localized: "Sent to \(trip.ledger.name)") : String(localized: "Queued for \(trip.ledger.name)"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if let message {
                    Text(message).font(.body)
                }
                if showsNext, let trip, let next = trip.agenda().next {
                    Divider()
                    Text("Next on the plan").font(.footnote).foregroundStyle(.secondary)
                    HStack(spacing: Spacing.m) {
                        PlanTile(kind: next.plan.kind)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(next.plan.title).font(.body.weight(.medium)).lineLimit(1)
                            let time = TripSpeech.when(next, trip: trip)
                            Text(trip.place(of: next.plan).map { "\(time) · \($0.name)" } ?? time)
                                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

import SwiftUI

struct WatchPlanDetailView: View {
    var plan: WatchJourneyPlan
    var recorder: WatchFootprintRecorder

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(plan.icon).resizable().scaledToFit().frame(width: 36, height: 36).accessibilityHidden(true)
                Text(plan.title).font(.title3.bold())
                Text(plan.localDate).font(.footnote).foregroundStyle(.secondary)
                if let time = plan.localTime {
                    Text(time).font(.title2).monospacedDigit().foregroundStyle(Color("WatchAccent"))
                    Text(plan.timeZone).font(.caption2).foregroundStyle(.secondary)
                }
                if let place = plan.place { Text(place).font(.headline) }
                if let destination = plan.destination { Text(destination).font(.headline) }
                if let address = plan.address { Text(address).font(.footnote).foregroundStyle(.secondary) }
                if let confirmation = plan.confirmation {
                    Divider()
                    Text("Booking Reference").font(.caption2).foregroundStyle(.secondary)
                    Text(confirmation).font(.system(.title3, design: .monospaced))
                }
                if let note = plan.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                Button {
                    recorder.checkIn(name: plan.place ?? plan.title)
                } label: {
                    if recorder.locating { ProgressView() } else { Text("Check In Here") }
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
                .disabled(recorder.locating || !recorder.canRecord)
                .accessibilityIdentifier("watch.plan-check-in")
                if !recorder.canRecord {
                    Text("Footprint recording comes with Pro. Refresh your access from iPhone.").font(.caption2).foregroundStyle(.secondary)
                }
                if let checkIn = recorder.lastCheckIn, checkIn.name == (plan.place ?? plan.title) {
                    Text("Check-in Saved").font(.caption).foregroundStyle(Color("WatchAccent"))
                }
                if let failure = recorder.failure { Text(failure).font(.caption2).foregroundStyle(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.bottom, 20)
        }
        .navigationTitle("Plan Details")
    }
}

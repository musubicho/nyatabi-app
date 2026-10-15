import SwiftUI

struct WatchTodayView: View {
    var recorder: WatchFootprintRecorder
    var openFootprints: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let journey = recorder.journey {
                        journeyPicker(journey)
                        if let next = journey.next(at: context.date) {
                            nextPlan(next, journey: journey)
                        } else {
                            Text("No Upcoming Plans").font(.headline)
                        }
                        let today = journey.today(at: context.date)
                        if !today.isEmpty {
                            Text("Today's Plans").font(.caption).foregroundStyle(.secondary)
                            ForEach(today) { plan in
                                NavigationLink(value: plan) {
                                    WatchPlanRow(plan: plan)
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                        Text("Saved for Offline Use").font(.caption2).foregroundStyle(.secondary)
                        Text(recorder.snapshot.updatedAt, style: .relative).font(.caption2).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 10) {
                            Image("musubi-suitcase").resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true)
                            Text("No Journey Yet").font(.headline)
                        }
                        Button("Record Footprints", action: openFootprints).buttonStyle(.borderedProminent).foregroundStyle(.black)
                        Text("Open Nyatabi on iPhone to sync your journeys. You can record footprints without a journey.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.bottom, 24)
            }
        }
        .accessibilityIdentifier("watch.today")
    }

    @ViewBuilder private func journeyPicker(_ journey: WatchJourney) -> some View {
        if recorder.snapshot.journeys.count > 1 {
            Picker("Journey", selection: Binding(get: { journey.id }, set: { recorder.selectJourney($0) })) {
                ForEach(recorder.snapshot.journeys) { item in
                    Text(item.name).tag(item.id)
                }
            }
            .pickerStyle(.navigationLink)
        } else {
            Text(journey.name).font(.caption).foregroundStyle(Color("WatchAccent")).lineLimit(2)
        }
    }

    private func nextPlan(_ plan: WatchJourneyPlan, journey: WatchJourney) -> some View {
        NavigationLink(value: plan) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Up Next").font(.caption2).foregroundStyle(.secondary)
                Text(plan.localTime ?? String(localized: "All Day"))
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Color("WatchAccent"))
                Text(plan.title).font(.headline).lineLimit(3)
                if let place = plan.destination ?? plan.place { Text(place).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                if plan.localDate != journey.day(Date()) { Text(plan.localDate).font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watch.next-plan")
    }
}

struct WatchPlanRow: View {
    var plan: WatchJourneyPlan

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(plan.icon).resizable().scaledToFit().frame(width: 26, height: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if let time = plan.localTime { Text(time).font(.caption).monospacedDigit().foregroundStyle(Color("WatchAccent")) }
                Text(plan.title).font(.footnote.weight(.medium)).lineLimit(2)
                if let place = plan.place { Text(place).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

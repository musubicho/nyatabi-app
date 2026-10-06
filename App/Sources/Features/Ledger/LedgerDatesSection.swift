import SwiftUI

struct LedgerDatesSection: View {
    var model: LedgerSettingsModel
    @State private var adding = false
    @State private var start: Date?
    @State private var end: Date?
    @State private var confirmsRemoval = false

    var body: some View {
        Section {
            if let dates = model.dates {
                TripDateRows(start: dates.start, end: dates.end) { start, end in
                    if let start, let end { model.setDates((start, end)) }
                }
                Picker("Time Zone", selection: Binding(get: { model.timeZone }, set: { model.setTimeZone($0) })) {
                    ForEach(Array(Set(PlanFormView.zones + [model.timeZone, TimeZone.current.identifier])).sorted(), id: \.self) {
                        Text(PlanFormView.zoneName($0)).tag($0)
                    }
                }
                Button("Remove Dates and Convert to Ledger", role: .destructive) {
                    if model.snapshot.planCount == 0 { model.setDates(nil) } else { confirmsRemoval = true }
                }
                .accessibilityIdentifier("settings-to-ledger")
                .alert("This trip has \(model.snapshot.planCount) plans", isPresented: $confirmsRemoval) {
                    Button("Convert to Ledger", role: .destructive) { model.setDates(nil) }
                        .accessibilityIdentifier("settings-to-ledger-confirm")
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Plans are hidden once it's a ledger. Adding dates back restores them.")
                }
            } else if adding {
                TripDateRows(start: start, end: end) { newStart, newEnd in
                    start = newStart
                    end = newEnd
                    guard let newStart, let newEnd else { return }
                    model.setDates((newStart, newEnd))
                    adding = false
                    start = nil
                    end = nil
                }
            } else {
                Button("Add Dates and Convert to Trip") { adding = true }
                    .accessibilityIdentifier("settings-to-trip")
            }
        } header: {
            Text("Dates")
        } footer: {
            Text(model.dates == nil ? "With dates, Home and the ledger show plans day by day." : "The time zone sets the local time for plans.")
        }
        .listRowBackground(Color.cardBackground)
    }
}

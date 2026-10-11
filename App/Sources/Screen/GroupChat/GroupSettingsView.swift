import LedgerDomain
import LedgerPersistence
import SwiftUI

struct GroupSettingsView: View {
    enum Mute: CaseIterable {
        case hour, eightHours, day, always

        var title: String {
            switch self {
            case .hour: String(localized: "For 1 Hour")
            case .eightHours: String(localized: "For 8 Hours")
            case .day: String(localized: "For 1 Day")
            case .always: String(localized: "Always")
            }
        }

        var until: Date {
            switch self {
            case .hour: Date().addingTimeInterval(3600)
            case .eightHours: Date().addingTimeInterval(8 * 3600)
            case .day: Date().addingTimeInterval(24 * 3600)
            case .always: .distantFuture
            }
        }
    }

    let ledger: Ledger
    let people: GroupPeople
    @State private var mutedUntil: Date?
    @State private var saving = false

    init(ledger: Ledger, people: GroupPeople) {
        self.ledger = ledger
        self.people = people
        let state = try? AppServices.groupStore.state(ledgerId: ledger.id)
        _mutedUntil = State(initialValue: state?.isMuted() == true ? state?.mutedUntil : nil)
    }

    var body: some View {
        List {
            Section {
                Menu {
                    ForEach(Mute.allCases, id: \.self) { option in
                        Button(option.title) { mute(until: option.until) }
                    }
                    if mutedUntil != nil {
                        Button("Turn Off") { mute(until: nil) }
                    }
                } label: {
                    HStack {
                        Text("Mute").foregroundStyle(Color.primary)
                        Spacer()
                        if saving { ProgressView() } else { Text(muteSummary).foregroundStyle(.secondary) }
                    }
                }
                .disabled(saving)
            } footer: {
                Text("Muted chats still notify you when someone mentions you.")
            }
            .listRowBackground(Color.cardBackground)
            Section("Members") {
                ForEach(members, id: \.id) { participant in
                    HStack(spacing: Spacing.m) {
                        AvatarView(name: participant.name, avatar: participant.avatar, size: 32, isGuest: participant.isGuest)
                        Text(participant.name).font(.body.weight(.medium))
                        Spacer()
                        if participant.id.description == people.me { Text("You").foregroundStyle(.secondary) }
                    }
                }
            }
            .listRowBackground(Color.cardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
    }

    private var members: [Participant] {
        people.participants.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var muteSummary: String {
        guard let mutedUntil else { return String(localized: "Off") }
        if mutedUntil > Date().addingTimeInterval(365 * 24 * 3600) { return String(localized: "Always") }
        return String(localized: "Until \(mutedUntil.formatted(date: .omitted, time: .shortened))")
    }

    private func mute(until: Date?) {
        saving = true
        Task {
            do {
                try await AppServices.group.mute(ledgerId: ledger.id, until: until)
                mutedUntil = until
            } catch {
                Toast.show(String(localized: "Couldn't change mute"), detail: NetworkFailure.message(error), style: .failure)
            }
            saving = false
        }
    }
}

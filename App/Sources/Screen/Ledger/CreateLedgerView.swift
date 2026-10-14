import LedgerDomain
import LedgerPersistence
import SwiftUI

struct NewLedgerInput: Codable, Sendable {
    var name: String
    var note: String
    var members: [String]
    var currency: String
    var settlementCurrency: String
    var startsOn: String?
    var endsOn: String?
    var myName: String?
    var cover: String?
}

struct CreateLedgerView: View {
    enum Kind { case trip, ledger }

    @Environment(\.dismiss) private var dismiss
    var kind: Kind
    var me: Profile?
    var onCreate: (NewLedgerInput) throws -> Void
    @State private var name = ""
    @State private var note = ""
    @State private var members: [String] = []
    @State private var memberDraft = ""
    @State private var currency = CurrencyPresets.local
    @State private var settlementCurrency = CurrencyPresets.local
    @State private var startsOn: Date?
    @State private var endsOn: Date?
    @State private var myName = ""
    @State private var cover: String?
    @State private var error: String?
    @State private var showsLedgerLimit = false
    @State private var datesIgnored = false
    @State private var assistant = CreateLedgerAssistant()
    @State private var instruction = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var changedFields: Set<String> = []
    @State private var highlightedFields: Set<String> = []
    @State private var highlightRevision = 0

    private var isTrip: Bool { kind == .trip }
    private var knowsMe: Bool { me != nil }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ledgerForm
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if AISource.isEnabled {
                            FormAssistantPanel(assistant: assistant, title: String(localized: "Let Musubi fill it in"),
                                               placeholder: isTrip ? String(localized: "Describe the trip and I'll fill it in…") : String(localized: "Describe the ledger and I'll fill it in…"),
                                               available: geometry.size.height, text: $instruction,
                                               send: { text in
                                                   addMember()
                                                   datesIgnored = false
                                                   assistant.send(text, current: currentInput, knowsMe: knowsMe)
                                               },
                                               onSignedIn: { assistant.resumeAfterSignIn(current: currentInput, knowsMe: knowsMe) }) {
                                if datesIgnored && !assistant.isRunning {
                                    Text("Ledgers have no dates. To plan a trip, use New Trip.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .accessibilityIdentifier("create-dates-ignored")
                                }
                            }
                        }
                    }
            }
            .task(id: highlightRevision) {
                guard !highlightedFields.isEmpty else { return }
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { highlightedFields = [] }
            }
            .onChange(of: assistant.revision) { _, _ in
                if let proposal = assistant.proposal {
                    apply(proposal)
                    withAnimation(reduceMotion ? nil : FormAssistantMotion.fade) { highlightChanges() }
                }
            }
            .onDisappear { assistant.stop() }
            .sheet(isPresented: $showsLedgerLimit) { PaywallSheet(context: .ledgerLimit) { create() } }
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .navigationTitle(isTrip ? "New Trip" : "New Ledger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", systemImage: "checkmark", action: create).disabled(!missing.isEmpty || assistant.isRunning)
                        .accessibilityIdentifier("create-confirm")
                }
            }
        }
    }

    private var ledgerForm: some View {
        Form {
            Section {
                TextField(isTrip ? "Where to, like “Okinawa”" : "Ledger name, like “Apartment 702”", text: $name)
                    .accessibilityIdentifier("create-name")
                    .listRowBackground(rowHighlight("name"))
                if isTrip {
                    TripDateRows(start: startsOn, end: endsOn) { startsOn = $0; endsOn = $1 }
                        .listRowBackground(rowHighlight("dates"))
                }
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let span { Text(span).accessibilityIdentifier("create-span") }
                    if let summary = NewLedgerForm.summary(missing) { Text(summary).accessibilityIdentifier("create-missing") }
                }
            }
            Section(isTrip ? "Companions" : "Members") {
                HStack(spacing: Spacing.m) {
                    if let me {
                        AvatarView(name: me.displayName, avatar: me.avatar, size: 28)
                        Text("You · \(me.displayName)")
                    } else {
                        AvatarView(name: myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(localized: "You") : myName, size: 28)
                        TextField("Your name", text: $myName)
                            .accessibilityIdentifier("create-my-name")
                    }
                }
                ForEach(members, id: \.self) { member in
                    HStack(spacing: Spacing.m) {
                        AvatarView(name: member, size: 28)
                        Text(member)
                    }
                }
                .onDelete { members.remove(atOffsets: $0) }
                TextField(isTrip ? "Add a companion" : "Add a member", text: $memberDraft)
                    .submitLabel(.done)
                    .onSubmit(addMember)
            }
            .listRowBackground(rowHighlight("members"))
            Section("Money") {
                if isTrip {
                    currencyRow("Local Currency", Binding(get: { currency }, set: { value in
                        if settlementCurrency == currency { settlementCurrency = value }
                        currency = value
                    }))
                    currencyRow("Settlement Currency", $settlementCurrency)
                } else {
                    currencyRow("Currency", $currency)
                }
            }
            .listRowBackground(rowHighlight("currency"))
            Section {
                TextField(isTrip ? "Like “road trip, staying in Naha”" : "Like “rent and utilities, split per person”", text: $note, axis: .vertical).lineLimit(1...3)
                    .listRowBackground(rowHighlight("note"))
            } header: {
                Text("Note (optional)")
            } footer: {
                Text("The note is shared with Musubi to help it pick places, categories, and default splits.")
            }
            if let error { Text(error).foregroundStyle(.red).listRowBackground(Color.cardBackground) }
        }
        .disabled(assistant.isRunning)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
    }

    private func currencyRow(_ title: LocalizedStringKey, _ selection: Binding<String>) -> some View {
        NavigationLink {
            CurrencyPickerView(selection: selection)
        } label: {
            LabeledContent(title, value: CurrencyPresets.label(selection.wrappedValue))
        }
    }

    private var span: String? {
        guard let startsOn, let endsOn else { return nil }
        return NewLedgerForm.span(startsOn: Self.day(startsOn), endsOn: Self.day(endsOn))
    }

    private var missing: [NewLedgerForm.Field] {
        NewLedgerForm.missing(name: name, isTrip: isTrip, hasStart: startsOn != nil, hasEnd: endsOn != nil, needsMyName: !knowsMe, myName: myName)
    }

    private func highlightChanges() {
        highlightedFields = changedFields
        changedFields = []
        highlightRevision += 1
    }

    private func rowHighlight(_ field: String) -> Color {
        highlightedFields.contains(field) ? Color.accentColor.opacity(0.18) : .cardBackground
    }

    private func addMember() {
        let member = memberDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        memberDraft = ""
        guard !member.isEmpty, !members.contains(member) else { return }
        members.append(member)
    }

    private func create() {
        addMember()
        do { try onCreate(currentInput) } catch {
            self.error = NetworkFailure.message(error)
            if error as? BillingAccessError == .ledgerLimit { showsLedgerLimit = true }
        }
    }

    private var currentInput: NewLedgerInput {
        NewLedgerInput(name: name, note: note, members: members, currency: currency,
                       settlementCurrency: isTrip ? settlementCurrency : currency,
                       startsOn: isTrip ? startsOn.map(Self.day) : nil, endsOn: isTrip ? endsOn.map(Self.day) : nil,
                       myName: knowsMe ? nil : myName, cover: cover)
    }

    private func apply(_ proposal: LedgerProposal) {
        changedFields = []
        if name != proposal.name { changedFields.insert("name") }
        if note != (proposal.note ?? "") { changedFields.insert("note") }
        if members != proposal.members { changedFields.insert("members") }
        if currency != proposal.currency || (isTrip && settlementCurrency != (proposal.settlementCurrency ?? proposal.currency)) { changedFields.insert("currency") }
        name = proposal.name
        note = proposal.note ?? ""
        members = proposal.members
        currency = proposal.currency
        settlementCurrency = isTrip ? proposal.settlementCurrency ?? proposal.currency : proposal.currency
        if !knowsMe { myName = proposal.myName ?? myName }
        cover = proposal.cover ?? cover
        let end = proposal.endsOn.flatMap(Self.date)
        guard let start = proposal.startsOn.flatMap(Self.date) ?? end else { return }
        guard isTrip else { datesIgnored = true; return }
        let last = max(end ?? start, start)
        if start != startsOn || last != endsOn { changedFields.insert("dates") }
        startsOn = start
        endsOn = last
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func date(_ day: String) -> Date? {
        LocalClock.day(day).flatMap { Calendar.current.date(from: $0) }
    }
}

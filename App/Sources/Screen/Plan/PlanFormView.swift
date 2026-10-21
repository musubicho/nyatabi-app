import LedgerDomain
import LedgerPersistence
import SwiftUI

struct PlanFormView: View {
    enum PlaceTarget: String, Identifiable { case start, end; var id: String { rawValue } }

    let base: PlanDraft
    let existing: Plan?
    let ledgerTimeZone: String
    let places: [EntityID: Place]
    let linked: [LedgerRow]
    var trip: [String: String] = [:]
    var heading: String?
    var onCancel: () -> Void
    var onSave: (PlanDraft, Candidate?, Candidate?) async throws -> Void
    var onDelete: (() -> Void)?
    var onAddExpense: (() -> Void)?

    @State var kind: PlanKind
    @State var title: String
    @State var isIdea: Bool
    @State var start: Date
    @State var hasTime: Bool
    @State var hasEnd: Bool
    @State var end: Date
    @State var zone: String
    @State var endZone: String
    @State var confirmation: String
    @State var note: String
    @State var place: Candidate?
    @State var endPlace: Candidate?
    @State private var picking: PlaceTarget?
    @State var showsMore: Bool
    @State private var error: String?
    @State private var saving = false
    @State private var assistant = FormAssistant<PlanFormDraft>(kind: .plan)
    @State var highlighted: Set<String> = []
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    init(base: PlanDraft, existing: Plan?, ledgerTimeZone: String, places: [EntityID: Place], linked: [LedgerRow], trip: [String: String] = [:],
         heading: String? = nil, onCancel: @escaping () -> Void, onSave: @escaping (PlanDraft, Candidate?, Candidate?) async throws -> Void,
         onDelete: (() -> Void)? = nil, onAddExpense: (() -> Void)? = nil) {
        self.base = base
        self.existing = existing
        self.ledgerTimeZone = ledgerTimeZone
        self.places = places
        self.linked = linked
        self.trip = trip
        self.heading = heading
        self.onCancel = onCancel
        self.onSave = onSave
        self.onDelete = onDelete
        self.onAddExpense = onAddExpense
        let zone = base.timeZone ?? ledgerTimeZone
        let endZone = base.endTimeZone ?? zone
        let today = LocalClock.string(.now, in: TimeZone(identifier: zone) ?? .current)
        let start = LocalClock.instant(base.startDate ?? today, base.startTime ?? "09:00", zone) ?? .now
        _kind = State(initialValue: base.kind)
        _title = State(initialValue: base.title)
        _isIdea = State(initialValue: base.startDate == nil)
        _start = State(initialValue: start)
        _hasTime = State(initialValue: base.startTime != nil)
        _hasEnd = State(initialValue: base.endDate != nil)
        _end = State(initialValue: LocalClock.instant(base.endDate ?? base.startDate ?? today, base.endTime ?? "11:00", endZone) ?? start.addingTimeInterval(3_600))
        _zone = State(initialValue: zone)
        _endZone = State(initialValue: endZone)
        _confirmation = State(initialValue: base.confirmation ?? "")
        _note = State(initialValue: base.note ?? "")
        _showsMore = State(initialValue: base.confirmation != nil || base.note != nil)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        kindChips
                        TextField(kind.isTransport ? "Flight, train number, or title" : "Title", text: $title)
                            .font(.system(.title2, weight: .bold)).padding(.horizontal, Spacing.xs)
                            .background(highlighted.contains("title") ? Color.accentColor.opacity(0.18) : .clear,
                                        in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                        scheduleCard
                        if !isIdea { timingCards }
                        placeCard(.start, title: kind.isTransport ? String(localized: "From") : kind == .lodging ? String(localized: "Hotel") : String(localized: "Place"), candidate: place, stored: base.placeId)
                        if kind.isTransport { placeCard(.end, title: String(localized: "To"), candidate: endPlace, stored: base.endPlaceId) }
                        moreCard
                        if existing != nil { linkedCard }
                        if let onDelete {
                            Button(action: onDelete) {
                                FormCard { actionRow(heading == nil ? String(localized: "Delete Plan") : String(localized: "Delete Backup"), symbol: "trash", color: .red) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.xl)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(Color.pageBackground)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    PlanAssistantBar(assistant: assistant,
                                     placeholder: existing == nil ? String(localized: "Like “Jojoen at 7 pm on the 25th, 4 people”") : String(localized: "Like “push to 19:00” or “move to the day after tomorrow”"),
                                     available: geometry.size.height,
                                     onSignedIn: { assistant.resumeAfterSignIn(current: formDraft(), knowsMe: true, trip: trip) }) { text, images in
                        assistant.send(text, current: formDraft(), knowsMe: true, trip: trip, images: images)
                    }
                }
            }
            .onChange(of: assistant.revision) { _, _ in if let draft = assistant.proposal { apply(draft) } }
            .task(id: highlighted) {
                guard !highlighted.isEmpty else { return }
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { highlighted = [] }
            }
            .onChange(of: kind) { _, kind in
                let zone = TimeZone(identifier: self.zone) ?? .current
                guard kind == .lodging, !hasEnd, LocalClock.string(end, in: zone) <= LocalClock.string(start, in: zone) else { return }
                end = LocalClock.adding(days: 1, to: LocalClock.string(start, in: zone)).flatMap { LocalClock.instant($0, "11:00", self.zone) } ?? end
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(heading ?? (existing == nil ? String(localized: "New Plan") : PlanStyle.label(for: kind)))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", action: onCancel).disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(onDelete == nil ? "Add" : "Done", systemImage: "checkmark", action: save)
                        .disabled(saving || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .fullScreenCover(item: $picking) { target in
                PlaceResultsSheet(initialHint: PlaceHint(name: target == .start ? title : ""), initialCoordinate: nil, ledgerId: base.ledgerId,
                                  startRegion: { await PlaceSearch.destinationRegion(ledgerId: base.ledgerId, date: start) },
                                  search: { hint in await PlaceSearch.search(hint: hint, ledgerId: base.ledgerId, occurredAt: start) }) { candidate in
                    if target == .start { place = candidate } else { endPlace = candidate }
                    picking = nil
                }
            }
            .alert("Couldn't save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .interactiveDismissDisabled(saving)
            .tint(.accentColor)
        }
    }

    private var kindChips: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(PlanKind.allCases, id: \.self) { option in
                    let on = option == kind
                    Button { kind = option } label: {
                        Label { Text(PlanStyle.label(for: option)) } icon: {
                            MusubiIcon(symbol: PlanStyle.symbol(for: option), size: 20)
                        }
                            .font(.subheadline.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 12).frame(height: 36)
                            .foregroundStyle(on ? Color.accentColor : Color(uiColor: .label))
                            .background(on ? Color.accentColor.opacity(0.12) : Color.cardBackground, in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? Color.accentColor : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .id(option)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
        .onAppear { proxy.scrollTo(kind, anchor: .center) }
        }
    }

    private var scheduleCard: some View {
        FormCard(highlighted: highlighted.contains("schedule")) {
            Toggle(isOn: $isIdea) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save to Want to Go")
                    Text("No date yet; decide the day later").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var timingCards: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            FormCard(title: kind.isTransport ? String(localized: "Departure") : kind == .lodging ? String(localized: "Check-in") : nil, hint: kind.isTransport ? zoneHint(zone) : nil,
                     highlighted: highlighted.contains("start")) {
                DatePicker("Date", selection: $start, displayedComponents: .date)
                Divider()
                Toggle("Specific Time", isOn: $hasTime)
                if hasTime { DatePicker("Time", selection: $start, displayedComponents: .hourAndMinute) }
                if kind.isTransport { zonePicker(String(localized: "Departure Time Zone"), $zone) }
            }
            .environment(\.timeZone, TimeZone(identifier: zone) ?? .current)
            FormCard(title: kind.isTransport ? String(localized: "Arrival") : kind == .lodging ? String(localized: "Check-out") : nil, hint: kind.isTransport && hasEnd ? zoneHint(endZone) : nil,
                     highlighted: highlighted.contains("end")) {
                if kind != .lodging { Toggle(kind.isTransport ? "Add Arrival Time" : "End Time", isOn: $hasEnd) }
                if hasEnd || kind == .lodging {
                    DatePicker(kind == .lodging ? "Check-out" : "Arrival", selection: $end, in: start...)
                    if kind.isTransport { zonePicker(String(localized: "Arrival Time Zone"), $endZone) }
                }
            }
            .environment(\.timeZone, TimeZone(identifier: kind.isTransport ? endZone : zone) ?? .current)
        }
    }

    private func placeCard(_ target: PlaceTarget, title: String, candidate: Candidate?, stored: EntityID?) -> some View {
        let name = candidate?.name ?? stored.flatMap { places[$0] }.map(PlanRowView.name)
        return Button { picking = target } label: {
            FormCard(highlighted: highlighted.contains(target == .start ? "place" : "endPlace")) {
                HStack {
                    Text(title).foregroundStyle(Color(uiColor: .label))
                    Spacer()
                    Text(name ?? String(localized: "Choose")).foregroundStyle(name == nil ? Color.accentColor : .secondary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var moreCard: some View {
        FormCard(highlighted: highlighted.contains("more")) {
            DisclosureGroup("More", isExpanded: $showsMore) {
                TextField(kind.isTransport ? "Seat, confirmation number" : "Confirmation number", text: $confirmation).padding(.top, Spacing.s)
                Divider()
                TextField("Note, like “tour, lunch included”", text: $note, axis: .vertical)
            }
            .foregroundStyle(Color(uiColor: .label))
        }
    }

    private var linkedCard: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                FormSectionTitle(text: String(localized: "Expenses for This Plan"))
                Spacer()
                Text(LedgerRow.expenseTotals(linked).map(\.formatted).joined(separator: " · "))
                    .font(.footnote).monospacedDigit().foregroundStyle(Color(uiColor: .secondaryLabel)).padding(.horizontal, 14)
            }
            FormCard {
                ForEach(linked) { row in
                    HStack(spacing: Spacing.m) {
                        IconTile(symbol: CategoryStyle.symbol(for: row.category), color: Color(uiColor: CategoryStyle.color(for: row.category)))
                        Text(row.merchant).lineLimit(1)
                        Spacer()
                        Text(row.total.formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    Divider()
                }
                if let onAddExpense {
                    Button(action: onAddExpense) { actionRow(String(localized: "Add an Expense to This"), symbol: "plus", color: .accentColor) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func actionRow(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: symbol, color: color)
            Text(title).foregroundStyle(color)
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do { try await onSave(makeDraft(), place, endPlace) }
            catch { self.error = NetworkFailure.message(error) }
        }
    }

}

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
         onCancel: @escaping () -> Void, onSave: @escaping (PlanDraft, Candidate?, Candidate?) async throws -> Void,
         onDelete: (() -> Void)? = nil, onAddExpense: (() -> Void)? = nil) {
        self.base = base
        self.existing = existing
        self.ledgerTimeZone = ledgerTimeZone
        self.places = places
        self.linked = linked
        self.trip = trip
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
                        TextField(kind.isTransport ? "航班号、车次或标题" : "标题", text: $title)
                            .font(.system(.title2, weight: .bold)).padding(.horizontal, Spacing.xs)
                            .background(highlighted.contains("title") ? Color.accentColor.opacity(0.18) : .clear,
                                        in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                        scheduleCard
                        if !isIdea { timingCards }
                        placeCard(.start, title: kind.isTransport ? "出发地" : kind == .lodging ? "酒店" : "地点", candidate: place, stored: base.placeId)
                        if kind.isTransport { placeCard(.end, title: "到达地", candidate: endPlace, stored: base.endPlaceId) }
                        moreCard
                        if existing != nil { linkedCard }
                        if let onDelete {
                            Button(action: onDelete) {
                                FormCard { actionRow("删除行程", symbol: "trash", color: .red) }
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
                                     placeholder: existing == nil ? "如「25 号晚上 7 点叙々苑，4 个人」" : "如「推迟到 19:00」「改到后天」",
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
            .navigationTitle(existing == nil ? "新行程" : PlanStyle.label(for: kind))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark", action: onCancel).disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "添加" : "完成", systemImage: "checkmark", action: save)
                        .disabled(saving || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(item: $picking) { target in
                PlaceResultsSheet(initialHint: PlaceHint(name: target == .start ? title : ""), initialCoordinate: nil,
                                  search: { hint in await PlaceSearch.search(hint: hint, ledgerId: base.ledgerId, occurredAt: start) }) { candidate in
                    if target == .start { place = candidate } else { endPlace = candidate }
                    picking = nil
                }
            }
            .alert("没能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .interactiveDismissDisabled(saving)
            .environment(\.locale, Locale(identifier: "zh-Hans"))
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
                    Text("先放进「想去」")
                    Text("不排日期，之后再决定哪天").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var timingCards: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            FormCard(title: kind.isTransport ? "出发" : kind == .lodging ? "入住" : nil, hint: kind.isTransport ? zoneHint(zone) : nil,
                     highlighted: highlighted.contains("start")) {
                DatePicker("日期", selection: $start, displayedComponents: .date)
                Divider()
                Toggle("具体时间", isOn: $hasTime)
                if hasTime { DatePicker("时间", selection: $start, displayedComponents: .hourAndMinute) }
                if kind.isTransport { zonePicker("出发时区", $zone) }
            }
            .environment(\.timeZone, TimeZone(identifier: zone) ?? .current)
            FormCard(title: kind.isTransport ? "到达" : kind == .lodging ? "退房" : nil, hint: kind.isTransport && hasEnd ? zoneHint(endZone) : nil,
                     highlighted: highlighted.contains("end")) {
                if kind != .lodging { Toggle(kind.isTransport ? "填写到达时间" : "结束时间", isOn: $hasEnd) }
                if hasEnd || kind == .lodging {
                    DatePicker(kind == .lodging ? "退房" : "到达", selection: $end, in: start...)
                    if kind.isTransport { zonePicker("到达时区", $endZone) }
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
                    Text(name ?? "选择").foregroundStyle(name == nil ? Color.accentColor : .secondary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var moreCard: some View {
        FormCard(highlighted: highlighted.contains("more")) {
            DisclosureGroup("更多", isExpanded: $showsMore) {
                TextField(kind.isTransport ? "座位、订单号" : "订单号", text: $confirmation).padding(.top, Spacing.s)
                Divider()
                TextField("备注，如「报团，含午餐」", text: $note, axis: .vertical)
            }
            .foregroundStyle(Color(uiColor: .label))
        }
    }

    private var linkedCard: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                FormSectionTitle(text: "这项行程的消费")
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
                    Button(action: onAddExpense) { actionRow("给这项记一笔", symbol: "plus", color: .accentColor) }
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
            catch { self.error = error.localizedDescription }
        }
    }

}

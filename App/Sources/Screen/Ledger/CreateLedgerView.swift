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
    @State private var datesIgnored = false
    @State private var assistant = CreateLedgerAssistant()
    @State private var instruction = ""
    @State private var showsChat = false
    @State private var pendingSend: (id: EntityID, origin: ChatSendOrigin)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var conversationHeight: CGFloat = 120
    @State private var changedFields: Set<String> = []
    @State private var highlightedFields: Set<String> = []
    @State private var highlightRevision = 0
    @State private var composerHeight: CGFloat = 60

    private var isTrip: Bool { kind == .trip }
    private var knowsMe: Bool { me != nil }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ZStack(alignment: .bottom) {
                    ledgerForm
                    if showsChat {
                        Color.black.opacity(0.18)
                            .contentShape(Rectangle())
                            .onTapGesture { collapseChat() }
                            .accessibilityLabel("收起对话，查看表单")
                            .accessibilityAddTraits(.isButton)
                        CreateLedgerConversation(assistant: assistant, isTrip: isTrip, datesIgnored: datesIgnored,
                            pendingSend: $pendingSend, height: $conversationHeight, onCollapse: collapseChat) {
                            assistant.resumeAfterSignIn(current: currentInput, knowsMe: knowsMe)
                        }
                            .frame(height: min(conversationHeight, geometry.size.height * 0.58))
                            .background {
                                Color.pageBackground
                                    .overlay(alignment: .top) {
                                        LinearGradient(colors: [Color.pageBackground.opacity(0), Color.pageBackground],
                                            startPoint: .top, endPoint: .bottom)
                                            .frame(height: 28)
                                            .offset(y: -28)
                                    }
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if !showsChat && !assistant.messages.isEmpty {
                        Button { showsChat = true } label: {
                            HStack(spacing: 7) {
                                Image(systemName: assistant.isRunning ? "sparkles" : "bubble.left.and.bubble.right")
                                Text(assistant.isRunning ? "正在填写账本…" : assistant.revision > 0 ? "已更新表单 · 继续调整" : "查看 AI 回复")
                                    .lineLimit(1)
                                Image(systemName: "chevron.up").font(.caption2)
                            }
                            .font(.footnote)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                    }
                    LedgerFormComposer(text: $instruction, height: $composerHeight,
                        isRunning: assistant.isRunning, showsConversation: showsChat,
                        onFocus: { showsChat = true },
                        onSend: { text, origin in
                            addMember()
                            showsChat = true
                            datesIgnored = false
                            assistant.send(text, current: currentInput, knowsMe: knowsMe)
                            if let origin, let message = assistant.messages.last(where: { $0.isUser }) {
                                pendingSend = (message.id, origin)
                            }
                            if assistant.pendingSignIn != nil { UIApplication.shared.dismissKeyboard() }
                            if assistant.isRunning || assistant.pendingSignIn != nil { instruction = "" }
                        }, onStop: assistant.stop,
                        placeholder: isTrip ? "说说这趟旅行，帮你填…" : "说说这个账本，帮你填…")
                        .frame(height: composerHeight)
                }
                .background(Color.pageBackground)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: showsChat)
            .task(id: highlightRevision) {
                guard !highlightedFields.isEmpty else { return }
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { highlightedFields = [] }
            }
            .onChange(of: assistant.revision) { _, _ in
                if let proposal = assistant.proposal {
                    apply(proposal)
                    if !showsChat { highlightChanges() }
                }
            }
            .onDisappear { assistant.stop() }
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .navigationTitle(isTrip ? "新旅行" : "新账本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建", systemImage: "checkmark", action: create).disabled(!missing.isEmpty || assistant.isRunning)
                        .accessibilityIdentifier("create-confirm")
                }
            }
        }
    }

    private var ledgerForm: some View {
        Form {
            Section {
                TextField(isTrip ? "去哪儿，如「冲绳」" : "账本名称，如「702 合租」", text: $name)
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
            Section(isTrip ? "同行" : "一起记的人") {
                HStack(spacing: Spacing.m) {
                    if let me {
                        AvatarView(name: me.displayName, avatar: me.avatar, size: 28)
                        Text("你 · \(me.displayName)")
                    } else {
                        AvatarView(name: myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "你" : myName, size: 28)
                        TextField("你的名字", text: $myName)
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
                TextField(isTrip ? "添加同行的人" : "添加", text: $memberDraft)
                    .submitLabel(.done)
                    .onSubmit(addMember)
            }
            .listRowBackground(rowHighlight("members"))
            Section("钱") {
                if isTrip {
                    Picker("当地用", selection: Binding(get: { currency }, set: { value in
                        if settlementCurrency == currency { settlementCurrency = value }
                        currency = value
                    })) { ForEach(currencyOptions, id: \.self) { Text(CurrencyPresets.label($0)).tag($0) } }
                    Picker("回来按", selection: $settlementCurrency) {
                        ForEach(currencyOptions, id: \.self) { Text(CurrencyPresets.label($0) + "结算").tag($0) }
                    }
                } else {
                    Picker("用", selection: $currency) { ForEach(currencyOptions, id: \.self) { Text(CurrencyPresets.label($0)).tag($0) } }
                }
            }
            .listRowBackground(rowHighlight("currency"))
            Section {
                TextField(isTrip ? "如「自驾，住那霸」" : "如「房租水电，按人头分」", text: $note, axis: .vertical).lineLimit(1...3)
                    .listRowBackground(rowHighlight("note"))
            } header: {
                Text("备注（可选）")
            } footer: {
                Text("备注会告诉 AI，帮它判断地点、分类和默认分摊。")
            }
            if let error { Text(error).foregroundStyle(.red).listRowBackground(Color.cardBackground) }
        }
        .disabled(assistant.isRunning)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
    }

    private var currencyOptions: [String] {
        Array(Set(CurrencyPresets.common + [currency, settlementCurrency])).sorted()
    }

    private var span: String? {
        guard let startsOn, let endsOn else { return nil }
        return NewLedgerForm.span(startsOn: Self.day(startsOn), endsOn: Self.day(endsOn))
    }

    private var missing: [String] {
        NewLedgerForm.missing(name: name, isTrip: isTrip, hasStart: startsOn != nil, hasEnd: endsOn != nil, needsMyName: !knowsMe, myName: myName)
    }

    private func collapseChat() {
        showsChat = false
        pendingSend = nil
        highlightChanges()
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
        do { try onCreate(currentInput) } catch { self.error = error.localizedDescription }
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

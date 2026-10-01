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

    @Environment(\.dismiss) private var dismiss
    var knowsMe: Bool
    var me: Profile?
    var onCreate: (NewLedgerInput) throws -> Void
    @State private var name = ""
    @State private var note = ""
    @State private var members: [String] = []
    @State private var memberDraft = ""
    @State private var currency = "CNY"
    @State private var settlementCurrency = "CNY"
    @State private var hasDates = false
    @State private var startsOn = Date()
    @State private var endsOn = Date()
    @State private var myName = ""
    @State private var cover: String?
    @State private var error: String?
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
                        conversation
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
                            assistant.send(text, current: currentInput, knowsMe: knowsMe)
                            if let origin, let message = assistant.messages.last(where: { $0.isUser }) {
                                pendingSend = (message.id, origin)
                            }
                            if assistant.pendingSignIn != nil { UIApplication.shared.dismissKeyboard() }
                            if assistant.isRunning || assistant.pendingSignIn != nil { instruction = "" }
                        }, onStop: assistant.stop)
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
            .navigationTitle("新建账本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建", action: create).disabled(!canCreate || assistant.isRunning)
                        .accessibilityIdentifier("create-confirm")
                }
            }
        }
    }

    private var ledgerForm: some View {
        Form {
            Section {
                TextField("账本名称", text: $name)
                    .accessibilityIdentifier("create-name")
                    .listRowBackground(rowHighlight("name"))
                TextField("描述，如「冲绳自驾 5 天，住那霸」", text: $note, axis: .vertical).lineLimit(1...3)
                    .listRowBackground(rowHighlight("note"))
            } footer: {
                Text("描述会告诉 AI，帮它判断地点、分类和默认分摊。")
            }
            Section("成员") {
                let myself = me?.displayName ?? myName.trimmingCharacters(in: .whitespacesAndNewlines)
                HStack(spacing: Spacing.m) {
                    AvatarView(name: myself.isEmpty ? "我" : myself, avatar: me?.avatar, size: 28)
                    Text(myself.isEmpty ? "我" : "我（\(myself)）")
                }
                ForEach(members, id: \.self) { member in
                    HStack(spacing: Spacing.m) {
                        AvatarView(name: member, size: 28)
                        Text(member)
                    }
                }
                    .onDelete { members.remove(atOffsets: $0) }
                TextField("添加成员", text: $memberDraft)
                    .submitLabel(.done)
                    .onSubmit(addMember)
            }
            .listRowBackground(rowHighlight("members"))
            Section("币种") {
                Picker("记账币种", selection: Binding(get: { currency }, set: { value in
                    if settlementCurrency == currency { settlementCurrency = value }
                    currency = value
                })) { ForEach(Array(Set(CurrencyPresets.common + [currency, settlementCurrency])).sorted(), id: \.self) { Text($0).tag($0) } }
                Picker("结算币种", selection: $settlementCurrency) { ForEach(Array(Set(CurrencyPresets.common + [currency, settlementCurrency])).sorted(), id: \.self) { Text($0).tag($0) } }
            }
            .listRowBackground(rowHighlight("currency"))
            Section("日期") {
                Toggle("设置起止日期", isOn: $hasDates)
                if hasDates {
                    DatePicker("开始", selection: $startsOn, displayedComponents: .date)
                        .onChange(of: startsOn) { _, start in if endsOn < start { endsOn = start } }
                    DatePicker("结束", selection: $endsOn, in: startsOn..., displayedComponents: .date)
                }
            }
            .listRowBackground(rowHighlight("dates"))
            if !knowsMe {
                Section {
                    TextField("你的名字", text: $myName)
                } header: {
                    Text("第一次使用")
                } footer: {
                    Text("之后建账本会自动把你加为成员，可在设置里修改。")
                }
                .listRowBackground(Color.cardBackground)
            }
            if let error { Text(error).foregroundStyle(.red).listRowBackground(Color.cardBackground) }
        }
        .disabled(assistant.isRunning)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    HStack {
                        Text("只帮你填写这份账本")
                        Spacer()
                        Button(action: collapseChat) {
                            Image(systemName: "chevron.down").padding(10)
                        }
                        .accessibilityLabel("收起对话")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if assistant.messages.isEmpty {
                        Text("告诉我这次和谁、去哪里，我来帮你填写。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                    }
                    ForEach(assistant.messages) { message in
                        if message.isUser {
                            SendingUserBubble(text: message.text,
                                origin: pendingSend?.id == message.id ? pendingSend?.origin : nil,
                                onLand: { if pendingSend?.id == message.id { pendingSend = nil } })
                        } else if pendingSend == nil || message.id != assistant.messages.last?.id {
                            HStack(alignment: .bottom) {
                                Group {
                                    if message.text.isEmpty {
                                        HStack(spacing: 8) {
                                            ProgressView()
                                            Text("正在整理…").foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Text(message.text).textSelection(.enabled)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 18))
                                Spacer(minLength: 48)
                            }
                        }
                    }
                    if assistant.pendingSignIn != nil {
                        AISignInPanel(context: .form, onManual: collapseChat) {
                            assistant.resumeAfterSignIn(current: currentInput, knowsMe: knowsMe)
                        }
                        .padding(Spacing.l)
                        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    }
                    if assistant.revision > 0 && !assistant.isRunning && pendingSend == nil {
                        Button {
                            collapseChat()
                        } label: {
                            Label("查看已填写的表单", systemImage: "checkmark.circle.fill")
                        }
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                    }
                    Color.clear.frame(height: 1).id("latest-message")
                }
                .font(.body)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { conversationHeight = $0 }
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: assistant.messages.last?.text) { _, _ in
                proxy.scrollTo("latest-message", anchor: .bottom)
            }
        }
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

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (knowsMe || !myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        NewLedgerInput(name: name, note: note, members: members, currency: currency, settlementCurrency: settlementCurrency,
                       startsOn: hasDates ? Self.day(startsOn) : nil, endsOn: hasDates ? Self.day(endsOn) : nil,
                       myName: knowsMe ? nil : myName, cover: cover)
    }

    private func apply(_ proposal: LedgerProposal) {
        changedFields = []
        if name != proposal.name { changedFields.insert("name") }
        if note != (proposal.note ?? "") { changedFields.insert("note") }
        if members != proposal.members { changedFields.insert("members") }
        if currency != proposal.currency || settlementCurrency != (proposal.settlementCurrency ?? proposal.currency) { changedFields.insert("currency") }
        if currentInput.startsOn != proposal.startsOn || currentInput.endsOn != proposal.endsOn { changedFields.insert("dates") }
        name = proposal.name
        note = proposal.note ?? ""
        members = proposal.members
        currency = proposal.currency
        settlementCurrency = proposal.settlementCurrency ?? proposal.currency
        if !knowsMe { myName = proposal.myName ?? myName }
        cover = proposal.cover ?? cover
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let start = proposal.startsOn.flatMap(formatter.date(from:))
        let end = proposal.endsOn.flatMap(formatter.date(from:))
        hasDates = start != nil || end != nil
        if hasDates {
            startsOn = start ?? end ?? Date()
            endsOn = end ?? startsOn
        }
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

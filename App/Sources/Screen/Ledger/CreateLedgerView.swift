import SwiftUI

struct NewLedgerInput {
    var name: String
    var note: String
    var members: [String]
    var currency: String
    var settlementCurrency: String
    var startsOn: String?
    var endsOn: String?
    var myName: String?
}

struct CreateLedgerView: View {
    private static let currencies = ["CNY", "USD", "JPY", "HKD", "EUR", "SGD", "TWD", "KRW", "GBP", "AUD", "THB"]

    @Environment(\.dismiss) private var dismiss
    var knowsMe: Bool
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
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("账本名称", text: $name)
                    TextField("描述，如「冲绳自驾 5 天，住那霸」", text: $note, axis: .vertical).lineLimit(1...3)
                } footer: {
                    Text("描述会告诉 AI，帮它判断地点、分类和默认分摊。")
                }
                Section("成员") {
                    Label(knowsMe ? "我" : (myName.isEmpty ? "我" : "\(myName)（我）"), systemImage: "person.fill").foregroundStyle(.tint)
                    ForEach(members, id: \.self) { Text($0) }
                        .onDelete { members.remove(atOffsets: $0) }
                    TextField("添加成员", text: $memberDraft)
                        .submitLabel(.done)
                        .onSubmit(addMember)
                }
                Section("币种") {
                    Picker("记账币种", selection: $currency) { ForEach(Self.currencies, id: \.self) { Text($0).tag($0) } }
                        .onChange(of: currency) { old, new in if settlementCurrency == old { settlementCurrency = new } }
                    Picker("结算币种", selection: $settlementCurrency) { ForEach(Self.currencies, id: \.self) { Text($0).tag($0) } }
                }
                Section("日期") {
                    Toggle("设置起止日期", isOn: $hasDates)
                    if hasDates {
                        DatePicker("开始", selection: $startsOn, displayedComponents: .date)
                            .onChange(of: startsOn) { _, start in if endsOn < start { endsOn = start } }
                        DatePicker("结束", selection: $endsOn, in: startsOn..., displayedComponents: .date)
                    }
                }
                if !knowsMe {
                    Section {
                        TextField("你的名字", text: $myName)
                    } header: {
                        Text("第一次使用")
                    } footer: {
                        Text("之后建账本会自动把你加为成员，可在设置里修改。")
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .navigationTitle("新建账本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建", action: create).disabled(!canCreate)
                }
            }
        }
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
        let input = NewLedgerInput(name: name, note: note, members: members, currency: currency, settlementCurrency: settlementCurrency,
                                   startsOn: hasDates ? Self.day(startsOn) : nil, endsOn: hasDates ? Self.day(endsOn) : nil,
                                   myName: knowsMe ? nil : myName)
        do { try onCreate(input) } catch { self.error = error.localizedDescription }
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

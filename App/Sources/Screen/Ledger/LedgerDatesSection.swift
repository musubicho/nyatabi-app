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
                Picker("时区", selection: Binding(get: { model.timeZone }, set: { model.setTimeZone($0) })) {
                    ForEach(Array(Set(PlanFormView.zones + [model.timeZone, TimeZone.current.identifier])).sorted(), id: \.self) {
                        Text(PlanFormView.zoneName($0)).tag($0)
                    }
                }
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                Button("去掉日期，转成账本", role: .destructive) {
                    if model.snapshot.planCount == 0 { model.setDates(nil) } else { confirmsRemoval = true }
                }
                .accessibilityIdentifier("settings-to-ledger")
                .confirmationDialog("这趟旅行有 \(model.snapshot.planCount) 项行程", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("转成账本", role: .destructive) { model.setDates(nil) }
                        .accessibilityIdentifier("settings-to-ledger-confirm")
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("转成账本后行程不再显示，加回日期会恢复。")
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
                Button("加上日期，转成旅行") { adding = true }
                    .accessibilityIdentifier("settings-to-trip")
            }
        } header: {
            Text("日期")
        } footer: {
            Text(model.dates == nil ? "加上日期后，首页和账本页会按天显示行程。" : "时区用来安排行程的当地时间。")
        }
        .listRowBackground(Color.cardBackground)
    }
}

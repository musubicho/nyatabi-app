import SwiftUI

struct TripDateRows: View {
    var start: Date?
    var end: Date?
    var onChange: (Date?, Date?) -> Void

    var body: some View {
        Group {
            row("出发", "date-start", start, from: .distantPast) { value in
                onChange(value, end.map { max($0, value) })
            }
            row("回来", "date-end", end, from: start ?? .distantPast) { onChange(start, $0) }
        }
        .environment(\.locale, Locale(identifier: "zh-Hans"))
    }

    @ViewBuilder
    private func row(_ title: String, _ id: String, _ value: Date?, from lower: Date, set: @escaping (Date) -> Void) -> some View {
        if let value {
            DatePicker(title, selection: Binding(get: { value }, set: set), in: lower..., displayedComponents: .date)
                .accessibilityIdentifier(id)
        } else {
            LabeledContent(title) {
                Button("选择") { set(lower == .distantPast ? Calendar.current.startOfDay(for: .now) : lower) }
                    .foregroundStyle(Color.accentColor)
                    .accessibilityIdentifier(id)
            }
        }
    }
}

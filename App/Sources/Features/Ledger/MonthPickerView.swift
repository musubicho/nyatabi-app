import LedgerDomain
import LedgerPersistence
import SwiftUI

struct MonthPickerYear: Identifiable {
    struct Month: Identifiable {
        var month: LedgerMonth
        var label: String
        var name: String
        var minor: Int64
        var isEnabled: Bool
        var id: LedgerMonth { month }
    }

    var year: Int
    var total: Money
    var months: [Month]
    var id: Int { year }
}

struct MonthPickerView: View {
    var years: [MonthPickerYear]
    var currency: String
    var selected: LedgerMonth
    var onPick: (LedgerMonth) -> Void
    var onClose: () -> Void

    private var scale: Int64 { max(1, years.flatMap(\.months).map(\.minor).max() ?? 1) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        ForEach(years) { year in
                            section(year).id(year.year)
                        }
                    }
                    .padding(Spacing.l)
                }
                .onAppear { proxy.scrollTo(selected.year, anchor: .center) }
            }
            .background(Color.pageBackground)
            .navigationTitle("Choose Month")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: onClose)
                }
            }
        }
    }

    private func section(_ year: MonthPickerYear) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: String(year.year)).font(.system(.title3, design: .rounded, weight: .bold))
                Spacer()
                Text(year.total.formatted).font(.system(.footnote, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s), count: 4), spacing: Spacing.s) {
                ForEach(year.months) { cell($0) }
            }
        }
    }

    private func cell(_ month: MonthPickerYear.Month) -> some View {
        let isSelected = month.month == selected
        let heat = month.minor > 0 ? 0.08 + 0.3 * (Double(month.minor) / Double(scale)).squareRoot() : 0
        return Button { onPick(month.month) } label: {
            VStack(spacing: 2) {
                Text(month.label).font(.subheadline.weight(.semibold))
                Text(month.minor > 0 ? compact(month.minor) : "–")
                    .font(.system(.caption2, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.accentColor.opacity(heat), in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Spacing.m, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!month.isEnabled)
        .opacity(month.isEnabled ? 1 : 0.35)
        .accessibilityLabel(month.minor > 0 ? "\(month.name), \(Money(minor: month.minor, currency: currency).formatted)" : month.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func compact(_ minor: Int64) -> String {
        Money(minor: minor, currency: currency).decimal
            .formatted(.currency(code: currency).notation(.compactName).precision(.significantDigits(1...2)))
    }
}

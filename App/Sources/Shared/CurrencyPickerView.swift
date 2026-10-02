import SwiftUI

struct CurrencyPickerView: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        List {
            if query.isEmpty {
                section(Text("Common"), CurrencyPresets.common)
                section(Text("All Currencies"), CurrencyPresets.all.filter { !CurrencyPresets.common.contains($0) })
            } else {
                section(nil, CurrencyPresets.all.filter { CurrencyPresets.label($0).localizedStandardContains(query) })
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .searchable(text: $query, prompt: Text("Code or name"))
        .navigationTitle("Currency")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: Text?, _ codes: [String]) -> some View {
        Section {
            ForEach(codes, id: \.self) { code in
                Button {
                    selection = code
                    dismiss()
                } label: {
                    HStack(spacing: Spacing.m) {
                        Text(code).font(.body.weight(.semibold)).monospaced()
                        Text(CurrencyPresets.name(code) ?? "").foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: Spacing.s)
                        if code == selection { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                }
                .foregroundStyle(Color(uiColor: .label))
                .accessibilityAddTraits(code == selection ? .isSelected : [])
            }
        } header: {
            title
        }
        .listRowBackground(Color.cardBackground)
    }
}

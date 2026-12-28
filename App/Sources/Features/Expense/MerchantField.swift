import LedgerDomain
import SwiftUI

// The merchant field leads with the category icon, so a guessed category shows while the keyboard covers the chips below.
struct MerchantField: View {
    @Binding var merchant: String
    @Binding var category: String

    var body: some View {
        HStack(spacing: Spacing.s) {
            Menu { CategoryPicker(selection: $category) } label: {
                Image(decorative: CategoryStyle.illustration(for: category))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 26, height: 26)
                    .saturation(category.isEmpty ? 0 : 1)
                    .opacity(category.isEmpty ? 0.35 : 1)
                    .contentTransition(.opacity)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Category"))
            .accessibilityValue(Text(category.isEmpty ? String(localized: "Uncategorized") : CategoryPresets.displayName(for: category) ?? category))
            .accessibilityIdentifier("expense-category-icon")
            Divider().frame(height: 22)
            TextField("Merchant or item", text: $merchant)
        }
        .padding(.leading, Spacing.xs)
        .padding(.trailing, Spacing.l)
        .frame(height: 44)
        .background(Color.cardBackground, in: Capsule())
    }
}

struct CategoryPicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Category", selection: $selection) {
            Text("Uncategorized").tag("")
            ForEach(CategoryPresets.all, id: \.id) { Text($0.name).tag($0.id) }
        }
    }
}

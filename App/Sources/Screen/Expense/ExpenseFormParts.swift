import LedgerDomain
import LedgerPersistence
import SwiftUI

struct FormCard<Content: View>: View {
    var title: String?
    var hint: String?
    var highlighted = false
    var onAddGuest: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if title != nil || hint != nil {
                HStack(alignment: .firstTextBaseline) {
                    if let title { Text(title).font(.subheadline.weight(.semibold)) }
                    Spacer()
                    if let onAddGuest {
                        Button("Guest", systemImage: "plus", action: onAddGuest)
                            .font(.subheadline).frame(minHeight: 44)
                    } else if let hint { Text(hint).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel)).monospacedDigit() }
                }
                if onAddGuest != nil, let hint { Text(hint).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
            }
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? Color.accentColor.opacity(0.18) : .cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}

struct FormSectionTitle: View {
    var text: String
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel)).padding(.horizontal, 14)
    }
}

struct PeoplePicker: View {
    var participants: [Participant]
    var selected: Set<EntityID>
    var dimsUnselected: Bool
    var size: CGFloat = 42
    var onTap: (EntityID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: size * 0.32) {
                ForEach(participants) { person in
                    let on = selected.contains(person.id)
                    Button { onTap(person.id) } label: {
                        VStack(spacing: 4) {
                            AvatarView(name: person.name, avatar: person.avatar, size: size)
                                .opacity(dimsUnselected && !on ? 0.3 : 1)
                                .saturation(dimsUnselected && !on ? 0 : 1)
                                .padding(3)
                                .overlay(Circle().strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
                                .overlay(alignment: .topTrailing) {
                                    if on {
                                        Image(systemName: "checkmark").font(.system(size: size * 0.2, weight: .heavy)).foregroundStyle(Color.pageBackground)
                                            .frame(width: size * 0.38, height: size * 0.38)
                                            .background(Color.accentColor, in: Circle())
                                            .overlay(Circle().strokeBorder(Color.cardBackground, lineWidth: 1.5))
                                    }
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    if person.isGuest { AvatarView.guestBadge(size: size) }
                                }
                            if size > 32 {
                                Text(person.name).font(.caption2.weight(on ? .semibold : .regular))
                                    .foregroundStyle(on ? Color(uiColor: .label) : Color(uiColor: .secondaryLabel))
                                    .lineLimit(1).frame(maxWidth: size + 26)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(person.isGuest ? String(localized: "\(person.name), guest") : person.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }
}

struct AmountHeader: View {
    @Binding var amount: String
    @Binding var currency: String
    var currencies: [String]
    var approx: String?
    var locked: Bool
    var focus: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                Menu {
                    Picker("Currency", selection: $currency) {
                        ForEach(currencies, id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(currency)
                        if !locked { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: .label))
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(Color.cardBackground, in: Capsule())
                }
                .disabled(locked)
                .accessibilityLabel("Currency \(currency)")
                TextField("0", text: $amount)
                    .font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit()
                    .keyboardType(.decimalPad)
                    .onChange(of: amount) { _, text in
                        let digits = text.filter { $0.isASCII && ($0.isNumber || $0 == ".") }
                        if digits != text { amount = digits }
                    }
                    .focused(focus)
                    .disabled(locked)
                    .accessibilityLabel("Amount")
            }
            if locked {
                Label("Total of the items; edit the items to change the amount", systemImage: "lock.fill").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
            } else if let approx {
                Text(approx).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel)).monospacedDigit()
            }
        }
    }
}

struct MetaChip: View {
    var title: String
    var image: String?
    var tint: Color = Color(uiColor: .label)

    var body: some View {
        HStack(spacing: 5) {
            if let image { Image(decorative: image).resizable().scaledToFit().frame(width: 22, height: 22) }
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(tint)
        }
        .padding(.leading, image == nil ? 12 : 6).padding(.trailing, 12).padding(.vertical, 6)
        .background(Color.cardBackground, in: Capsule())
    }
}

struct CategoryGrid: View {
    @Binding var category: String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(CategoryPresets.all, id: \.id) { preset in
                let on = category == preset.id
                Button { category = on ? "" : preset.id } label: {
                    VStack(spacing: 3) {
                        Image(decorative: CategoryStyle.illustration(for: preset.id)).resizable().scaledToFit().frame(width: 34, height: 34)
                        Text(preset.name).font(.caption).foregroundStyle(on ? Color.accentColor : Color(uiColor: .label))
                            .fontWeight(on ? .semibold : .regular).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                    .background(on ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct CapsuleField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Color.cardBackground, in: Capsule())
    }
}

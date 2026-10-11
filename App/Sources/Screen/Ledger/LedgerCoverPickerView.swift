import LedgerDomain
import SwiftUI

struct LedgerCoverBadge: View {
    var cover: String
    var size: CGFloat

    var body: some View {
        Image("cover-" + cover)
            .resizable().scaledToFit()
            .frame(width: size * 0.72, height: size * 0.72)
            .frame(width: size, height: size)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct LedgerCoverPickerView: View {
    var selection: String
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: Spacing.l)], spacing: Spacing.l) {
                    ForEach(LedgerCovers.all, id: \.self) { cover in
                        Button {
                            onPick(cover)
                            dismiss()
                        } label: {
                            LedgerCoverBadge(cover: cover, size: 64)
                                .padding(Spacing.xs)
                                .overlay(RoundedRectangle(cornerRadius: 16 + Spacing.xs, style: .continuous)
                                    .stroke(Color.accentColor, lineWidth: 2.5)
                                    .opacity(cover == selection ? 1 : 0))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(LedgerCoverPickerView.label(for: cover))
                        .accessibilityAddTraits(cover == selection ? .isSelected : [])
                    }
                }
                .padding(Spacing.l)
            }
            .background(Color.pageBackground)
            .navigationTitle("Choose Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
    }

    static func label(for cover: String) -> String {
        switch cover {
        case "snow": String(localized: "Snow")
        case "camping": String(localized: "Camping")
        case "island": String(localized: "Island")
        case "hotpot": String(localized: "Hot Pot")
        case "cake": String(localized: "Cake")
        case "beer": String(localized: "Beer")
        case "apartment": String(localized: "Apartment")
        case "couple": String(localized: "Couple")
        case "family": String(localized: "Family")
        case "football": String(localized: "Sports")
        case "hongbao": String(localized: "Red Envelope")
        case "cart": String(localized: "Shopping")
        case "fuji": String(localized: "Mount Fuji")
        case "city": String(localized: "City")
        case "suitcase": String(localized: "Suitcase")
        case "onsen": String(localized: "Hot Spring")
        case "car": String(localized: "Road Trip")
        case "train": String(localized: "Train")
        case "torii": String(localized: "Shrine")
        case "sakura": String(localized: "Cherry Blossoms")
        case "themepark": String(localized: "Theme Park")
        case "ramen": String(localized: "Ramen")
        case "cafe": String(localized: "Café")
        case "concert": String(localized: "Concert")
        case "pet": String(localized: "Pet")
        case "wedding": String(localized: "Wedding")
        case "study": String(localized: "Study")
        case "baby": String(localized: "Baby")
        default: String(localized: "Notebook")
        }
    }
}

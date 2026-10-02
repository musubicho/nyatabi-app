import SwiftUI
import UIKit

enum Avatars {
    static let groups: [(title: String, items: KeyValuePairs<String, String>)] = [
        (String(localized: "Animals"), [
            "neko": String(localized: "Kitten"), "shiba": String(localized: "Shiba Inu"), "panda": String(localized: "Panda"), "usagi": String(localized: "Bunny"), "kaeru": String(localized: "Frog"), "penguin": String(localized: "Penguin"),
            "hamster": String(localized: "Hamster"), "kitsune": String(localized: "Fox"), "tanuki": String(localized: "Tanuki"), "onigiri": String(localized: "Onigiri"), "taiyaki": String(localized: "Taiyaki"), "dango": String(localized: "Dango"),
        ]),
        (String(localized: "People"), [
            "seifuku": String(localized: "Sailor Uniform"), "gakuran": String(localized: "Student"), "miko": String(localized: "Shrine Maiden"), "ninja": String(localized: "Ninja"), "chef": String(localized: "Chef"), "tabibito": String(localized: "Traveler"),
            "salaryman": String(localized: "Office Worker"), "barista": String(localized: "Barista"), "yukata": String(localized: "Yukata"), "gamer": String(localized: "Gamer"), "nekomimi": String(localized: "Cat Ears"), "samurai": String(localized: "Samurai"),
        ]),
        (String(localized: "Japanese"), [
            "maneki": String(localized: "Lucky Cat"), "daruma": String(localized: "Daruma"), "kappa": String(localized: "Kappa"), "teruteru": String(localized: "Teru Teru Bozu"), "kitsunemen": String(localized: "Fox Mask"), "koinobori": String(localized: "Carp Streamer"),
            "fujisan": String(localized: "Mount Fuji"), "shika": String(localized: "Deer"), "kokeshi": String(localized: "Kokeshi"), "omamori": String(localized: "Omamori"), "tengu": String(localized: "Tengu"), "karakasa": String(localized: "Paper Umbrella"),
        ]),
    ]
}

struct AvatarView: View {
    private static let palette: [Color] = [.indigo, .green, .orange, .pink, .teal, .purple, .blue, .brown]

    var name: String
    var avatar: String?
    var size: CGFloat = 28
    var isGuest = false

    var body: some View {
        Group {
            // A newer peer can sync a key this build ships no sticker for; fall back to the letter.
            if let avatar, let image = UIImage(named: "avatar-" + avatar) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.06)
                    .frame(width: size, height: size)
                    .background(Color.kin.opacity(0.14), in: Circle())
            } else {
                Text(name.prefix(1).uppercased())
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Self.palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % Self.palette.count], in: Circle())
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isGuest { Self.guestBadge(size: size) }
        }
        .accessibilityHidden(true)
    }

    static func guestBadge(size: CGFloat) -> some View {
        Image(decorative: "musubi-guest")
            .resizable().scaledToFit()
            .frame(width: max(16, size * 0.44), height: max(16, size * 0.44))
            .background(Color.cardBackground, in: Circle())
            .offset(x: 2, y: 2)
            .accessibilityHidden(true)
    }
}

struct AvatarBadge: View {
    var name: String
    var avatar: String?
    var size: CGFloat

    var body: some View {
        if let avatar, let image = UIImage(named: "avatar-" + avatar) {
            Image(uiImage: image).resizable().scaledToFit()
                .frame(width: size * 0.64, height: size * 0.64)
                .frame(width: size, height: size)
                .background(Color.kin.opacity(0.3), in: Circle())
                .accessibilityHidden(true)
        } else {
            AvatarView(name: name, avatar: nil, size: size)
        }
    }
}

struct AvatarPicker: View {
    var name: String
    var selection: String?
    var onPick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: Spacing.l)], alignment: .leading, spacing: Spacing.l) {
                    Section { cell(nil, label: String(localized: "Initial")) }
                    ForEach(Avatars.groups, id: \.title) { group in
                        Section {
                            ForEach(group.items, id: \.key) { cell($0.key, label: $0.value) }
                        } header: {
                            Text(group.title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, Spacing.s)
                        }
                    }
                }
                .padding(Spacing.l)
            }
            .background(Color.pageBackground)
            .navigationTitle("Choose Avatar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }

    private func cell(_ key: String?, label: String) -> some View {
        Button {
            onPick(key)
            dismiss()
        } label: {
            AvatarView(name: name, avatar: key, size: 64)
                .padding(Spacing.xs)
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2.5).opacity(key == selection ? 1 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(key == selection ? .isSelected : [])
    }
}

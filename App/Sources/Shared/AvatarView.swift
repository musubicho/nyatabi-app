import SwiftUI
import UIKit

enum Avatars {
    static let groups: [(title: String, items: KeyValuePairs<String, String>)] = [
        ("动物", [
            "neko": "小猫", "shiba": "柴犬", "panda": "熊猫", "usagi": "兔子", "kaeru": "青蛙", "penguin": "企鹅",
            "hamster": "仓鼠", "kitsune": "狐狸", "tanuki": "狸猫", "onigiri": "饭团", "taiyaki": "鲷鱼烧", "dango": "团子",
        ]),
        ("人物", [
            "seifuku": "水手服", "gakuran": "学生", "miko": "巫女", "ninja": "忍者", "chef": "厨师", "tabibito": "旅行者",
            "salaryman": "上班族", "barista": "咖啡师", "yukata": "浴衣", "gamer": "玩家", "nekomimi": "猫耳", "samurai": "武士",
        ]),
        ("和风", [
            "maneki": "招财猫", "daruma": "达摩", "kappa": "河童", "teruteru": "晴天娃娃", "kitsunemen": "狐面", "koinobori": "鲤鱼旗",
            "fujisan": "富士山", "shika": "小鹿", "kokeshi": "木芥子", "omamori": "御守", "tengu": "天狗", "karakasa": "唐伞",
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
                    cell(nil, label: "文字头像")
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
            .navigationTitle("选择头像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭", systemImage: "xmark") { dismiss() } }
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

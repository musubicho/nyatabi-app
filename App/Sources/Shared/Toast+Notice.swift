import SwiftUI
import UIKit

extension Toast {
    struct Notice {
        struct Person {
            var name: String
            var avatar: String?
            var isAgent = false
        }

        let key: String
        var count = 1
        var sender: Person
        var previous: Person?
        var place: String
        var body: String
        var photos = 0
        var mentioned = false
        var thumbnail: UIImage?
        var open: () -> Void

        var title: String { count > 1 ? String(localized: "\(count) new") : sender.name }

        var lead: String? {
            if count > 1 { return String(localized: "\(sender.name): ") }
            guard photos > 0, !body.isEmpty else { return nil }
            return photos > 1 ? String(localized: "\(photos) photos · ") : String(localized: "Photo · ")
        }

        var text: String {
            if !body.isEmpty { return body }
            return photos > 1 ? String(localized: "\(photos) photos") : String(localized: "Photo")
        }

        func merged(with next: Notice) -> Notice {
            var merged = next
            merged.count = count + 1
            merged.previous = next.sender.name == sender.name ? previous : sender
            merged.mentioned = mentioned || next.mentioned
            return merged
        }
    }

    static func notify(_ notice: Notice) {
        center.present(ToastModel.Item(message: notice.title, detail: notice.text, style: .plain, merge: nil, notice: notice))
    }

    static func updateNotice(key: String, thumbnail: UIImage) {
        center.updateNotice(key: key) { $0.thumbnail = thumbnail }
    }
}

struct NoticeContent: View {
    let notice: Toast.Notice

    var body: some View {
        HStack(spacing: 11) {
            avatars
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(notice.title).font(.subheadline.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                    Text(notice.place).font(.footnote).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Text(line)
                    .font(.subheadline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if notice.photos > 0 { thumbnail }
        }
        .padding(.vertical, 10)
        .padding(.leading, 10)
        .padding(.trailing, notice.photos > 0 ? 10 : 18)
    }

    private var line: AttributedString {
        var lead = AttributedString(notice.lead ?? "")
        lead.foregroundColor = .secondary
        return lead + AttributedString(notice.text)
    }

    @ViewBuilder private func avatar(_ person: Toast.Notice.Person, size: CGFloat) -> some View {
        if person.isAgent {
            GroupAgentAvatar(size: size)
        } else {
            AvatarView(name: person.name, avatar: person.avatar, size: size)
        }
    }

    private var avatars: some View {
        ZStack(alignment: .bottomTrailing) {
            avatar(notice.sender, size: 42)
                .frame(width: notice.previous == nil ? 42 : 54, height: 42, alignment: .leading)
            if let previous = notice.previous {
                avatar(previous, size: 28)
                    .background(Circle().stroke(Color.cardBackground, lineWidth: 4))
                    .offset(y: 2)
            } else if notice.mentioned {
                Text(verbatim: "@")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.accentColor, in: Circle())
                    .background(Circle().stroke(Color.cardBackground, lineWidth: 4))
                    .offset(x: 3, y: 3)
            }
        }
    }

    private var thumbnail: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.kin.opacity(0.16))
            .frame(width: 42, height: 42)
            .overlay {
                if let image = notice.thumbnail {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    MusubiIcon(symbol: "photo").font(.body).foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

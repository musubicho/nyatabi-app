import LedgerDomain
import LedgerPersistence
import SwiftUI

struct GroupBubble: View {
    let row: GroupRow
    var online = true
    var onReact: (String) -> Void = { _ in }
    var onPicture: (Int) -> Void = { _ in }
    var onLocation: () -> Void = {}
    var onRetry: () -> Void = {}
    var onStorage: () -> Void = {}

    var body: some View {
        if row.recalled {
            Text(row.mine ? String(localized: "You recalled a message") : String(localized: "\(row.sender) recalled a message"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.xs)
        } else {
            HStack(alignment: .top, spacing: Spacing.s) {
                if row.mine { Spacer(minLength: 56) }
                if !row.mine {
                    Group {
                        if row.isAgent { GroupAgentAvatar(size: 32) } else { AvatarView(name: row.sender, avatar: row.avatar, size: 32) }
                    }
                    .opacity(row.showsSender ? 1 : 0)
                }
                VStack(alignment: row.mine ? .trailing : .leading, spacing: Spacing.xs) {
                    if row.showsSender, !row.mine {
                        Text(row.sender).font(.caption).foregroundStyle(.secondary)
                    }
                    if let quote = row.quote { quoteView(quote) }
                    if let location = row.location { locationCard(location) }
                    if !row.pictures.isEmpty {
                        GroupPictureGrid(ledgerId: row.ledgerId, messageId: row.id, pictures: row.pictures, onTap: onPicture)
                    }
                    if !row.body.isEmpty { textBubble }
                    if !row.reactions.isEmpty { reactions }
                    footer
                }
                .overlay(alignment: .bottomLeading) { if row.mine { sending } }
                if !row.mine { Spacer(minLength: 56) }
            }
        }
    }

    private var textBubble: some View {
        Text(GroupText.attributed(row.body, mentions: row.mentionNames, mine: row.mine))
            .font(.body)
            .foregroundStyle(row.mine ? Color.white : Color.primary)
            .padding(.vertical, 9)
            .padding(.horizontal, 14)
            .background(row.mine ? Color.accentColor : Color.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .background(SendBubbleAnchor())
            .opacity(row.status == .sent ? 1 : 0.7)
            .animation(.easeOut(duration: 0.2), value: row.status == .sent)
            .textSelection(.disabled)
            .accessibilityIdentifier(row.isAgent ? "group-agent-bubble" : "group-bubble")
    }

    private func locationCard(_ location: GroupLocation) -> some View {
        Button(action: onLocation) {
            switch location {
            case let .point(point): GroupPlaceCard(point: point)
            case let .live(live): GroupLiveCard(row: row, live: live)
            }
        }
        .buttonStyle(.plain)
        .opacity(row.status == .sent ? 1 : 0.7)
    }

    private func quoteView(_ quote: GroupRow.Quote) -> some View {
        HStack(spacing: Spacing.s) {
            Capsule().fill(Color.accentColor.opacity(0.6)).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(quote.name).font(.caption.weight(.semibold))
                Text(quote.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var reactions: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(row.reactions, id: \.emoji) { reaction in
                Button { onReact(reaction.emoji) } label: {
                    Text(verbatim: "\(reaction.emoji) \(reaction.count)").monospacedDigit()
                }
                .buttonStyle(.capsule(reaction.mine ? .tint : .neutral))
                .controlSize(.small)
                .disabled(!online)
                .accessibilityLabel(Text(verbatim: "\(reaction.emoji), \(reaction.count)"))
            }
        }
    }

    // Beside the bubble rather than under it, so the row keeps its height when the message goes out and the bubble stays put.
    private var sending: some View {
        Text("Sending…")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize()
            .frame(width: 0, alignment: .trailing)
            .offset(x: -Spacing.s)
            .padding(.bottom, Spacing.xs)
            .opacity(row.status == .sending ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: row.status == .sending)
            .accessibilityHidden(row.status != .sending)
    }

    @ViewBuilder private var footer: some View {
        switch row.status {
        case .sending:
            EmptyView()
        case let .failed(code):
            HStack(spacing: Spacing.s) {
                Text(GroupText.failure(code)).font(.caption2).foregroundStyle(.red)
                if code == "STORAGE_FULL" {
                    Button("Manage Storage", action: onStorage).buttonStyle(.capsule(.tint)).controlSize(.small)
                } else {
                    Button("Retry", action: onRetry).buttonStyle(.capsule(.tint)).controlSize(.small)
                }
            }
        case .sent:
            if let invocation = row.invocation, invocation.endsRun {
                Text(invocation.footnote).font(.caption2).foregroundStyle(.secondary).padding(.leading, 6)
                    .accessibilityIdentifier("group-agent-invocation")
            }
            if row.edited { Text("Edited").font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

struct GroupPictureGrid: View {
    let ledgerId: EntityID
    let messageId: EntityID
    let pictures: [GroupRow.Picture]
    let onTap: (Int) -> Void

    var body: some View {
        if pictures.count == 1 {
            tile(0, size: size(of: pictures[0]))
        } else {
            LazyVGrid(columns: [GridItem(.fixed(110), spacing: Spacing.xs), GridItem(.fixed(110), spacing: Spacing.xs)], spacing: Spacing.xs) {
                ForEach(pictures.indices, id: \.self) { tile($0, size: CGSize(width: 110, height: 110)) }
            }
            .frame(width: 224)
        }
    }

    private func size(of picture: GroupRow.Picture) -> CGSize {
        let size = picture.size
        guard size.width > 0, size.height > 0 else { return CGSize(width: 200, height: 200) }
        let ratio = min(max(size.height / size.width, 0.5), 1.6)
        return CGSize(width: 220, height: (220 * ratio).rounded())
    }

    private func tile(_ index: Int, size: CGSize) -> some View {
        Button { onTap(index) } label: {
            GroupPictureView(ledgerId: ledgerId, picture: pictures[index])
                .frame(width: size.width, height: size.height)
                .background(MediaAnchor(id: GroupMedia.id(messageId, index), radius: 16))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo")
        .accessibilityIdentifier("group-photo")
    }
}

struct GroupPictureView: View {
    let ledgerId: EntityID
    let picture: GroupRow.Picture
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.kin.opacity(0.14)
            if let image = image ?? Self.placeholder(for: picture) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if case let .remote(remote) = picture, remote.isDeleted {
                VStack(spacing: Spacing.xs) {
                    MusubiIcon(symbol: "photo").font(.title3)
                    Text("Photo deleted").font(.caption2)
                }
                .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task(id: picture) { image = await load() }
    }

    static func placeholder(for picture: GroupRow.Picture) -> UIImage? {
        switch picture {
        case let .remote(image): image.isDeleted ? nil : ThumbHashImage.image(image.thumbhash)
        case let .local(image, _): ThumbHashImage.image(image.thumbhash)
        }
    }

    private func load() async -> UIImage? {
        switch picture {
        case let .local(image, directory):
            let url = directory.appending(path: image.thumbFile)
            return await Task.detached { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }.value
        case let .remote(remote):
            guard !remote.isDeleted else { return nil }
            return await GroupImageCache.shared.image(ledgerId: ledgerId, sha256: remote.thumb)
        }
    }
}

enum GroupText {
    static func attributed(_ body: String, mentions: [String], mine: Bool) -> AttributedString {
        var text = AttributedString(body)
        for name in Set(mentions) {
            var searchRange = text.startIndex..<text.endIndex
            while let range = text[searchRange].range(of: "@" + name) {
                text[range].font = .body.weight(.semibold)
                if !mine { text[range].foregroundColor = .accentColor }
                searchRange = range.upperBound..<text.endIndex
            }
        }
        return text
    }

    static func failure(_ code: String) -> String {
        switch code {
        case "STORAGE_FULL": String(localized: "Cloud storage is full")
        case "NOT_MEMBER", "NOT_FOUND": String(localized: "You're no longer on this trip")
        case "PAYLOAD_TOO_LARGE": String(localized: "Photo is too large")
        default: String(localized: "Couldn't send")
        }
    }
}

import LedgerDomain
import LedgerPersistence
import SwiftUI

struct GroupPictureGrid: View {
    static let width: CGFloat = 240
    private static let gap = Spacing.xs
    private static let outer: CGFloat = 16
    private static let inner: CGFloat = 6

    let ledgerId: EntityID
    let messageId: EntityID
    let pictures: [GroupRow.Picture]
    var uploading = false
    let onTap: (Int) -> Void

    private var half: CGFloat { (Self.width - Self.gap) / 2 }

    var body: some View {
        if pictures.allSatisfy(\.isDeleted) {
            deleted
        } else {
            switch pictures.count {
            case 1:
                tile(0, size: single, corners: .all)
            case 2:
                HStack(spacing: Self.gap) {
                    tile(0, size: CGSize(width: half, height: half), corners: [.topLeading, .bottomLeading])
                    tile(1, size: CGSize(width: half, height: half), corners: [.topTrailing, .bottomTrailing])
                }
            case 3:
                let side = ((Self.width - Self.gap) / 3).rounded()
                let main = Self.width - Self.gap - side
                let short = (main - Self.gap) / 2
                HStack(spacing: Self.gap) {
                    tile(0, size: CGSize(width: main, height: main), corners: [.topLeading, .bottomLeading])
                    VStack(spacing: Self.gap) {
                        tile(1, size: CGSize(width: side, height: short), corners: [.topTrailing])
                        tile(2, size: CGSize(width: side, height: short), corners: [.bottomTrailing])
                    }
                }
            default:
                let size = CGSize(width: half, height: half)
                VStack(spacing: Self.gap) {
                    HStack(spacing: Self.gap) {
                        tile(0, size: size, corners: [.topLeading])
                        tile(1, size: size, corners: [.topTrailing])
                    }
                    HStack(spacing: Self.gap) {
                        tile(2, size: size, corners: [.bottomLeading])
                        tile(3, size: size, corners: [.bottomTrailing], more: pictures.count - 4)
                    }
                }
            }
        }
    }

    private var single: CGSize {
        let size = pictures[0].size
        guard size.width > 0, size.height > 0 else { return CGSize(width: Self.width, height: Self.width) }
        let ratio = min(max(size.height / size.width, 0.5), 1.6)
        return CGSize(width: Self.width, height: (Self.width * ratio).rounded())
    }

    private var deleted: some View {
        HStack(spacing: Spacing.s) {
            MusubiIcon(symbol: "photo").font(.body)
            Text(pictures.count == 1 ? String(localized: "Photo deleted") : String(localized: "\(pictures.count) photos deleted"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.m)
        .frame(width: Self.width, height: 44)
        .background(Color.kin.opacity(0.1), in: RoundedRectangle(cornerRadius: Self.outer, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func tile(_ index: Int, size: CGSize, corners: GroupTileCorners, more: Int = 0) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: corners.contains(.topLeading) ? Self.outer : Self.inner,
            bottomLeadingRadius: corners.contains(.bottomLeading) ? Self.outer : Self.inner,
            bottomTrailingRadius: corners.contains(.bottomTrailing) ? Self.outer : Self.inner,
            topTrailingRadius: corners.contains(.topTrailing) ? Self.outer : Self.inner,
            style: .continuous)
        return Button { onTap(index) } label: {
            GroupPictureView(ledgerId: ledgerId, picture: pictures[index])
                .frame(width: size.width, height: size.height)
                .overlay {
                    if more > 0 {
                        Color.black.opacity(0.4)
                        Text(verbatim: "+\(more)").font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(.white)
                    } else if uploading {
                        ProgressView().tint(.white).padding(Spacing.xs).background(.black.opacity(0.35), in: Circle())
                    }
                }
                .background(MediaAnchor(id: GroupMedia.id(messageId, index), radius: Self.outer))
                .clipShape(shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(more > 0 ? Text("Photo, \(more) more") : Text("Photo"))
        .accessibilityIdentifier("group-photo")
    }
}

private struct GroupTileCorners: OptionSet {
    let rawValue: Int
    static let topLeading = GroupTileCorners(rawValue: 1)
    static let topTrailing = GroupTileCorners(rawValue: 2)
    static let bottomLeading = GroupTileCorners(rawValue: 4)
    static let bottomTrailing = GroupTileCorners(rawValue: 8)
    static let all: GroupTileCorners = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]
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

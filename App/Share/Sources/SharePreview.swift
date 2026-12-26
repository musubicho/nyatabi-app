import SwiftUI

struct SharePagesPreview: View {
    var pages: [ShareModel.Page]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                thumbnail(page, number: index + 1)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func thumbnail(_ page: ShareModel.Page, number: Int) -> some View {
        let width: CGFloat = pages.count > 3 ? 78 : 98
        return Color.cardBackground
            .overlay {
                if let image = page.thumbnail {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: width, height: width * 2.17)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text(number, format: .number)
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(.black.opacity(0.8), in: Capsule())
                    .padding(6)
            }
            .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
            .accessibilityLabel(Text("Page \(number)"))
    }
}

struct SharePlacePreview: View {
    var link: ShareModel.Link

    var body: some View {
        let place = link.place
        let apple = link.mapProvider == .apple
        HStack(alignment: .top, spacing: 12) {
            ShareTile(icon: "musubi-pin")
            VStack(alignment: .leading, spacing: 4) {
                Text(link.placeName).font(.title3.weight(.semibold))
                if let address = place.address {
                    Text(address).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(apple ? "From Apple Maps" : "From Google Maps").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct ShareLinkPreview: View {
    var link: ShareModel.Link

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ShareTile(icon: "musubi-link", size: 24)
                Text(link.url.host() ?? link.url.absoluteString).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(link.title ?? link.url.absoluteString).font(.headline).lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct ShareDocumentPreview: View {
    var document: ShareModel.Document

    var body: some View {
        VStack(spacing: 12) {
            Color.white
                .overlay {
                    if let thumbnail = document.thumbnail { Image(uiImage: thumbnail).resizable().scaledToFit() }
                }
                .frame(width: 140, height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                .accessibilityHidden(true)
            VStack(spacing: 2) {
                Text(document.name).font(.subheadline.weight(.medium)).lineLimit(1)
                let size = document.data.count.formatted(.byteCount(style: .file))
                Text(document.pageCount == 1 ? "1 page · \(size)" : "\(document.pageCount) pages · \(size)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct ShareTablePreview: View {
    var table: ShareModel.Table

    var body: some View {
        VStack(spacing: 2) {
            Text(table.name).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
            Text(table.data.count.formatted(.byteCount(style: .file))).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
    }
}

struct ShareTextPreview: View {
    var text: String

    var body: some View {
        VStack(spacing: 8) {
            Text(text)
                .font(.subheadline)
                .lineLimit(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text("\(text.count) characters").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct ShareTile: View {
    var icon: String
    var background = Color(uiColor: .iconInk).opacity(0.06)
    var size: CGFloat = 32

    var body: some View {
        Image(decorative: icon)
            .resizable()
            .scaledToFit()
            .frame(width: size * 0.75, height: size * 0.75)
            .frame(width: size, height: size)
            .background(background, in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

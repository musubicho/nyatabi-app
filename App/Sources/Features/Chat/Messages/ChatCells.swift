import LedgerPersistence
import SwiftUI
import UIKit

enum BubblePhoto {
    case image(UIImage)
    case loading
    case unavailable
    case removed
}

struct UserBubbleView: View {
    var text: String
    var photos: [BubblePhoto] = []
    var onRetryPhotos: () -> Void = {}

    var body: some View {
        HStack {
            Spacer(minLength: 60)
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(photos.indices, id: \.self) { index in
                    switch photos[index] {
                    case .image(let image):
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 200, maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .accessibilityLabel("Photo")
                    case .loading:
                        placeholder { ProgressView() }
                            .accessibilityLabel("Loading photo")
                    case .unavailable:
                        Button(action: onRetryPhotos) {
                            placeholder { MusubiIcon(symbol: "arrow.clockwise", size: 22, monochrome: true).foregroundStyle(.secondary) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo couldn't load. Retry")
                    case .removed:
                        placeholder { Label("Photo deleted", systemImage: "photo").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if !text.isEmpty {
                    Text(text)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .foregroundStyle(.white)
                        .background(SendBubbleAnchor())
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.cardBackground)
            .frame(width: 160, height: 120)
            .overlay(content())
    }
}

struct FailedMessageView: View {
    var segments: [String]
    var error: String
    var onRetry: () -> Void

    private var compaction: Bool { error == "compactionInvalid" }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(segments.indices, id: \.self) { index in
                AssistantBubbleView(text: segments[index], isFirst: index == 0, isLast: index == segments.count - 1)
            }
            HStack(spacing: Spacing.m) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 32, height: 32)
                    .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Couldn't reply")
                        .font(.subheadline.weight(.medium))
                    Text(compaction ? String(localized: "The conversation is still here. Tap Retry to try again.") : AgentFailure.text(error))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Spacer(minLength: 0)
                Button("Retry", action: onRetry)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(.accentColor)
            }
            .padding(.vertical, Spacing.m)
            .padding(.leading, Spacing.l)
            .padding(.trailing, Spacing.m)
            .chatCard()
        }
        .padding(.vertical, 4)
    }
}

struct AssistantBubbleView: View {
    var text: String
    var isFirst = true
    var isLast = true

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: isFirst ? 18 : 6, bottomLeadingRadius: isLast ? 18 : 6,
                                           bottomTrailingRadius: 18, topTrailingRadius: 18, style: .continuous)
        HStack {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.cardBackground, in: shape)
                .overlay(shape.strokeBorder(Color(uiColor: .separator).opacity(0.3)))
                .textSelection(.enabled)
                .accessibilityIdentifier("assistant-bubble")
            Spacer(minLength: 60)
        }
        .padding(.top, isFirst ? 4 : 0)
        .padding(.bottom, isLast ? 4 : 0)
    }

    @ViewBuilder
    private var content: some View {
        let blocks = ChatMarkdownBlock.parse(text)
        if blocks.count == 1, case .text(let line) = blocks[0] {
            Text(line)
        } else {
            ChatMarkdownView(blocks: blocks).accessibilityElement(children: .combine)
        }
    }
}

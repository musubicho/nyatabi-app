import LedgerDomain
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
    var uploads: [BubbleUpload?] = []
    var failure: PhotoFailureActions?
    var unsent: UnsentActions?
    var held = false
    var places: [Candidate] = []
    var sources: [SharedSource] = []
    var isEditing = false
    var menuActions: (() -> [UIMenuElement])?
    var onRetryPhotos: () -> Void = {}
    var photoAnchor: (Int) -> String = { "\($0)" }
    var onOpenPhoto: (Int) -> Void = { _ in }
    var onOpenPlaces: ([Candidate]) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .bottom) {
            Spacer(minLength: 60)
            if let unsent { UnsentMenu(actions: unsent) }
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(sources, id: \.self) { ChatSourceView(source: $0) }
                if !places.isEmpty {
                    ChatPlacesView(places: places, onOpen: onOpenPlaces)
                        .contextMenu {
                            ForEach(Array((menuActions?() ?? []).enumerated()), id: \.offset) { _, element in
                                if let action = element as? UIAction {
                                    Button(action.title) { UIButton(type: .system, primaryAction: action).sendActions(for: .primaryActionTriggered) }
                                }
                            }
                        }
                }
                ForEach(photos.indices, id: \.self) { index in
                    switch photos[index] {
                    case .image(let image):
                        let upload = uploads.indices.contains(index) ? uploads[index] : nil
                        Button { onOpenPhoto(index) } label: {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: Self.fitted(image.size).width, height: Self.fitted(image.size).height)
                                .photoUpload(upload)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .background(MediaAnchor(id: photoAnchor(index), radius: 18))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo")
                        .overlay(alignment: .topTrailing) {
                            if case .failed(let reason) = upload, let failure { PhotoFailureMenu(reason: reason, actions: failure) }
                        }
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
                        placeholder { Label("Photo deleted", musubi: "photo", size: 14, monochrome: true).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if !text.isEmpty {
                    ChatBubble(text: text, role: .user, menuActions: menuActions)
                        .background(SendBubbleAnchor())
                        .overlay {
                            if isEditing {
                                RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(-4)
                            }
                        }
                }
            }
            // Waiting for the consent check: the message is out but not yet sent, so it reads as sending.
            .opacity(held ? 0.5 : 1)
        }
        .padding(.vertical, 4)
    }

    // The frame takes the photo's own aspect, so the rounded clip, the upload scrim and the failure badge sit on the photo, not on empty space beside it.
    static func fitted(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 200, height: 260) }
        let scale = min(200 / size.width, 260 / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.cardBackground)
            .frame(width: 160, height: 120)
            .overlay(content())
    }
}

struct ExecutionLocationMessageView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var server: Bool
    var history = true
    var continuing = false
    var onContinue: () -> Void
    var onCancel: () -> Void

    private var title: String {
        server ? String(localized: "Paused: needs the cloud") : String(localized: "Paused: needs this iPhone")
    }

    private var detail: String {
        if server { return String(localized: "The next step runs on Nyatabi’s server. Continuing sends this conversation there.") }
        return history ? String(localized: "Earlier messages are stored only on this iPhone, so the cloud can’t search them.")
            : String(localized: "The next step can only run on this iPhone.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .top, spacing: Spacing.m) {
                IconTile(symbol: server ? "icloud" : "iphone", color: .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium))
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.s))) {
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button(String(localized: "pausedReply.stop", defaultValue: "Stop"), action: onCancel)
                    .buttonStyle(.capsule(.neutral))
                    .accessibilityIdentifier("paused-reply-stop")
                Button(action: onContinue) {
                    if continuing {
                        HStack(spacing: Spacing.xs + 2) {
                            ProgressView().controlSize(.mini).tint(Color(uiColor: .onAccent))
                            Text("Continuing")
                        }
                    } else {
                        Text(String(localized: "pausedReply.continue", defaultValue: "Continue"))
                    }
                }
                .buttonStyle(.capsule(.primary))
                .disabled(continuing)
                .accessibilityIdentifier("paused-reply-continue")
            }
            .controlSize(.small)
        }
        .padding(.vertical, Spacing.m)
        .padding(.leading, Spacing.l)
        .padding(.trailing, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chatCard()
    }
}

struct FailedMessageView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var segments: [String]
    var error: String
    var retrying = false
    var onRetry: () -> Void

    private var compaction: Bool { error == "compactionInvalid" }
    private var expired: Bool { error == "executionExpired" }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(segments.indices, id: \.self) { index in
                AssistantBubbleView(text: segments[index], isFirst: index == 0, isLast: index == segments.count - 1)
            }
            (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.m)) : AnyLayout(HStackLayout(spacing: Spacing.m))) {
                if expired {
                    IconTile(symbol: "clock", color: .kin)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 32, height: 32)
                        .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(expired ? "Reply expired" : segments.isEmpty ? "Couldn't reply" : "Reply interrupted")
                        .font(.subheadline.weight(.medium))
                    Text(compaction ? String(localized: "The conversation is still here. Tap Retry to try again.") : AgentFailure.text(error))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button(action: onRetry) {
                    HStack(spacing: Spacing.xs + 2) {
                        if retrying { ProgressView().controlSize(.mini).tint(.accentColor) }
                        Text(expired ? "Send again" : "Retry")
                    }
                }
                .buttonStyle(.capsule(.tint))
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(retrying)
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
        HStack {
            ChatBubble(text: text, role: .assistant(isFirst: isFirst, isLast: isLast))
            Spacer(minLength: 60)
        }
        .padding(.top, isFirst ? 4 : 0)
        .padding(.bottom, isLast ? 4 : 0)
    }
}

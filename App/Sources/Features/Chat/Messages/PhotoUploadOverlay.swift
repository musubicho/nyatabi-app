import LedgerPersistence
import SwiftUI

// A cloud turn's photo before the relay has it: uploading shows a ring over a dimmed photo, failed shows a red ! that opens the system menu.
enum BubbleUpload: Equatable {
    case uploading(Double)
    case failed(String?)
}

struct PhotoFailureActions {
    var canSend: Bool
    var sendRestTitle: String?
    var onRetry: () -> Void
    var onSendRest: () -> Void
    var onDelete: () -> Void
}

enum PhotoUploadText {
    static func failure(_ reason: String?) -> String {
        switch reason {
        case "offline": String(localized: "The photo didn't upload. Check your connection and try again.")
        case "storageFull": String(localized: "Chat photo storage is full. Delete some older chat photos and try again.")
        case "tooLarge": String(localized: "This photo is too large to send.")
        case let reason? where reason.hasPrefix(AgentFailure.serverPrefix):
            String(localized: "The photo didn't upload, so no reply was started. Try again.") + "\n"
                + ServerErrorCode.codeLine(String(reason.dropFirst(AgentFailure.serverPrefix.count)))
        default: String(localized: "The photo didn't upload, so no reply was started. Try again.")
        }
    }
}

extension View {
    @ViewBuilder func photoUpload(_ upload: BubbleUpload?) -> some View {
        switch upload {
        case .uploading(let progress):
            overlay {
                ZStack {
                    Color.black.opacity(0.28)
                    UploadRing(progress: progress)
                }
            }
        case .failed:
            saturation(0.4).brightness(-0.05)
        case nil:
            self
        }
    }
}

struct UploadRing: View {
    var progress: Double
    @State private var spinning = false

    // Bytes are sent once the ring is full; it keeps turning while the relay stores the photo.
    private var sent: Bool { progress >= 0.999 }

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.35), lineWidth: 3)
            Circle()
                .trim(from: 0, to: sent ? 0.8 : max(0.04, progress))
                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .rotationEffect(.degrees(spinning ? 360 : 0))
        }
        .frame(width: 34, height: 34)
        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
        .animation(.easeOut(duration: 0.2), value: progress)
        .onChange(of: sent, initial: true) { _, sent in
            guard sent else { return }
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spinning = true }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Uploading photo"))
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}

// A message whose turn never started (the AI consent check declined it): a red ! beside the bubble opens Try Again / Delete.
struct UnsentActions {
    var onRetry: () -> Void
    // nil when the message already started a turn (a reply refused for AI consent): only Try Again applies.
    var onDelete: (() -> Void)?
}

struct UnsentMenu: View {
    var actions: UnsentActions

    var body: some View {
        Menu {
            Section(String(localized: "Couldn't send")) {
                Button("Try Again", menuMusubi: "arrow.clockwise", action: actions.onRetry)
                if let onDelete = actions.onDelete { Button("Delete", menuMusubi: "trash", role: .destructive, action: onDelete) }
            }
        } label: {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .frame(width: 28, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Not sent"))
        .accessibilityIdentifier("message-unsent")
    }
}

struct PhotoFailureMenu: View {
    var reason: String?
    var actions: PhotoFailureActions

    var body: some View {
        Menu {
            Section(PhotoUploadText.failure(reason)) {
                if actions.canSend {
                    Button("Try Again", menuMusubi: "arrow.clockwise", action: actions.onRetry)
                    if let title = actions.sendRestTitle {
                        Button(action: actions.onSendRest) { Label(title, menuMusubi: "bubble.left.fill") }
                    }
                }
                Button("Delete", menuMusubi: "trash", role: .destructive, action: actions.onDelete)
            }
        } label: {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .background(Circle().fill(.white).padding(-1.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .padding(-2)
        .accessibilityLabel(Text("Photo didn't upload"))
        .accessibilityHint(Text(PhotoUploadText.failure(reason)))
        .accessibilityIdentifier("photo-upload-failed")
    }
}

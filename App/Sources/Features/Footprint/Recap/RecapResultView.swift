import AVKit
import SwiftUI

struct RecapProgressView: View {
    let progress: Double
    let preview: UIImage?
    var onCancel: () -> Void

    var body: some View {
        VStack(spacing: Spacing.xl) {
            Spacer()
            ZStack {
                Circle().stroke(Color.accentColor.opacity(0.16), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: progress)
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            }
            .frame(width: 120, height: 120)
            VStack(spacing: Spacing.xs) {
                Text("Making your recap…").font(.headline)
                Text("Keep Nyatabi open until it's done. Everything is rendered on this iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Spacing.xl)
            Spacer()
            Button("Cancel", role: .cancel, action: onCancel)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(.secondary)
                .padding(.bottom, Spacing.l)
        }
        .frame(maxWidth: .infinity)
    }
}

struct RecapResultView: View {
    let url: URL
    let aspect: RecapAspect
    var onEdit: () -> Void
    @State private var player: AVPlayer
    @State private var saved = false
    @State private var saving = false
    @State private var failure: String?

    init(url: URL, aspect: RecapAspect, onEdit: @escaping () -> Void) {
        self.url = url
        self.aspect = aspect
        self.onEdit = onEdit
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(spacing: Spacing.l) {
            VideoPlayer(player: player)
                .aspectRatio(aspect.canvas.width / aspect.canvas.height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                .frame(maxHeight: .infinity)
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(.red)
            }
            HStack(spacing: Spacing.m) {
                Button(action: save) {
                    Label {
                        Text(saved ? "Saved" : "Save to Photos")
                    } icon: {
                        if saved { Image(systemName: "checkmark") } else { Image(musubiGlyph: "square.and.arrow.down", side: 17) }
                    }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(saved || saving)
                ShareLink(item: url) {
                    Label { Text("Share") } icon: { Image(musubiGlyph: "square.and.arrow.up", side: 17) }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }
            .controlSize(.large)
            Button("Change Settings", action: onEdit)
                .font(.footnote)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, Spacing.s)
        .onAppear { player.play() }
        .onDisappear { player.pause() }
    }

    private func save() {
        saving = true
        Task {
            do {
                try await RecapPhotoLibrary.save(video: url)
                saved = true
                failure = nil
            } catch {
                failure = String(localized: "Couldn't save to Photos. Check Nyatabi's photo access in Settings.")
            }
            saving = false
        }
    }
}

import LedgerDomain
import SwiftUI

struct RecapVideoSheet: View {
    @State private var studio: RecapStudio
    @State private var paywall = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trailPro) private var pro

    init(trip: TrailTrip, summary: RecapSummary, style: TrailLineStyle, pro: Bool) {
        _studio = State(initialValue: RecapStudio(trip: trip, summary: summary, options: RecapOptions(watermark: !pro, style: style)))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch studio.phase {
                case .editing:
                    settings
                case .rendering(let progress):
                    RecapProgressView(progress: progress, preview: studio.preview) { studio.cancel() }
                case .finished(let url):
                    RecapResultView(url: url, aspect: studio.options.aspect) { studio.edit() }
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Couldn't make the video", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try Again") { studio.generate() }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                    }
                }
            }
            .background(Color.pageBackground)
            .navigationTitle("Make Recap Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { studio.cancel(); dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(studio.phase.isRendering)
        .task { await studio.start() }
        .onChange(of: pro) { studio.options.watermark = !pro }
        .sheet(isPresented: $paywall) { PaywallSheet(context: .recapWatermark) }
    }

    private var settings: some View {
        List {
            Section {
                RecapPreviewCard(image: studio.preview, aspect: studio.options.aspect, duration: studio.board.duration)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                Picker("Format", selection: $studio.options.aspect) {
                    ForEach(RecapAspect.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $studio.options.showsAmounts) {
                    Text("Show Amounts")
                    Text("Put the amount in each spending bubble")
                }
                photosRows
                Picker("Music", selection: $studio.options.music) {
                    ForEach(RecapMusic.allCases) { Text($0.title).tag(Optional($0)) }
                    Text("No Music").tag(RecapMusic?.none)
                }
            }
            .listRowBackground(Color.cardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Spacing.l)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                if !pro {
                    Button { paywall = true } label: {
                        HStack(spacing: Spacing.s) {
                            TrailProBadge()
                            Text("The free plan keeps the mascot watermark on the whole video. Pro removes it.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.top, Spacing.s)
                }
                ReceiptPrimaryButton(title: String(localized: "Make Video"), id: "recap-generate") { studio.generate() }
                    .disabled(studio.loadingPhotos)
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
            .background(Color.pageBackground)
        }
    }

    @ViewBuilder private var photosRows: some View {
        Toggle(isOn: Binding(get: { studio.options.includesPhotos }, set: { studio.setIncludesPhotos($0) })) {
            Text("Add Photos")
            Text(studio.photoAccess == .denied ? "Allow access to Photos in Settings to add them" : "Photos you took at these stops, picked on this iPhone")
        }
        .disabled(studio.photoAccess == .denied)
        if studio.photoAccess == .denied {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        } else if studio.options.includesPhotos {
            NavigationLink {
                RecapPhotoPicks(studio: studio)
            } label: {
                LabeledContent("Photos") {
                    if studio.loadingPhotos { ProgressView() } else { Text("\(studio.board.photoCount) selected") }
                }
            }
            .disabled(studio.loadingPhotos)
        }
    }
}

private extension RecapStudio.Phase {
    var isRendering: Bool {
        if case .rendering = self { true } else { false }
    }
}

struct RecapPreviewCard: View {
    let image: UIImage?
    let aspect: RecapAspect
    let duration: TimeInterval

    var body: some View {
        let size = aspect == .portrait ? CGSize(width: 126, height: 224) : CGSize(width: 288, height: 162)
        ZStack(alignment: .bottomTrailing) {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.cardBackground.overlay { ProgressView() }
            }
            Text(Duration.seconds(duration.rounded()).formatted(.time(pattern: .minuteSecond)))
                .font(.system(.caption2, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(Spacing.s)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 8)
        .padding(.vertical, Spacing.s)
        .animation(.snappy, value: aspect)
        .accessibilityHidden(true)
    }
}

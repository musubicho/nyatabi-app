import LedgerDomain
import SwiftUI

struct RecapPhotoPicks: View {
    let studio: RecapStudio

    var body: some View {
        List {
            Section {
                ForEach(studio.picks, id: \.stop.stay.start) { pick in
                    row(pick.stop, name: pick.name)
                }
            } footer: {
                Text("Up to \(RecapStoryboard.maxPhotos) photos, one per stop. Favorites come first, receipts and screenshots are left out.")
            }
            .listRowBackground(Color.cardBackground)
            if !studio.excluded.isEmpty {
                Section {
                    Button("Restore Removed Photos") { studio.restorePhotos() }
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .overlay {
            if studio.picks.isEmpty {
                ContentUnavailableView {
                    Label("No Photos", musubi: "photo.on.rectangle", size: 56)
                } description: {
                    Text("No photos were taken at the stops in this video.")
                }
            }
        }
        .navigationTitle("Photos")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ stop: RecapStop, name: String) -> some View {
        let others = stop.photos.count - 1
        return HStack(spacing: Spacing.m) {
            Group {
                if let photo = stop.photo, let image = studio.thumbnails[photo] {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.pageBackground
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.medium)).lineLimit(1)
                Text(stop.stay.start.formatted(.dateTime.month().day().hour().minute()))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.s)
            Menu {
                if others > 0, let photo = stop.photo {
                    Button("Use Another Photo", menuMusubi: "arrow.2.squarepath") { studio.skip(photo) }
                }
                Button("Remove Photo", systemImage: "minus.circle", role: .destructive) { studio.remove(stop) }
            } label: {
                MusubiIcon(symbol: "ellipsis", size: 24)
            }
            .buttonStyle(.capsule(.kin, circle: true))
            .accessibilityLabel("Photo Options")
        }
    }
}

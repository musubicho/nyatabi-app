import LedgerDomain
import MapKit
import SwiftUI

struct ChatPlacesView: View {
    var places: [Candidate]
    var numbers: [Int] = []
    var distances: [Double?] = []
    var footnote: String?
    var onOpen: ([Candidate]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatPlacesMap(places: places, numbers: numbers, interactive: false)
                .frame(height: 132)
                .onTapGesture { onOpen(places) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onOpen(places) }
                .accessibilityLabel("Show attached places on map")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                    if index > 0 { Divider().padding(.leading, places.count > 1 ? 20 + Spacing.s : 0) }
                    Button { onOpen([place]) } label: {
                        HStack(spacing: Spacing.s) {
                            if places.count > 1 { PlaceNumber(number: numbers.indices.contains(index) ? numbers[index] : index + 1) }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(place.name).font(.subheadline.weight(.medium)).lineLimit(2)
                                if let address = place.address, !address.isEmpty {
                                    Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                if let distance = distances.indices.contains(index) ? distances[index] : nil {
                                    Text(Measurement(value: distance, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            MusubiIcon(symbol: "chevron.right", size: 12, monochrome: true).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chat.place.\(index)")
                }
                if let footnote {
                    Text(footnote).font(.caption2).foregroundStyle(.secondary).padding(.vertical, Spacing.xs)
                }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
        }
        .frame(maxWidth: 280)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct PlaceNumber: View {
    var number: Int

    var body: some View {
        Text("\(number)")
            .font(.caption2.weight(.bold)).monospacedDigit()
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Color.accentColor, in: Circle())
            .accessibilityHidden(true)
    }
}

struct ChatPlacesMap: View {
    var places: [Candidate]
    var numbers: [Int] = []
    var interactive = true

    private var rect: MKMapRect {
        let points = places.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        let rect = JourneyMapCamera.rect(for: points) ?? .world
        let minimum = points.first.map { MKMapPointsPerMeterAtLatitude($0.latitude) * 200 } ?? 0
        return rect.insetBy(dx: -max(minimum, rect.width * 0.18), dy: -max(minimum, rect.height * 0.18))
    }

    var body: some View {
        Map(initialPosition: .rect(rect), interactionModes: interactive ? .all : []) {
            if places.count == 1, let place = places.first {
                Marker(place.name, coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
                    .tint(Color.accentColor)
            } else {
                ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                    Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)) {
                        StopPin(number: numbers.indices.contains(index) ? numbers[index] : index + 1)
                    }
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .id(places)
    }
}

struct ChatPlacesDetail: View {
    var places: [Candidate]
    var onChange: (() -> Void)?
    var onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    ChatPlacesMap(places: places)
                        .frame(height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            HStack(spacing: Spacing.s) {
                                if places.count > 1 { PlaceNumber(number: index + 1) }
                                Text(place.name).font(.title3.weight(.semibold))
                            }
                            if let address = place.address, !address.isEmpty {
                                Text(address).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            Text(verbatim: String(format: "%.6f, %.6f", place.latitude, place.longitude))
                                .font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                                .accessibilityLabel(String(localized: "Coordinates: \(place.latitude), \(place.longitude)"))
                            HStack(spacing: Spacing.s) {
                                Button {
                                    let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
                                    item.name = place.name
                                    item.openInMaps()
                                } label: { Label("Open in Apple Maps", musubi: "map", size: 16) }
                                .buttonStyle(.capsule(.tint))
                                if let onChange {
                                    Button("Change Place", action: onChange)
                                        .buttonStyle(.capsule(.neutral))
                                        .accessibilityIdentifier("composer.changePlace")
                                }
                            }
                            .controlSize(.small)
                            .padding(.top, Spacing.xs)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
            }
            .background(Color.pageBackground.ignoresSafeArea())
            .navigationTitle(places.count == 1 ? places[0].name : String(localized: "Attached Places"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: onClose)
                }
            }
        }
    }
}

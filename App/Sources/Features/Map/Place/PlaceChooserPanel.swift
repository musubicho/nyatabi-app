import LedgerDomain
import LedgerPersistence
import Observation
import SwiftUI

@MainActor @Observable
final class PlaceChooserModel {
    enum Mode { case pin, suggestions, searching, results, empty }

    var mode: Mode = .pin
    var loading = false
    var results: [Candidate] = []
    var tripTitle = ""
    var trip: [PlaceSuggestion] = []
    var recent: [Place] = []
    var name = ""
    var address: String?
    var nearby: [Candidate] = []
    var chosenNearby: Candidate?
    var nameEdited = false
    var selected: [Candidate] = []
    var selectionLimit: Int?
    var added = false

    var multi: Bool { selectionLimit != nil }

    func isSelected(_ place: Candidate) -> Bool { selected.contains { $0.representsSamePlace(as: place) } }
}

extension Candidate {
    init(_ place: Place) {
        self.init(name: place.name, address: place.address, phone: place.phone, latitude: place.latitude, longitude: place.longitude,
                  providerId: place.providerId, category: place.category, provider: place.provider)
    }
}

struct PlaceChooserPinCard: View {
    var model: PlaceChooserModel
    var onNearby: (Candidate) -> Void
    var onUse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pinned spot").font(.footnote).foregroundStyle(.secondary)
                TextField("Place name", text: Binding(get: { model.name }, set: { model.name = $0; model.nameEdited = true; model.chosenNearby = nil }))
                    .font(.title3.weight(.bold))
                    .submitLabel(.done)
                    .accessibilityLabel("Name for the picked spot")
                    .accessibilityIdentifier("place-pin-name")
                if let address = model.address, !address.isEmpty {
                    Text(address).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            if !model.nearby.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Spacing.s) {
                        ForEach(model.nearby, id: \.self) { place in
                            let chosen = model.chosenNearby == place
                            Button(place.name) { onNearby(place) }
                                .buttonStyle(.capsule(chosen ? .tint : .neutral))
                                .controlSize(.small)
                                .accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }
            Button(action: onUse) {
                Text(!model.multi ? String(localized: "Use This Place") : model.added ? String(localized: "Added") : String(localized: "Add Place"))
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(model.added || model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("place-use")
        }
        .padding(.horizontal, Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PlaceChooserTray: View {
    var model: PlaceChooserModel
    var onRemove: (Int) -> Void
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.s) {
                    ForEach(Array(model.selected.enumerated()), id: \.offset) { index, place in
                        Button { onRemove(index) } label: {
                            HStack(spacing: 6) {
                                Text("\(index + 1)")
                                    .font(.caption2.weight(.bold)).monospacedDigit()
                                    .foregroundStyle(.white)
                                    .frame(width: 18, height: 18)
                                    .background(Color.accentColor, in: Circle())
                                Text(place.name).lineLimit(1)
                                MusubiIcon(symbol: "xmark", size: 9, monochrome: true).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.capsule(.neutral)).controlSize(.small)
                        .accessibilityLabel(String(localized: "Remove place \(place.name)"))
                        .accessibilityIdentifier("place-selected-\(index)")
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            Button(action: onDone) {
                Text("Add \(model.selected.count) places").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("place-done")
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.m)
    }
}

struct PlaceListRow: View {
    enum Leading {
        case number(Int)
        case tile(symbol: String, color: Color)
    }

    var leading: Leading
    var title: String
    var subtitle: String?
    var osm = false
    var checked: Bool?

    var body: some View {
        HStack(spacing: Spacing.m) {
            switch leading {
            case .number(let number): StopPin(number: number).frame(width: 32, height: 32)
            case .tile(let symbol, let color): IconTile(symbol: symbol, color: color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
                if osm { OpenStreetMapCredit() }
            }
            Spacer(minLength: 0)
            if let checked {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(checked ? Color.accentColor : Color(uiColor: .tertiaryLabel))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked == true ? [.isButton, .isSelected] : .isButton)
    }
}

struct OpenStreetMapCredit: View {
    var body: some View {
        Text("© OpenStreetMap contributors").font(.caption2).foregroundStyle(.tertiary)
    }
}

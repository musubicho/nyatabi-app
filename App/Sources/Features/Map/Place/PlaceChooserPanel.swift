import LedgerDomain
import Observation
import SwiftUI

@MainActor @Observable
final class PlaceChooserModel {
    enum Mode { case pin, searching, results, empty }

    var mode: Mode = .pin
    var results: [Candidate] = []
    var name = ""
    var address: String?
    var nearby: [Candidate] = []
    var chosenNearby: Candidate?
    var nameEdited = false
}

struct PlaceChooserPanel: View {
    var model: PlaceChooserModel
    var onPick: (Candidate) -> Void
    var onPinMode: () -> Void
    var onNearby: (Candidate) -> Void
    var onUse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            switch model.mode {
            case .searching:
                ProgressView("Searching…").frame(maxWidth: .infinity).padding(.vertical, Spacing.xl)
            case .results: results
            case .empty: empty
            case .pin: pin
            }
        }
        .padding(.horizontal, Spacing.l).padding(.top, Spacing.l).padding(.bottom, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text("\(model.results.count) results").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button(action: onPinMode) { Label { Text("Pin on Map") } icon: { Image(musubiGlyph: "mappin.and.ellipse", side: 17) } }
                    .buttonStyle(.glass).tint(.accentColor)
                    .accessibilityIdentifier("place-pin-mode")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { index, candidate in
                        Button { onPick(candidate) } label: {
                            HStack(alignment: .top, spacing: Spacing.m) {
                                StopPin(number: index + 1).frame(width: 32, height: 32)
                                CandidateRow(candidate: candidate)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, Spacing.s)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("place-result-\(index)")
                        Divider().padding(.leading, 32 + Spacing.m)
                    }
                }
            }
            .frame(maxHeight: 300)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("No places found").font(.headline)
            Text("Try other keywords, or pin a spot on the map").font(.subheadline).foregroundStyle(.secondary)
            pinRow(String(localized: "Pin a spot on the map"))
        }
    }

    private func pinRow(_ title: String) -> some View {
        Button(action: onPinMode) {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: "mappin.and.ellipse", color: .accentColor)
                Text(title).font(.body.weight(.medium)).foregroundStyle(Color.accentColor)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Spacing.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("place-pin-mode")
    }

    @ViewBuilder private var pin: some View {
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
                            .buttonStyle(.glass)
                            .tint(chosen ? .accentColor : .primary)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
        }
        Button(action: onUse) {
            Text("Use This Place").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityIdentifier("place-use")
    }
}

struct CandidateRow: View {
    var candidate: Candidate

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(candidate.name).font(.body.weight(.medium)).foregroundStyle(.primary)
            if let address = candidate.address, !address.isEmpty {
                Text(address).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            if candidate.provider == "osm" { OpenStreetMapCredit() }
        }
    }
}

struct OpenStreetMapCredit: View {
    var body: some View {
        Text("© OpenStreetMap contributors").font(.caption2).foregroundStyle(.tertiary)
    }
}

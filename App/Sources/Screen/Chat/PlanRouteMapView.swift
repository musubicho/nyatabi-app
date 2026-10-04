import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI

@MainActor @Observable
final class PlanRouteModel {
    let items: [PlanProposal.Item]
    private(set) var route = PlanRoute()
    private(set) var finished = false
    private let messageId: EntityID
    private let ledger: Ledger
    private let store: LedgerStore
    private var task: Task<Void, Never>?

    init(messageId: EntityID, items: [PlanProposal.Item], ledger: Ledger, store: LedgerStore) {
        self.messageId = messageId
        self.items = items
        self.ledger = ledger
        self.store = store
    }

    var places: [Int: Candidate] { PlanRouteLoader.places(for: route) }
    var order: [Int] { PlanRoute.order(items, resolved: Array(places.keys)) }
    var numbered: [Int] { places.count >= 2 ? order : [] }
    var showsMap: Bool { hasRoute && (!finished || places.count >= 2) }
    private var hasRoute: Bool { items.filter { $0.place != nil }.count >= 2 }

    func start() {
        guard task == nil, hasRoute else { return }
        let cached = try? store.planRoute(messageId: messageId)
        task = Task { [items, ledger] in
            await PlanRouteLoader.load(cached, items: items, ledger: ledger) { [weak self] route, save in self?.apply(route, save: save) }
            finished = true
        }
    }

    func choose(_ mode: TravelMode, leg index: Int) {
        guard route.legs.indices.contains(index) else { return }
        route.legs[index].chosen = mode
        try? store.savePlanRoute(route, messageId: messageId)
    }

    private func apply(_ loaded: PlanRoute, save: Bool) {
        var next = loaded
        for index in next.legs.indices {
            let leg = next.legs[index]
            if let chosen = route.legs.first(where: { $0.from == leg.from && $0.to == leg.to })?.chosen { next.legs[index].chosen = chosen }
        }
        route = next
        if save { try? store.savePlanRoute(next, messageId: messageId) }
    }
}

struct PlanRouteMapView: View {
    var model: PlanRouteModel
    var interactive = false

    var body: some View {
        let places = model.places
        let order = model.order
        Map(initialPosition: .automatic, interactionModes: interactive ? .all : []) {
            ForEach(Array(model.route.legs.enumerated()), id: \.offset) { index, leg in
                if let start = places[leg.from], let end = places[leg.to] {
                    MapPolyline(coordinates: [start.coordinate, end.coordinate])
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 5]))
                    if leg.mode != nil {
                        Annotation("", coordinate: start.midpoint(to: end), anchor: .center) {
                            LegChip(model: model, index: index, distance: start.distance(to: end))
                        }
                        .annotationTitles(.hidden)
                    }
                }
            }
            ForEach(Array(order.enumerated()), id: \.element) { number, item in
                if let place = places[item] {
                    Annotation(model.items[item].title, coordinate: place.coordinate, anchor: .center) {
                        StopPin(number: number + 1)
                    }
                    .annotationTitles(interactive ? .automatic : .hidden)
                }
            }
        }
        .id(order)
    }
}

struct StopPin: View {
    var number: Int
    var selected = false
    var unresolved = false

    var body: some View {
        let side: CGFloat = selected ? 32 : 26
        Text("\(number)")
            .font(.footnote.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(selected || unresolved ? Color.accentColor : .white)
            .frame(width: side, height: side)
            .background(selected || unresolved ? Color.white : .accentColor, in: Circle())
            .overlay {
                if unresolved, !selected { Circle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [3, 2])) }
                else { Circle().strokeBorder(selected ? Color.accentColor : .white, lineWidth: 2) }
            }
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
    }
}

struct StopNumberTile: View {
    var number: Int

    var body: some View {
        Text("\(number)")
            .font(.subheadline.weight(.bold))
            .monospacedDigit()
            .frame(width: 32, height: 32)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct LegChip: View {
    var model: PlanRouteModel
    var index: Int
    var distance: CLLocationDistance

    var body: some View {
        let leg = model.route.legs[index]
        Menu {
            ForEach(TravelLeg.modesToRequest(distance: distance), id: \.self) { mode in
                Button { model.choose(mode, leg: index) } label: {
                    Label(TravelModeStyle.name(mode), systemImage: mode == leg.mode ? "checkmark" : TravelModeStyle.symbol(mode))
                    Text(leg.times[mode].map(TravelModeStyle.duration) ?? String(localized: "No route"))
                }
                .disabled(leg.times[mode] == nil)
            }
        } label: {
            if let mode = leg.mode, let seconds = leg.times[mode] {
                Label(TravelModeStyle.duration(seconds), systemImage: TravelModeStyle.symbol(mode))
                    .labelStyle(.chip)
                    .accessibilityLabel("\(TravelModeStyle.name(mode)), \(TravelModeStyle.duration(seconds))")
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ChipLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 9, weight: .semibold))
            configuration.title
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.cardBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.4)))
    }
}

private extension LabelStyle where Self == ChipLabelStyle {
    static var chip: ChipLabelStyle { ChipLabelStyle() }
}

enum TravelModeStyle {
    static func name(_ mode: TravelMode) -> String {
        switch mode {
        case .walk: String(localized: "Walk")
        case .transit: String(localized: "Transit")
        case .car: String(localized: "Car")
        }
    }

    static func symbol(_ mode: TravelMode) -> String {
        switch mode {
        case .walk: "figure.walk"
        case .transit: "tram.fill"
        case .car: "car.fill"
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(1, (seconds / 60).rounded()) * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

extension Candidate {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    func midpoint(to other: Candidate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: (latitude + other.latitude) / 2, longitude: (longitude + other.longitude) / 2)
    }

    func distance(to other: Candidate) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude).distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

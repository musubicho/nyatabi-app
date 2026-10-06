import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI

@MainActor @Observable
final class PlanRouteModel {
    private(set) var items: [PlanProposal.Item]
    private(set) var route = PlanRoute()
    private var messageId: EntityID
    private let ledger: Ledger
    private let store: LedgerStore
    private var saves: Bool
    private var task: Task<Void, Never>?
    private var started = false
    private var stale = false
    private var searched: Set<Int> = []

    init(messageId: EntityID, items: [PlanProposal.Item], ledger: Ledger, store: LedgerStore, saves: Bool = true) {
        self.messageId = messageId
        self.items = items
        self.ledger = ledger
        self.store = store
        self.saves = saves
    }

    var places: [Int: Candidate] { PlanRouteLoader.places(for: route) }
    var order: [Int] { PlanRoute.order(items, resolved: Array(places.keys)) }
    var numbered: [Int] { places.count >= 2 ? order : [] }
    // Reserving the map while places resolve collapses the card when the search fails; it appears once there is a route to draw.
    var showsMap: Bool { places.count >= 2 }
    private var hasRoute: Bool { items.filter { $0.place != nil }.count >= 2 }

    func start() {
        if !started { load() }
    }

    func update(items next: [PlanProposal.Item]) {
        guard next != items else { return }
        items = next
        load()
    }

    private func load() {
        guard hasRoute else { return }
        guard task == nil else { stale = true; return }
        let cached = started ? route : saves ? try? store.planRoute(messageId: messageId) : nil
        started = true
        // A streaming card loads again for every finished plan; a place that already missed is not searched again in this run.
        let skip = searched
        searched.formUnion((cached ?? PlanRoute()).pendingItems(items))
        task = Task { [weak self, items, ledger] in
            await PlanRouteLoader.load(cached, items: items, ledger: ledger, skip: skip) { [weak self] route, save in self?.apply(route, save: save) }
            guard let self else { return }
            task = nil
            if stale {
                stale = false
                load()
            }
        }
    }

    func adopt(messageId id: EntityID, items next: [PlanProposal.Item]) {
        messageId = id
        saves = true
        if !places.isEmpty { try? store.savePlanRoute(route, messageId: id) }
        update(items: next)
    }

    func choose(_ mode: TravelMode, leg index: Int) {
        guard route.legs.indices.contains(index) else { return }
        route.legs[index].chosen = mode
        if saves { try? store.savePlanRoute(route, messageId: messageId) }
    }

    private func apply(_ loaded: PlanRoute, save: Bool) {
        var next = loaded
        for index in next.legs.indices {
            let leg = next.legs[index]
            if let chosen = route.legs.first(where: { $0.from == leg.from && $0.to == leg.to })?.chosen { next.legs[index].chosen = chosen }
        }
        route = next
        if save, saves { try? store.savePlanRoute(next, messageId: messageId) }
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

import AppDiagnostics
import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI

@MainActor
enum TrailTripLoader {
    static func load(_ ledger: Ledger, store: LedgerStore = AppServices.store) -> TrailTrip? {
        let points = FootprintRecorder.shared.track(for: ledger)
        guard points.count > 1,
              let (rows, places, visits, rates) = try? store.writer.read({ db in
                  (try LedgerStore.fetchLedgerRows(db, ledgerId: ledger.id), try LedgerStore.fetchPlaces(db, ledgerId: ledger.id),
                   try LedgerStore.fetchVisits(db, ledgerId: ledger.id), try LedgerStore.fetchRates(db, ledgerId: ledger.id))
              }) else { return nil }
        let rate = Dictionary(uniqueKeysWithValues: rates.map { ($0.currency, $0.rate) }).merging([ledger.settlementCurrency: 1]) { $1 }
        let byId = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        guard let first = points.first, let last = points.last else { return nil }
        let range = (first.at.addingTimeInterval(-3_600))...(last.at.addingTimeInterval(3_600))
        let expenses = rows.filter { $0.kind == .expense && range.contains($0.occurredAt) }.map { row in
            let spot = row.placeId.flatMap { byId[$0] }.map { ($0.latitude, $0.longitude) } ?? nearest(points, to: row.occurredAt)
            return TrailExpense(id: row.id.description, title: row.merchant, category: row.category ?? "", amount: row.total.formatted,
                                payer: row.payerNames, at: row.occurredAt, latitude: spot.0, longitude: spot.1,
                                value: rate[row.currency].map { row.total.converted(to: ledger.settlementCurrency, rate: $0).minor } ?? 0)
        }
        let summary = VisitSummary(visits)
        let watchCheckIns = (try? FootprintRecorder.shared.store.watchCheckIns(ledgerID: ledger.id)) ?? []
        return TrailTrip(title: ledger.name, timeZone: HomePicker.zone(of: ledger), points: points, expenses: expenses,
                         places: places.map { TrailPlace(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) },
                         checkIns: summary.cities.map { TrackWaypoint(kind: .checkIn, name: $0.city, at: $0.arrivedAt, latitude: $0.latitude, longitude: $0.longitude) } + watchCheckIns,
                         countries: summary.countryCount)
    }

    private static func nearest(_ points: [TrackPoint], to date: Date) -> (Double, Double) {
        guard let point = points.min(by: { abs($0.at.timeIntervalSince(date)) < abs($1.at.timeIntervalSince(date)) }) else { return (0, 0) }
        return (point.latitude, point.longitude)
    }
}

@MainActor @Observable
final class TrailStopNames {
    static let shared = TrailStopNames()
    private var names: [String: String] = [:]
    @ObservationIgnored private var pending: Set<String> = []

    func name(_ latitude: Double, _ longitude: Double) -> String? {
        let key = String(format: "%.4f,%.4f", latitude, longitude)
        if let name = names[key] { return name }
        #if DEBUG
        if PromoScene.launched != nil { return nil }
        #endif
        guard !pending.contains(key), let request = MKReverseGeocodingRequest(location: CLLocation(latitude: latitude, longitude: longitude)) else { return nil }
        pending.insert(key)
        Task {
            if let item = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems.first }) {
                names[key] = item.name ?? item.addressRepresentations?.cityName
            }
        }
        return nil
    }
}

extension TrailTrip {
    @MainActor func stopName(_ latitude: Double, _ longitude: Double) -> String {
        placeName(latitude, longitude) ?? TrailStopNames.shared.name(latitude, longitude) ?? String(localized: "Unnamed stop")
    }
}

struct TrailProLive<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var billing = BillingModel.shared

    var body: some View {
        content.environment(\.trailPro, billing.isPro)
    }
}

enum TrailAction {
    case replay, days, export, share
}

import AppDiagnostics
import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

enum RecapAspect: String, CaseIterable, Identifiable {
    case portrait, landscape

    var id: String { rawValue }
    var canvas: CGSize { self == .portrait ? CGSize(width: 360, height: 640) : CGSize(width: 640, height: 360) }
    var pixels: CGSize { CGSize(width: canvas.width * RecapVideo.scale, height: canvas.height * RecapVideo.scale) }

    var title: String {
        switch self {
        case .portrait: String(localized: "Portrait 9:16")
        case .landscape: String(localized: "Landscape 16:9")
        }
    }
}

struct RecapOptions: Hashable {
    var aspect = RecapAspect.portrait
    var showsAmounts = true
    var includesPhotos = true
    var watermark = true
    var style = TrailLineStyle.solid
    var music: RecapMusic? = .aboveTheMap
}

struct RecapSummary {
    struct Category {
        var id: String
        var share: Double
    }

    struct Expense {
        var title: String
        var amount: Money
    }

    var total: Money?
    var perPerson: Money?
    var topCategory: Category?
    var priciest: Expense?
}

enum RecapVideo {
    static let scale: CGFloat = 3
    static let fps: Int32 = 30

    @MainActor static func summary(_ ledger: Ledger, store: LedgerStore = AppServices.store) -> RecapSummary {
        guard let (stats, rows) = try? store.writer.read({ db in
            (try LedgerStore.fetchStats(db, ledgerId: ledger.id), try LedgerStore.fetchLedgerRows(db, ledgerId: ledger.id))
        }) else { return RecapSummary() }
        let currency = stats.currency
        let total = stats.categories.reduce(0) { $0 + $1.total.minor }
        guard total > 0 else { return RecapSummary() }
        let priciest = rows.filter { $0.kind == .expense }
            .compactMap { row in stats.rates[row.currency].map { (row.merchant, row.total.converted(to: currency, rate: $0)) } }
            .max { $0.1.minor < $1.1.minor }
        let people = stats.people.filter { $0.total.minor > 0 }.count
        return RecapSummary(total: Money(minor: total, currency: currency),
                            perPerson: people > 1 ? Money(minor: total / Int64(people), currency: currency) : nil,
                            topCategory: stats.categories.first.map { .init(id: $0.name, share: Double($0.total.minor) / Double(total)) },
                            priciest: priciest.map { .init(title: $0.0, amount: $0.1) })
    }

    static func shareable(_ trip: TrailTrip) -> TrailTrip {
        TrailTrip(title: trip.title, timeZone: trip.timeZone, points: RecapStoryboard.hidingLodgings(trip.points, zone: trip.timeZone),
                  expenses: trip.expenses, places: trip.places, checkIns: trip.checkIns, countries: trip.countries)
    }

    static func storyboard(_ trip: TrailTrip, photos: [RecapPhoto] = [], excluded: Set<String> = []) -> RecapStoryboard {
        RecapStoryboard.make(points: trip.points, zone: trip.timeZone, expenses: trip.expenses.map { RecapExpense(at: $0.at, value: $0.value) },
                             photos: photos, excluded: excluded)
    }
}

extension RecapVideo {
    @MainActor private static var geocoded: [String: String] = [:]

    @MainActor static func names(_ board: RecapStoryboard, trip: TrailTrip) async -> [[String]] {
        var names: [[String]] = []
        for chapter in board.chapters {
            var row: [String] = []
            for stop in chapter.stops {
                let latitude = stop.stay.latitude, longitude = stop.stay.longitude
                let key = String(format: "%.4f,%.4f", latitude, longitude)
                if let known = trip.placeName(latitude, longitude) ?? geocoded[key] {
                    row.append(known)
                } else if let request = MKReverseGeocodingRequest(location: CLLocation(latitude: latitude, longitude: longitude)),
                          let item = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems.first }), let name = item.name ?? item.addressRepresentations?.cityName {
                    geocoded[key] = name
                    row.append(name)
                } else {
                    row.append(String(localized: "Unnamed stop"))
                }
            }
            names.append(row)
        }
        return names
    }
}

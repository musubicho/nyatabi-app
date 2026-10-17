import Foundation
import LedgerDomain

extension FootprintRecorder {
    func savePlace(_ place: FrequentPlace) {
        var place = place
        if place.kind == .home, place.state == .confirmed, place.periods.isEmpty {
            let nights = FootprintNights.places((try? store.sparsePoints()) ?? [], timeZone: .current)
            place = place.dated(settledAt: FootprintNights.settledAt(near: place.center, radius: place.radius + 50, in: nights))
        }
        let previous = places.first { $0.id == place.id }
        attempt("footprint.place") { try store.savePlace(place) }
        reloadPlaces()
        resortHomes([previous, place].compactMap(\.self))
    }

    func saveHome(_ place: FrequentPlace) {
        let others = places.filter { $0.id != place.id }
        if let start = place.periods.last?.start, place.periods.last?.end ?? .distantPast >= .distantFuture {
            for ended in FrequentPlace.endingOpenHomes(others, at: start) {
                attempt("footprint.place") { try store.savePlace(ended) }
                resortHomes([ended])
            }
        }
        savePlace(place)
    }

    func deletePlace(id: EntityID) {
        let previous = places.first { $0.id == id }
        attempt("footprint.place") { try store.deletePlace(id: id) }
        reloadPlaces()
        resortHomes([previous].compactMap(\.self))
    }

    private func resortHomes(_ changed: [FrequentPlace]) {
        let periods = changed.filter { $0.kind == .home }.flatMap(\.periods)
        guard let start = periods.map(\.start).min(), let end = periods.map(\.end).max(), start < .now else { return }
        FootprintSorting.shared.resort(DateInterval(start: start, end: min(end, .now)))
    }
}

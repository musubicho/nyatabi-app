import AppDiagnostics
import LedgerDomain
import MapKit
import SwiftUI

struct FootprintSummaryRow: View {
    let model: JourneyMapModel
    private var recorder: FootprintRecorder { .shared }

    var body: some View {
        let summary = VisitSummary(model.visits)
        let kilometers = recorder.distance(for: model.ledger) / 1_000
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                stat(summary.cities.count.formatted(), String(localized: "Cities"))
                stat(summary.countryCount.formatted(), String(localized: "Countries"))
                stat(kilometers.formatted(.number.precision(.fractionLength(kilometers < 10 ? 1 : 0))), String(localized: "My km"))
            }
            if !summary.cities.isEmpty {
                Text("Check-ins · by first arrival")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.xs)
                VStack(spacing: 0) {
                    ForEach(Array(summary.cities.enumerated()), id: \.offset) { index, city in
                        if index > 0 { Divider().padding(.leading, 44) }
                        cityRow(city)
                    }
                }
                .padding(.horizontal, Spacing.m)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            }
        }
        .accessibilityIdentifier("footprint-summary")
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(.title, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.m)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func cityRow(_ city: CityVisit) -> some View {
        HStack(spacing: Spacing.m) {
            Text(city.countryCode)
                .font(.footnote.weight(.bold))
                .foregroundStyle(Color.kin)
                .frame(width: 32, height: 32)
                .background(Color.kin.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(FootprintPlaceNames.shared.name(for: city)).font(.body.weight(.medium))
                Text(detail(city)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.s)
    }

    private func detail(_ city: CityVisit) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        style.timeZone = HomePicker.zone(of: model.ledger)
        let time = city.arrivedAt.formatted(style)
        guard let name = model.actorNames[city.firstBy] else { return time }
        return String(localized: "\(time) · \(name) first")
    }
}

@MainActor @Observable
final class FootprintPlaceNames {
    static let shared = FootprintPlaceNames()
    private var names: [String: String] = [:]
    @ObservationIgnored private var pending: Set<String> = []

    func name(for city: CityVisit) -> String {
        name(countryCode: city.countryCode, city: city.city, at: GeoPoint(latitude: city.latitude, longitude: city.longitude))
    }

    func name(countryCode: String, city: String, at center: GeoPoint) -> String {
        let key = "\(countryCode)|\(city)"
        if let name = names[key] { return name }
        #if DEBUG
        if PromoScene.launched != nil { return city }
        #endif
        if !pending.contains(key), let request = MKReverseGeocodingRequest(location: CLLocation(latitude: center.latitude, longitude: center.longitude)) {
            pending.insert(key)
            Task {
                if let name = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems.first?.addressRepresentations?.cityName }) { names[key] = name }
            }
        }
        return city
    }
}

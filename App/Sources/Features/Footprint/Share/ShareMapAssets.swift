import Foundation
import LedgerDomain

enum ShareMapAssets {
    static let shapes: [ShareMapShape] = load("naturalearth-10m").map(ShareMapData.shapes) ?? []

    static let regionCountries = ["JP": "jp"]
    static let japan: [ShareRegion] = regions(for: "JP")

    static func regions(for countryCode: String) -> [ShareRegion] {
        guard let suffix = regionCountries[countryCode] else { return [] }
        return load("regions-\(suffix)").map(ShareMapData.regions) ?? []
    }

    private static func load(_ name: String) -> Data? {
        Bundle.main.url(forResource: name, withExtension: "bin").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
    }
}

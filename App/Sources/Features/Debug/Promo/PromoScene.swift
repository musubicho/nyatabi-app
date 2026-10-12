#if DEBUG
import Foundation
import LedgerPersistence
import UIKit

enum PromoStage: String, Sendable {
    case upcoming, inProgress, finished
}

enum PromoScreen: Sendable {
    case home
    case trip(TripView)
    case daily
    case custom(@MainActor @Sendable (PromoDirector) -> UIViewController?)
}

struct PromoScene: Sendable {
    var id: String
    var stage: PromoStage
    var beat: TimeInterval
    var screen: PromoScreen
    var script: @MainActor @Sendable (PromoDirector) async -> Void
    var setup: @Sendable (LedgerStore, PromoCast) throws -> Void = { _, _ in }
    var prepare: (@MainActor @Sendable (PromoDirector) async -> Void)?
    var warm: (@MainActor @Sendable (PromoDirector) async -> Void)?

    var duration: TimeInterval { beat + 2 }

    static let launched: PromoScene? = {
        guard DeveloperMode.isSandbox, let id = requestedId else { return nil }
        return all.first { $0.id == id }
    }()

    static func printCatalogIfRequested() {
        guard requestedId == "list" else { return }
        for scene in all { print("\(scene.id)\t\(scene.duration)") }
        exit(0)
    }

    private static var requestedId: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-promo"), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}
#endif

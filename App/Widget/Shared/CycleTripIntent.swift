import AppIntents
import Foundation
import LedgerDomain
import WidgetKit

struct CycleTripIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Trip"
    static let isDiscoverable = false

    @Parameter(title: "Current Trip") var current: String

    init() {}

    init(current: EntityID?) {
        self.current = current?.description ?? ""
    }

    func perform() async throws -> some IntentResult {
        let snapshot = WidgetStore.read()
        WidgetStore.autoPick = WidgetResolver.nextPick(snapshot, current: EntityID(current), date: Date())
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

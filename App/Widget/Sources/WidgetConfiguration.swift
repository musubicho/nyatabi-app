import AppIntents
import LedgerDomain
import WidgetKit

struct LedgerEntity: AppEntity {
    static let automaticId = "auto"
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ledger"
    static let defaultQuery = LedgerQuery()
    static let automatic = LedgerEntity(id: automaticId, name: String(localized: "Automatic"), isTrip: false)

    var id: String
    var name: String
    var isTrip: Bool

    var displayRepresentation: DisplayRepresentation {
        id == Self.automaticId
            ? DisplayRepresentation(title: "\(name)", subtitle: "Follows the first card on Home")
            : DisplayRepresentation(title: "\(name)")
    }

    var ledgerId: EntityID? { EntityID(id) }
}

struct LedgerQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [LedgerEntity] {
        let all = try await suggestedEntities()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [LedgerEntity] {
        let snapshot = WidgetStore.read()
        let ordered = snapshot.autoOrder.compactMap(snapshot.ledger) + snapshot.ledgers.filter { !snapshot.autoOrder.contains($0.id) }
        return [.automatic] + ordered.map { LedgerEntity(id: $0.id.description, name: $0.name, isTrip: $0.isTrip) }
    }

    func defaultResult() async -> LedgerEntity? { .automatic }
}

extension WidgetContent: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
    static let caseDisplayRepresentations: [WidgetContent: DisplayRepresentation] = [
        .auto: DisplayRepresentation(title: "Automatic", subtitle: "Next stop while today still has plans, otherwise spending"),
        .spend: "Spending",
        .journey: "Itinerary",
    ]
}

private func contentOptions(for ledger: LedgerEntity?) -> [WidgetContent] {
    guard let ledger, ledger.id != LedgerEntity.automaticId, !ledger.isTrip else { return WidgetContent.allCases }
    return [.auto, .spend]
}

struct GlanceContentOptions: DynamicOptionsProvider {
    @IntentParameterDependency<GlanceConfiguration>(\.$ledger) var intent

    func results() async throws -> [WidgetContent] { contentOptions(for: intent?.ledger) }
}

struct DashboardContentOptions: DynamicOptionsProvider {
    @IntentParameterDependency<DashboardConfiguration>(\.$ledger) var intent

    func results() async throws -> [WidgetContent] { contentOptions(for: intent?.ledger) }
}

struct GlanceConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Trip Glance"

    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Show", default: .auto, optionsProvider: GlanceContentOptions()) var content: WidgetContent

    var config: WidgetResolver.Config { .init(ledger: ledger?.ledgerId, content: content) }
}

struct DashboardConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Trip Dashboard"

    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Show", default: .auto, optionsProvider: DashboardContentOptions()) var content: WidgetContent
    @Parameter(title: "Button 1", default: .expense) var first: WidgetShortcut
    @Parameter(title: "Button 2", default: .scan) var second: WidgetShortcut
    @Parameter(title: "Button 3", default: .chat) var third: WidgetShortcut

    var config: WidgetResolver.Config { .init(ledger: ledger?.ledgerId, content: content) }
}

struct ShortcutConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Quick Action"

    @Parameter(title: "Action", default: .scan) var shortcut: WidgetShortcut
}

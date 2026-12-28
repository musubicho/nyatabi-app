import Foundation
import FoundationModels

// What a shared page is to the user, decided on this iPhone with Apple's on-device model. Same criteria as the relay's Jev router
// (Packages/Harness/src/scenes/share/router.ts); LiveShareResolver falls back to the relay when this is unavailable or fails.
enum ShareIntentModel {
    struct Target {
        var isTrip: Bool
        var name: String
        var dates: String?
    }

    static let intents = ["place", "booking", "expense", "other"]
    static let textLimit = 1500

    // Sent to the model, so English (AGENTS.md › i18n).
    static let instructions = """
        Decide what a page the user shared into a travel and expense app is to them.
        place: A place someone could go to: a restaurant, sight, shop, or a hotel or rental listing that is not yet booked.
        booking: A confirmation of something already booked: a flight, train, hotel stay, tour or ticket.
        expense: An order, receipt or bill for something already paid.
        other: Anything else, or the page does not say enough to tell.
        """

    static var isReady: Bool {
        if case .available = SystemLanguageModel.default.availability { true } else { false }
    }

    static func prompt(url: String, title: String, type: String, text: String, note: String, target: Target) -> String {
        let place = target.isTrip ? "trip \"\(target.name)\"\(target.dates.map { " (\($0))" } ?? "")" : "ledger \"\(target.name)\""
        return ([
            "Shared link: \(url)",
            title.isEmpty ? nil : "Page title: \(title)",
            type.isEmpty ? nil : "Page type: \(type)",
            text.isEmpty ? nil : "Page text: \(text.prefix(textLimit))",
            note.isEmpty ? nil : "User note: \(note)",
            "Target: \(place)",
        ] as [String?]).compactMap { $0 }.joined(separator: "\n")
    }

    static func classify(_ prompt: String, model: SystemLanguageModel = .default) async throws -> String {
        let session = LanguageModelSession(model: model, instructions: instructions)
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Intent", anyOf: intents), dependencies: [])
        let content = try await session.respond(to: prompt, schema: schema, options: GenerationOptions(samplingMode: .greedy)).content
        return try content.value(String.self)
    }
}

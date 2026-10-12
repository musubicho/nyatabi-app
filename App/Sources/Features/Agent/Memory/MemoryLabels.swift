import Foundation
import LedgerAgent
import LedgerSync

enum MemoryLabels {
    static let dimensions = ["diet", "profile", "travel", "style"]
    static let monthDay = Date.FormatStyle.dateTime.month().day()

    static func title(_ dimension: String) -> String {
        switch dimension {
        case "diet": String(localized: "Diet & Restrictions")
        case "profile": String(localized: "About You")
        case "travel": String(localized: "Travel Preferences")
        default: String(localized: "Personality & Communication")
        }
    }

    static func symbol(_ dimension: String) -> String {
        switch dimension {
        case "diet": "fork.knife"
        case "profile": "person.fill"
        case "travel": "airplane"
        default: "bubble.left.fill"
        }
    }

    static func featureTitle(_ feature: String) -> String {
        switch feature {
        case "diet.restriction": String(localized: "Dietary Restrictions")
        case "diet.allergy": String(localized: "Allergies")
        case "diet.avoid": String(localized: "Foods to Avoid")
        case "diet.taste": String(localized: "Taste")
        case "profile.health": String(localized: "Health")
        case "profile.basics": String(localized: "Name & Basics")
        case "profile.party": String(localized: "Travel Companions")
        case "travel.lodging": String(localized: "Lodging")
        case "travel.transport": String(localized: "Transportation")
        case "travel.pace": String(localized: "Pace")
        case "travel.interests": String(localized: "Interests")
        case "travel.budget": String(localized: "Budget")
        case "style.reply": String(localized: "Reply Style")
        case "style.planning": String(localized: "Planning Style")
        default: title(feature.split(separator: ".").first.map(String.init) ?? feature)
        }
    }

    static func moment(_ feature: String) -> String {
        switch feature {
        case "diet.taste": String(localized: "when looking for food or picking a restaurant")
        case "travel.lodging": String(localized: "when looking for a place to stay or booking a hotel")
        case "travel.transport": String(localized: "when checking how to get somewhere")
        case "travel.pace", "style.planning": String(localized: "when planning the itinerary or a day")
        case "travel.interests": String(localized: "when looking for sights and things to do")
        case "travel.budget": String(localized: "when talking about prices and budget")
        case "profile.party": String(localized: "when booking rooms or tickets that depend on who's coming")
        default: String(localized: "when a related topic comes up")
        }
    }

    static func usage(feature: String, resident: Bool) -> String {
        if resident { return String(localized: "Shared with Musubi in every chat, so recommendations and plans always take it into account.") }
        return String(localized: "Shared with Musubi \(moment(feature)); not used otherwise.")
    }

    static func inferredTag(_ memory: CloudMemory) -> String? {
        guard memory.source == "inferred" else { return nil }
        return memory.observations < 2 ? String(localized: "Inferred · used once you mention it again") : String(localized: "Inferred · mentioned \(memory.observations) times")
    }

    static func tags(_ memory: CloudMemory) -> [String] {
        var tags = [title(memory.dimension)]
        if let inferred = inferredTag(memory) { tags.append(inferred) }
        if memory.lifetime == "trip" { tags.append(String(localized: "This trip")) }
        if let expiresAt = memory.expiresAt { tags.append(until(expiresAt)) }
        return tags
    }

    static func until(_ milliseconds: Double) -> String {
        String(localized: "Until \(Date(timeIntervalSince1970: milliseconds / 1000).formatted(monthDay))")
    }

    static func recorded(_ memory: CloudMemory) -> String {
        let day = Date(timeIntervalSince1970: memory.recordedAt / 1000).formatted(monthDay)
        if memory.mine { return String(localized: "Saved by you on \(day)") }
        return String(localized: "Saved by \(memory.writerName ?? String(localized: "a member")) on \(day)")
    }
}

@MainActor
enum MemoryActions {
    static func run(_ operation: (RelayClient, String) async throws -> Void) async -> String? {
        guard let token = AISource.sessionToken else { return String(localized: "Sign in to manage memories") }
        do {
            try await operation(AppServices.relay, token)
            return nil
        } catch {
            return AppServices.syncMessage(for: error)
        }
    }
}

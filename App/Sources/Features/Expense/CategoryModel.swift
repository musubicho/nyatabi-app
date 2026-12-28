import Foundation
import FoundationModels
import LedgerDomain

enum CategoryModel {
    @Generable
    struct Pick {
        @Guide(description: "The category id", .anyOf(CategoryModel.ids))
        var category: String
    }

    struct Result: Sendable {
        var category: String
        var milliseconds: Double
    }

    static let ids = CategoryPresets.all.map(\.id)

    // Sent to the model, so English (AGENTS.md › i18n).
    static let instructions = """
        You assign a category to one expense in a travel and everyday spending app. The input is the name the user \
        typed for the expense: a dish, a shop or brand, a place, an activity or a service, in Chinese, Japanese or \
        English. Choose the category of what the money was spent on. Choose other only when nothing fits. Inputs are \
        often a brand, chain or place name: classify the business it names, not the words in it. Fast-food and \
        restaurant chains are food even when the meal is carried out; takeout is only for meals delivered through an app.

        \(categories)
        """

    static let categories = """
        Categories:
        food: meals, restaurants and fast-food chains, any dish
        drinks: coffee, tea, bubble tea, juice and other non-alcoholic drinks
        convenience: convenience store chains, discount and drugstore chains for small items, snacks
        alcohol: bars, beer, sake, wine, spirits
        desserts: cakes, ice cream, sweets, bakeries
        takeout: meals delivered through a delivery app
        groceries: supermarkets, fresh food, fruit, markets
        household: toiletries, laundry, daily necessities
        transit: trains, subway, buses, airport buses, ferries, transit IC cards and their top-ups
        flights: plane tickets and airline fees such as extra baggage
        taxi: taxis and ride hailing
        driving: car rental, refuelling, parking, highway tolls
        lodging: hotels, inns, hostels, places to stay
        tickets: admission to sights, temples, towers, theme parks, museums, aquariums, shows, and rides such as Ferris wheels
        activities: things you take part in: surfing, diving, skiing, kimono rental, day tours, classes
        visa_insurance: visas, insurance, bank, ATM and currency exchange fees
        shopping: clothes, electronics, goods
        souvenirs: gifts, local specialties and boxed sweets to bring home
        entertainment: leisure: karaoke, hot springs, public baths, massage, arcades, movies
        medical: medicine, pharmacies, clinics, hospitals
        telecom: SIM, eSIM, mobile data, pocket WiFi
        subscriptions: memberships and streaming subscriptions
        rent: rent and property fees
        utilities: electricity, water, gas, internet
        other: anything else
        """

    static var isReady: Bool {
        if case .available = SystemLanguageModel.default.availability { true } else { false }
    }

    static func prewarm() {
        LanguageModelSession(model: .default, instructions: instructions).prewarm()
    }

    static func classify(_ text: String, model: SystemLanguageModel) async throws -> Result {
        let session = LanguageModelSession(model: model, instructions: instructions)
        let clock = ContinuousClock()
        let start = clock.now
        let pick = try await session.respond(to: text, generating: Pick.self, options: GenerationOptions(samplingMode: .greedy)).content
        let elapsed = start.duration(to: clock.now)
        return Result(category: pick.category, milliseconds: Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
    }
}

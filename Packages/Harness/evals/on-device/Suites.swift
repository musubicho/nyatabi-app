import CoreGraphics
import Foundation
import FoundationModels
import UIKit
import Vision

enum QuickEntrySuite {
    struct Case: Decodable {
        var text: String
        var amount: Double
        var category: [String]
        var currency: String?
        var payer: String
        var consumers: [String]?
    }

    struct Entry: Codable {
        var merchant: String
        var amount: Double
        var currency: String?
        var category: String
        var payer: String
        var split: String
        var consumers: [String]?
    }

    static let members = ["me", "小明", "小林", "Alice"]
    static let categories = ["food", "drinks", "convenience", "alcohol", "desserts", "takeout", "groceries", "household", "transit", "flights", "taxi", "driving",
                             "lodging", "tickets", "activities", "visa_insurance", "shopping", "souvenirs", "entertainment", "medical", "telecom", "subscriptions",
                             "rent", "utilities", "other"]
    static let currencies = ["JPY", "CNY", "USD", "EUR", "KRW", "TWD", "HKD", "THB", "SGD", "GBP", "AUD"]

    static let instructions = """
        You turn one line the user typed into an expense form for a travel and shared-expense app. Members: me (the current user), 小明, 小林, Alice. \
        The ledger currency is JPY.
        merchant: what the money was for, short, in the user's words, without the amount, people or currency.
        amount: the total paid. When the user gives a unit price and a count, such as 2000×3, multiply.
        currency: an ISO code only when the user names a currency (円 or yen is JPY, 块 or 元 is CNY, $ is USD); otherwise leave it out.
        category: food (meals), drinks (coffee, tea), convenience (convenience stores, drugstores), alcohol, desserts, takeout, groceries \
        (supermarkets, fruit), household, transit (trains, buses, transit cards), flights (plane tickets, 机票), taxi, driving (fuel, \
        parking, tolls), lodging, tickets (admission to sights, museums, aquariums, theme parks, rides), activities (surfing, diving, kimono rental, tours, classes), visa_insurance (fees, currency exchange), \
        shopping, souvenirs, entertainment (karaoke, baths, massage, movies), medical, telecom (SIM, data), subscriptions, rent, utilities, other.
        payer: who paid: me unless the line says someone else paid (小林付的, 小明先垫, Alice 买的, Alice paid). Being named as a sharer \
        (我和小明, 小林と, with Alice) does not make someone the payer.
        split: named only when the line says who shares it (我和小明, 我自己, 小林と, split with Alice, 大家); otherwise everyone.
        consumers: when split is named, the people named, with me when the user includes themselves (我和小明 is me and 小明; 小林と is me \
        and 小林; 小明和小林 is 小明 and 小林; 我自己 is me; 大家 is everyone).
        """

    static func run() async -> SuiteResult {
        let person = DynamicGenerationSchema(name: "Person", anyOf: members)
        let schema = DynamicGenerationSchema(name: "Entry", properties: [
            .init(name: "merchant", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "amount", schema: DynamicGenerationSchema(type: Double.self)),
            .init(name: "currency", schema: DynamicGenerationSchema(name: "Currency", anyOf: currencies), isOptional: true),
            .init(name: "category", schema: DynamicGenerationSchema(name: "Category", anyOf: categories)),
            .init(name: "payer", schema: DynamicGenerationSchema(referenceTo: "Person")),
            .init(name: "split", schema: DynamicGenerationSchema(name: "Split", anyOf: ["everyone", "named"])),
            .init(name: "consumers", schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(referenceTo: "Person")), isOptional: true),
        ])
        var rows: [Row] = []
        for item in Runner.cases("quick-entry", as: Case.self) {
            let expect = "\(item.amount) \(item.currency ?? "-") \(item.category.joined(separator: "|")) payer=\(item.payer) consumers=\(item.consumers?.joined(separator: ",") ?? "-")"
            do {
                let (content, ms) = try await Runner.respond(instructions, item.text, schema, dependencies: [person])
                let entry = try JSONDecoder().decode(Entry.self, from: Data(content.jsonString.utf8))
                let named = entry.split == "named" ? Set(entry.consumers ?? []) : Set(members)
                let checks = [
                    "amount": abs(entry.amount - item.amount) < 0.005,
                    "currency": item.currency == nil ? (entry.currency == nil || entry.currency == "JPY") : entry.currency == item.currency,
                    "category": item.category.contains(entry.category),
                    "payer": entry.payer == item.payer,
                    "consumers": Set(item.consumers ?? members) == named,
                    "merchant": !entry.merchant.trimmingCharacters(in: .whitespaces).isEmpty,
                ]
                rows.append(Row(id: item.text, input: item.text, expect: expect, got: content.jsonString, ok: !checks.values.contains(false), checks: checks, ms: ms))
            } catch {
                rows.append(Row(id: item.text, input: item.text, expect: expect, got: "", ok: false, ms: 0, error: String(describing: error)))
            }
        }
        return Runner.result("quick-entry", instructions, rows)
    }
}

struct ChoiceSuite: Sendable {
    struct Case: Decodable {
        var id: String
        var expect: String
        var input: String
    }

    var name: String
    var instructions: String
    var choices: [String]
    var accept: @Sendable (String, String) -> Bool

    static let share = ChoiceSuite(name: "share-intent", instructions: """
        Decide what a page the user shared into a travel and expense app is to them.
        place: A place someone could go to: a restaurant, sight, shop, or a hotel or rental listing that is not yet booked.
        booking: A confirmation of something already booked: a flight, train, hotel stay, tour or ticket.
        expense: An order, receipt or bill for something already paid.
        other: Anything else, or the page does not say enough to tell.
        """, choices: ["place", "booking", "expense", "other"]) { $0 == $1 }

    static let outdoor = ChoiceSuite(name: "outdoor", instructions: """
        Decide whether rain would spoil a trip plan because it mostly happens outdoors.
        outdoor: Mostly outdoors: beaches, islands, parks, hikes, viewpoints, open-air markets, outdoor seating, walking a district.
        indoor: Mostly indoors: museums, aquariums, malls, restaurants and cafes with indoor seating, shows, spas.
        """, choices: ["outdoor", "indoor"]) { expect, got in (expect == "outdoor") == (got == "outdoor") }

    func run() async -> SuiteResult {
        let schema = DynamicGenerationSchema(name: "Answer", anyOf: choices)
        var rows: [Row] = []
        for item in Runner.cases(name, as: Case.self) {
            do {
                let (content, ms) = try await Runner.respond(instructions, item.input, schema)
                let got = try content.value(String.self)
                rows.append(Row(id: item.id, input: item.input, expect: item.expect, got: got, ok: accept(item.expect, got), ms: ms))
            } catch {
                rows.append(Row(id: item.id, input: item.input, expect: item.expect, got: "", ok: false, ms: 0, error: String(describing: error)))
            }
        }
        return Runner.result(name, instructions, rows)
    }
}

enum ReceiptSuite {
    struct Case: Decodable {
        var id: String
        var images: [String]
        var currency: String
        var amount: Double
        var tax: Double?
        var method: String?
    }

    struct Fields: Codable {
        var merchant: String
        var total: Double
        var currency: String
        var tax: Double
        var payment: String
    }

    static let instructions = """
        You read the text of a receipt recognized from photos; several pages are one bill. Fill in: merchant (the shop name), total (the amount \
        actually paid), currency (ISO code of what was paid), tax (the tax shown, added or included; 0 when none), payment (cash, card, alipay, \
        wechat or other). Use only numbers printed on the receipt.
        """

    static func run() async -> SuiteResult {
        let schema = DynamicGenerationSchema(name: "Receipt", properties: [
            .init(name: "merchant", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "total", schema: DynamicGenerationSchema(type: Double.self)),
            .init(name: "currency", schema: DynamicGenerationSchema(name: "Currency", anyOf: QuickEntrySuite.currencies)),
            .init(name: "tax", schema: DynamicGenerationSchema(type: Double.self)),
            .init(name: "payment", schema: DynamicGenerationSchema(name: "Payment", anyOf: ["cash", "card", "alipay", "wechat", "other"])),
        ])
        var rows: [Row] = []
        for item in Runner.cases("receipt", as: Case.self) {
            let expect = "\(item.amount) \(item.currency) tax=\(item.tax.map { "\($0)" } ?? "-") \(item.method ?? "-")"
            let clock = ContinuousClock()
            let start = clock.now
            let text = item.images.map(recognize).joined(separator: "\n---\n")
            let ocr = start.duration(to: clock.now)
            do {
                let (content, ms) = try await Runner.respond(instructions, text, schema)
                let fields = try JSONDecoder().decode(Fields.self, from: Data(content.jsonString.utf8))
                let checks = [
                    "currency": fields.currency == item.currency,
                    "amount": abs(fields.total - item.amount) < 0.005,
                    "tax": item.tax.map { abs(fields.tax - $0) < 0.005 } ?? true,
                    "method": item.method.map { fields.payment == $0 } ?? true,
                ]
                let ocrMs = Double(ocr.components.seconds) * 1000 + Double(ocr.components.attoseconds) / 1e15
                rows.append(Row(id: item.id, input: "ocr \(Int(ocrMs)) ms, \(text.count) chars", expect: expect, got: content.jsonString,
                                ok: checks["currency"]! && checks["amount"]!, checks: checks, ms: ms))
            } catch {
                rows.append(Row(id: item.id, input: text, expect: expect, got: "", ok: false, ms: 0, error: String(describing: error)))
            }
        }
        return Runner.result("receipt", instructions, rows)
    }

    static func recognize(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil), let image = UIImage(contentsOfFile: url.path)?.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "ja-JP", "en-US"]
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

import CoreGraphics
import Foundation
import FoundationModels
import UIKit
import LedgerDomain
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

    static let members = ["me", "小明", "小林", "Alice"]
    static let currencies = QuickEntryModel.currencies

    // Through the app's own QuickEntryModel: model for name, amount, currency and category (keywords first, as the app ranks them),
    // QuickEntryText's rules for people.
    static func run(_ file: String) async -> SuiteResult {
        var rows: [Row] = []
        let name = { (person: QuickEntryText.Person) in if case .member(let name) = person { name } else { "me" } }
        for item in Runner.cases(file, as: Case.self) {
            let expect = "\(item.amount) \(item.currency ?? "-") \(item.category.joined(separator: "|")) payer=\(item.payer) consumers=\(item.consumers?.joined(separator: ",") ?? "-")"
            do {
                guard let entry = try await QuickEntryModel.read(item.text, members: members, me: "me") else {
                    rows.append(Row(id: item.text, input: item.text, expect: expect, got: "no entry", ok: false, ms: 0))
                    continue
                }
                let category = CategoryGuess.pick(history: nil, plan: nil, keyword: CategoryPresets.preset(for: entry.merchant)?.id, model: entry.category)?.category ?? "-"
                let consumers = Set((entry.people.consumers ?? members.map { .member($0) }).map(name))
                let checks = [
                    "amount": entry.amount == Decimal(string: String(item.amount)),
                    "currency": entry.currency == item.currency || (item.currency == "JPY" && entry.currency == nil),
                    "category": item.category.contains(category),
                    "payer": name(entry.people.payer) == item.payer,
                    "consumers": Set(item.consumers ?? members) == consumers,
                    "merchant": !entry.merchant.isEmpty,
                ]
                let got = "\(entry.merchant) · \(entry.amount) \(entry.currency ?? "-") · \(category) (model \(entry.category)) · payer=\(name(entry.people.payer)) consumers=\(consumers.sorted().joined(separator: ","))"
                rows.append(Row(id: item.text, input: item.text, expect: expect, got: got, ok: !checks.values.contains(false), checks: checks, ms: entry.milliseconds))
            } catch {
                rows.append(Row(id: item.text, input: item.text, expect: expect, got: "", ok: false, ms: 0, error: String(describing: error)))
            }
        }
        return Runner.result(file, QuickEntryModel.instructions, rows)
    }
}

enum ShareSuite {
    struct Case: Decodable {
        struct Page: Decodable {
            struct Target: Decodable {
                var kind: String
                var name: String
                var dates: String?
            }

            var url: String
            var title: String
            var type: String
            var text: String
            var note: String
            var target: Target
        }

        var id: String
        var expect: String
        var page: Page
    }

    // Through the app's ShareIntentModel, prompt included.
    static func run() async -> SuiteResult {
        var rows: [Row] = []
        for item in Runner.cases("share-intent", as: Case.self) {
            let page = item.page
            let prompt = ShareIntentModel.prompt(url: page.url, title: page.title, type: page.type, text: page.text, note: page.note,
                                                 target: .init(isTrip: page.target.kind == "trip", name: page.target.name, dates: page.target.dates))
            let clock = ContinuousClock()
            let start = clock.now
            do {
                let got = try await ShareIntentModel.classify(prompt)
                let elapsed = start.duration(to: clock.now)
                let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
                rows.append(Row(id: item.id, input: prompt, expect: item.expect, got: got, ok: got == item.expect, ms: ms))
            } catch {
                rows.append(Row(id: item.id, input: prompt, expect: item.expect, got: "", ok: false, ms: 0, error: String(describing: error)))
            }
        }
        return Runner.result("share-intent", ShareIntentModel.instructions, rows)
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

    static let outdoor = ChoiceSuite(name: "outdoor", instructions: """
        Decide whether rain would spoil a trip plan because it mostly happens outdoors.
        outdoor: Mostly outdoors: beaches, islands, parks, hikes, viewpoints, open-air markets, outdoor seating, walking a district.
        indoor: Mostly indoors: museums, aquariums, malls, restaurants and cafes with indoor seating, shows, spas.
        unsure: Not enough information to tell.
        """, choices: ["outdoor", "indoor", "unsure"]) { expect, got in (expect == "outdoor") == (got == "outdoor") }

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

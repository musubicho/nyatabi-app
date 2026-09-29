import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence
@testable import Musubicho
import Testing

@MainActor @Suite(.serialized)
struct PromptRecordings {
    @Test func promptsAndConfiguration() throws {
        let seed = try Seed()
        let store = seed.store
        var scopes: [String: Any] = [:]
        for (name, scope) in [("ledger", ChatScope.ledger(seed.ledger)), ("home", ChatScope.home)] {
            let prompt = AgentContextBuilder.systemPrompt(for: scope)
            let tools = try store.agentTools(for: scope)
            var keys: [[String: Any]] = []
            for (provider, images) in [(AgentProviderKind.anthropic, true), (.anthropic, false), (.openai, false), (.openai, true)] {
                let settings = Recorder.settings(provider, images: images)
                let model = try settings.configuration(conversationId: EntityID(), systemPrompt: prompt).model
                keys.append(["provider": provider.rawValue, "model": settings.model, "baseURL": settings.baseURL, "images": images,
                             "encodedModel": try Recorder.encodable(model),
                             "configurationKey": try ChatSession.configurationKey(model: model, systemPrompt: prompt, tools: tools)])
            }
            scopes[name] = [
                "systemPrompt": prompt,
                "tools": try tools.map { ["name": $0.name, "label": $0.label, "description": $0.description,
                                          "parameters": try Recorder.encodable($0.parameters)] },
                "configurations": keys,
            ]
        }
        let now = Date()
        let forms: [NewLedgerInput] = [
            NewLedgerInput(name: "", note: "", members: [], currency: "JPY", settlementCurrency: "CNY", startsOn: nil, endsOn: nil, myName: nil, cover: nil),
            NewLedgerInput(name: "京都/大阪 2026.10", note: "住 \"四条\"", members: ["小林", "Alice"], currency: "JPY", settlementCurrency: "CNY",
                           startsOn: "2026-10-01", endsOn: "2026-10-04", myName: "小明", cover: "fuji"),
        ]
        let samples = ["2026-02-30", "2026-02-31", "2026-02-32", "2026-04-31", "2026-00-10", "2026-13-01", "2026-1-5", "26-01-05", "02026-01-05",
                       "2026-01-05T24:00", "2026-01-05T23:60", "2026-01-05T9:5", "2026-01-05T09:05:60", "2026-01-05T09:05:5", "2026-01-05 09:05",
                       "2026-01-05T09:05Z", " 2026-01-05", "2026-01-05T09:05:07.5", "2026-01-05x", "2026-1-05T09:05:07", "+2026-01-05",
                       "2026-01-00", "2026-03-08T02:30", "2026-10-2T9:05", "2026-10-02T12:30:45", "2026-10-02", "2026-02-29", "2024-02-29",
                       "2026-10-04T00:00", "0000-01-01", "9999-12-31T23:59:59", "2026-10-02T12:30:45Z", "２０２６-01-05"]
        var expenseDates: [String: Any] = [:]
        for zone in [TimeZone.current.identifier, "America/Los_Angeles", "Asia/Tokyo"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: zone)
            expenseDates[zone] = Dictionary(uniqueKeysWithValues: samples.map { raw in
                formatter.dateFormat = raw.count > 16 ? "yyyy-MM-dd'T'HH:mm:ss" : raw.count > 10 ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
                return (raw, orNull(formatter.date(from: raw).map { $0.timeIntervalSince1970 * 1000 }))
            })
        }
        let ledgerDays = Dictionary(uniqueKeysWithValues: samples.map { raw in
            (raw, (try? LedgerProposal.decode(#"{"name":"x","currency":"JPY","members":[],"startsOn":"\#(raw)"}"#)) != nil)
        })
        try Recorder.write("prompts", [
            "dates": ["expense": expenseDates, "ledgerDay": ledgerDays],
            "env": Recorder.env(store, now: now),
            "scopes": scopes,
            "compaction": ["prompt": AgentContextCompressor.prompt, "maxTokens": 4096, "timeoutMilliseconds": 60_000],
            "memory": ["prompt": AgentMemoryExtractor.prompt, "maxTokens": 2048, "timeoutMilliseconds": 45_000],
            "ledgerForm": [
                "toolName": CreateLedgerAssistant.toolName, "toolLabel": CreateLedgerAssistant.toolLabel,
                "toolDescription": CreateLedgerAssistant.toolDescription, "toolResultText": CreateLedgerAssistant.toolResultText,
                "parameters": try Recorder.json(LedgerProposal.inputSchema),
                "promptKnowsMe": CreateLedgerAssistant.prompt(knowsMe: true),
                "promptUnknown": CreateLedgerAssistant.prompt(knowsMe: false),
                "inputs": try forms.map { form in
                    ["form": try Recorder.encodable(form), "text": "去 京都/大阪，4 天",
                     "expected": try CreateLedgerAssistant.input(current: form, text: "去 京都/大阪，4 天")]
                },
            ],
        ])
    }
}

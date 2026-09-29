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
        try Recorder.write("prompts", [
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

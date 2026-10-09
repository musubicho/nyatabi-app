import Foundation
import UIKit

struct PromptBlock: Identifiable {
    enum Kind: Equatable {
        case context(String), user, assistant, thinking, toolCall(String), toolResult(String), image, other(String)
    }

    let id: Int
    var kind: Kind
    var text: String
    var arguments: [(key: String, value: String)] = []
    var image: UIImage?
    var imageBytes = 0
    var mimeType: String?
    var cacheMark = false
    // ponytail: 4 UTF-8 bytes per token, images by pixels / 750; swap for the provider's count_tokens if the estimate misleads.
    var tokens: Int
}

struct PromptTool: Identifiable {
    var id: String { name }
    var name: String
    var description: String
    var schema: String
    var parameters: Int
    var tokens: Int
}

struct ParsedPrompt {
    var turns: [[PromptBlock]]
    var tools: [PromptTool]
    var messageCount: Int
}

enum UsagePrompt {
    static func withoutSystem(_ body: String) -> String {
        guard var object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else { return body }
        object["system"] = nil
        if var context = object["context"] as? [String: Any] {
            context["systemPrompt"] = nil
            object["context"] = context
        }
        if let messages = object["messages"] as? [[String: Any]] {
            object["messages"] = messages.filter { $0["role"] as? String != "system" && $0["role"] as? String != "developer" }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return body }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ body: String) -> ParsedPrompt? {
        guard let object = json(body) as? [String: Any] else { return nil }
        let root = object["context"] as? [String: Any] ?? object
        guard let messages = root["messages"] as? [[String: Any]] else { return nil }
        var parser = Parser()
        messages.forEach { parser.add($0) }
        let tools = (root["tools"] as? [[String: Any]] ?? []).map(tool)
        return ParsedPrompt(turns: parser.turns, tools: tools, messageCount: messages.count)
    }

    static func response(_ body: String) -> [PromptBlock] {
        guard let content = json(body) as? [[String: Any]] else { return [] }
        var parser = Parser()
        return content.flatMap { parser.blocks($0, role: "assistant") }
    }

    static func pretty(_ value: Any) -> String {
        if let string = value as? String { return string }
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func json(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8))
    }

    private static func tool(_ raw: [String: Any]) -> PromptTool {
        let function = raw["function"] as? [String: Any] ?? raw
        let schema = function["parameters"] ?? function["input_schema"] ?? [:]
        let properties = (schema as? [String: Any])?["properties"] as? [String: Any]
        return PromptTool(name: function["name"] as? String ?? "?", description: function["description"] as? String ?? "",
                          schema: pretty(schema), parameters: properties?.count ?? 0, tokens: max(1, pretty(raw).utf8.count / 4))
    }

    private struct Parser {
        var turns: [[PromptBlock]] = []
        private var names: [String: String] = [:]
        private var nextId = 0
        private var lastWasUser = false

        mutating func add(_ message: [String: Any]) {
            let role = message["role"] as? String ?? ""
            var blocks: [PromptBlock]
            switch role {
            case "toolResult":
                blocks = [result(message["toolName"] as? String ?? "?", message["content"])]
            case "tool":
                blocks = [result(names[message["tool_call_id"] as? String ?? ""] ?? "?", message["content"])]
            default:
                blocks = content(message["content"]).flatMap { self.blocks($0, role: role) }
                for call in message["tool_calls"] as? [[String: Any]] ?? [] {
                    let function = call["function"] as? [String: Any] ?? [:]
                    let arguments = (function["arguments"] as? String).flatMap(UsagePrompt.json) ?? function["arguments"] ?? [:]
                    blocks.append(toolCall(id: call["id"], name: function["name"], arguments: arguments))
                }
            }
            let isUser = role == "user" && blocks.contains { if case .toolResult = $0.kind { false } else { true } }
            if turns.isEmpty || (isUser && !lastWasUser) { turns.append([]) }
            turns[turns.count - 1] += blocks
            lastWasUser = isUser
        }

        mutating func blocks(_ item: [String: Any], role: String) -> [PromptBlock] {
            var block: PromptBlock
            switch item["type"] as? String {
            case "text" where role == "user":
                var blocks = userText(item["text"] as? String ?? "")
                blocks[blocks.count - 1].cacheMark = item["cache_control"] != nil
                return blocks
            case "text":
                block = make(.assistant, item["text"] as? String ?? "")
            case "thinking":
                block = make(.thinking, item["thinking"] as? String ?? "")
            case "image":
                let source = item["source"] as? [String: Any] ?? item
                block = image(source["data"] as? String, mimeType: source["mimeType"] ?? source["media_type"])
            case "image_url":
                let url = (item["image_url"] as? [String: Any])?["url"] as? String ?? ""
                let parts = url.split(separator: ",", maxSplits: 1)
                let mimeType = parts.first.map { $0.replacingOccurrences(of: "data:", with: "").replacingOccurrences(of: ";base64", with: "") }
                block = image(parts.count == 2 ? String(parts[1]) : nil, mimeType: mimeType)
            case "toolCall":
                block = toolCall(id: item["id"], name: item["name"], arguments: item["arguments"] ?? [:])
            case "tool_use":
                block = toolCall(id: item["id"], name: item["name"], arguments: item["input"] ?? [:])
            case "tool_result":
                block = result(names[item["tool_use_id"] as? String ?? ""] ?? "?", item["content"])
            case let type:
                block = make(.other(type ?? "?"), UsagePrompt.pretty(item))
            }
            block.cacheMark = item["cache_control"] != nil
            return [block]
        }

        private mutating func userText(_ text: String) -> [PromptBlock] {
            var blocks: [PromptBlock] = []
            var rest = Substring(text)
            while let match = rest.prefixMatch(of: /\s*<([A-Za-z_][\w-]*)[^>]*>[\s\S]*?<\/\1>/) {
                blocks.append(make(.context(String(match.1)), match.0.trimmingCharacters(in: .whitespacesAndNewlines)))
                rest = rest[match.range.upperBound...]
            }
            let remainder = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty || blocks.isEmpty { blocks.append(make(.user, remainder.isEmpty ? text : remainder)) }
            return blocks
        }

        private func content(_ value: Any?) -> [[String: Any]] {
            if let text = value as? String { return [["type": "text", "text": text]] }
            return value as? [[String: Any]] ?? []
        }

        private mutating func make(_ kind: PromptBlock.Kind, _ text: String) -> PromptBlock {
            defer { nextId += 1 }
            return PromptBlock(id: nextId, kind: kind, text: text, tokens: max(1, text.utf8.count / 4))
        }

        private mutating func toolCall(id: Any?, name: Any?, arguments: Any) -> PromptBlock {
            let name = name as? String ?? "?"
            if let id = id as? String { names[id] = name }
            var block = make(.toolCall(name), UsagePrompt.pretty(arguments))
            block.arguments = (arguments as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.map { key, value in
                (key, value as? String ?? Self.compact(value))
            }
            return block
        }

        private mutating func result(_ name: String, _ value: Any?) -> PromptBlock {
            let text = content(value).compactMap { $0["text"] as? String }.joined(separator: "\n")
            return make(.toolResult(name), UsagePrompt.json(text).map(UsagePrompt.pretty) ?? text)
        }

        private mutating func image(_ base64: String?, mimeType: Any?) -> PromptBlock {
            var block = make(.image, "")
            let data = base64.flatMap { Data(base64Encoded: $0) }
            block.image = data.flatMap(UIImage.init(data:))
            block.imageBytes = data?.count ?? 0
            block.mimeType = mimeType as? String
            block.tokens = block.image.map { Int($0.size.width * $0.size.height * $0.scale * $0.scale / 750) } ?? 0
            return block
        }

        private static func compact(_ value: Any) -> String {
            guard JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
            else { return "\(value)" }
            return String(decoding: data, as: UTF8.self)
        }
    }
}

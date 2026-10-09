import Foundation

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
}

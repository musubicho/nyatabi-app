import Foundation
import LedgerSync

enum MemoryLabels {
    static let dimensions = ["diet", "profile", "travel", "style"]
    static let monthDay = Date.FormatStyle.dateTime.month().day().locale(Locale(identifier: "zh-Hans"))

    static func title(_ dimension: String) -> String {
        switch dimension {
        case "diet": "饮食与忌口"
        case "profile": "个人画像"
        case "travel": "旅行喜好"
        default: "性格与沟通"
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
        case "diet.restriction": "饮食禁忌"
        case "diet.allergy": "过敏"
        case "diet.avoid": "忌口"
        case "diet.taste": "口味"
        case "profile.health": "身体状况"
        case "profile.basics": "称呼与基本信息"
        case "profile.party": "同行的人"
        case "travel.lodging": "住宿"
        case "travel.transport": "交通"
        case "travel.pace": "节奏"
        case "travel.interests": "兴趣"
        case "travel.budget": "预算"
        case "style.reply": "回复方式"
        case "style.planning": "计划方式"
        default: title(feature.split(separator: ".").first.map(String.init) ?? feature)
        }
    }

    static func moment(_ feature: String) -> String {
        switch feature {
        case "diet.taste": "找吃的、挑餐厅时"
        case "travel.lodging": "找住处、订酒店时"
        case "travel.transport": "查怎么去某个地方时"
        case "travel.pace", "style.planning": "排行程、安排某一天时"
        case "travel.interests": "找景点和好玩的时"
        case "travel.budget": "聊价格和预算时"
        case "profile.party": "订房、买票这类要看同行人的事时"
        default: "聊到相关的事时"
        }
    }

    static func usage(feature: String, resident: Bool) -> String {
        if resident { return "每次聊天都告诉 AI，推荐和安排时一定会避开或照顾到。" }
        return "\(moment(feature))告诉 AI，平时不占用对话。"
    }

    static func tags(_ memory: CloudMemory) -> [String] {
        var tags = [title(memory.dimension)]
        if memory.source == "inferred" { tags.append(memory.observations < 2 ? "推测 · 再见到一次才会用" : "推测 · 见过 \(memory.observations) 次") }
        if memory.lifetime == "trip" { tags.append("本次行程") }
        if let expiresAt = memory.expiresAt { tags.append("至 \(Date(timeIntervalSince1970: expiresAt / 1000).formatted(monthDay))") }
        return tags
    }
}

@MainActor
enum MemoryActions {
    static func run(_ operation: (RelayClient, String) async throws -> Void) async -> String? {
        guard let token = AISource.sessionToken else { return "登录后才能管理记忆" }
        do {
            try await operation(AppServices.relay, token)
            return nil
        } catch {
            return AppServices.syncMessage(for: error)
        }
    }
}

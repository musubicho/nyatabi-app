import AgentClient
import Foundation
import UIKit
import LedgerDomain
import LedgerSync

enum AISource: String, CaseIterable, Identifiable {
    case cloud, local

    static let debugKey = "debug.aiSource"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloud: "云端"
        case .local: "本地"
        }
    }

    static var current: AISource {
        #if DEBUG
        AISource(rawValue: UserDefaults.standard.string(forKey: debugKey) ?? "") ?? .cloud
        #else
        .cloud
        #endif
    }

    static var isCloud: Bool { current == .cloud }

    static var sessionToken: String? {
        Keychain.read(account: AccountModel.sessionKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    static var unavailableReason: String? {
        switch current {
        case .cloud: sessionToken == nil ? "登录后使用 AI 助手" : nil
        case .local: AgentSettings.load().isConfigured ? nil : "未配置本地 AI，点击设置"
        }
    }

    @MainActor static func settingsController() -> UIViewController {
        #if DEBUG
        if current == .local { return LocalAISettingsViewController() }
        #endif
        return AgentSettingsViewController()
    }

    static func cloudContext() -> CloudTurnContext {
        let env = HarnessEnvironment(actorId: AppServices.store.actorId.description)
        return CloudTurnContext(locale: env.locale, timeZone: env.timeZone, actorId: AppServices.store.actorId,
                                displayName: try? AppServices.store.profile()?.displayName)
    }
}

extension AppServices {
    static let agentSocket = AgentSocket {
        guard let token = AISource.sessionToken else { throw AgentSocketError.closed(4401) }
        return URLSessionAgentConnection(request: relay.agentSocketRequest(sessionToken: token))
    }
}

import AgentClient
import Foundation
import UIKit
import LedgerDomain
import LedgerSync

enum AISource: String, CaseIterable, Identifiable {
    case cloud, local, lobehub

    static let debugKey = "debug.aiSource"
    static let choiceKey = "ai.source"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloud: "云端"
        case .local: "本地"
        case .lobehub: "LobeHub"
        }
    }

    static var current: AISource {
        #if DEBUG
        if let forced = AISource(rawValue: UserDefaults.standard.string(forKey: debugKey) ?? "") { return forced }
        #endif
        let lobehub = LobeHub.client.isSignedIn
        guard lobehub else { return .cloud }
        guard sessionToken != nil else { return .lobehub }
        return UserDefaults.standard.string(forKey: choiceKey) == AISource.lobehub.rawValue ? .lobehub : .cloud
    }

    static var isCloud: Bool { current == .cloud }

    static var needsSignIn: Bool { current == .cloud && sessionToken == nil }

    static var sessionToken: String? {
        Keychain.read(account: AccountModel.sessionKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    static var unavailableReason: String? {
        switch current {
        case .cloud: sessionToken == nil ? "登录后使用 AI 助手" : nil
        case .local: AgentSettings.load().isConfigured ? nil : "未配置本地 AI，点击设置"
        case .lobehub: LobeHub.client.isSignedIn ? nil : "登录 LobeHub 后使用 AI 助手"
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

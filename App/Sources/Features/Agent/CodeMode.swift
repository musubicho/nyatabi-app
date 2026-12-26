import Foundation

// Home, ledger and trip chats run their tools as repl scripts while this is on (the default), and with the classic
// tools when it is off. Developer › Debug Tools has the switch; it goes away with the classic tools before release.
enum CodeMode {
    static let key = "agent.codeMode"

    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

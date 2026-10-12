import Foundation

struct ClipContainer: Sendable {
    static let appGroup = "group.dev.innei.musubicho"
    static let actorIdKey = "actorId"
    static let lastLedgerKey = "clip.lastLedgerId"
    static let signedInKey = "clip.signedIn"
    static let invitesKey = "clip.invites"

    let root: URL
    nonisolated(unsafe) let defaults: UserDefaults

    var databaseURL: URL { root.appending(path: "ledger.sqlite") }

    static func shared() -> ClipContainer? {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
              let defaults = UserDefaults(suiteName: appGroup) else { return nil }
        return ClipContainer(root: group.appending(path: "Clip", directoryHint: .isDirectory), defaults: defaults)
    }
}

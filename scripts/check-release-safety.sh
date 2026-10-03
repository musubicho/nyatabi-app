#!/bin/bash
# Executes the real preference-selection code without DEBUG, with old development preferences present.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d /tmp/musubicho-release-proof.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
python3 - "$ROOT" "$WORK" <<'PY'
from pathlib import Path
import sys
root, work = map(Path, sys.argv[1:])
developer = (root / 'App/Sources/Screen/Debug/DeveloperMode.swift').read_text()
developer = developer.replace('import LedgerPersistence\n', '').replace('import LedgerSync\n', '')
source = (root / 'App/Sources/Screen/Chat/AISource.swift').read_text()
source = source[source.index('enum AISource:'):source.index('    @MainActor static var isCloud')] + '}\n'
sync = (root / 'App/Sources/Application/SyncServices.swift').read_text()
relay = sync[sync.index('    static let relayBaseURL:'):sync.index('    static let relay =')]
stubs = '''
enum RelayClient { static let tokenKey = "proof.relayToken" }
struct LedgerLink { var ledgerId: String }
final class LedgerStore {
    var detached = false
    func detachAccount(soloLedgerIds: [String]) throws { detached = true }
    func syncLedgers() throws -> [LedgerLink] { [] }
}
enum AppServices {
    static let relayURLKey = "relayBaseURL"
    static let inviteHost = "release.example.invalid"
RELAY
}
@MainActor final class AccountModel {
    enum Provider { case apple, lobehub }
    static let shared = AccountModel()
    var provider: Provider? = .lobehub
}
@MainActor final class LobeHubAccount {
    static let shared = LobeHubAccount()
    var isSignedIn = true
}
'''.replace('RELAY', relay)
probe = '''
@main struct ReleaseSafetyProof {
    @MainActor static func main() {
        let defaults = UserDefaults.standard
        let keys = [DeveloperMode.enabledKey, DeveloperMode.sandboxKey, "developer.syncResetPending", AppServices.relayURLKey, AISource.debugKey, AISource.choiceKey]
        defer { for key in keys { defaults.removeObject(forKey: key) } }
        defaults.set(true, forKey: DeveloperMode.enabledKey)
        defaults.set(true, forKey: DeveloperMode.sandboxKey)
        defaults.set(true, forKey: "developer.syncResetPending")
        defaults.set("https://stale.example.invalid", forKey: AppServices.relayURLKey)
        defaults.set("local", forKey: AISource.debugKey)
        defaults.set("cloud", forKey: AISource.choiceKey)
        DeveloperMode.enable()
        DeveloperMode.sandboxRequested = true
        DeveloperMode.setServer("http://localhost:9")
        precondition(!DeveloperMode.isEnabled && !DeveloperMode.isSandbox && !DeveloperMode.sandboxRequested)
        precondition(DeveloperMode.serverOverride == nil && !DeveloperMode.syncResetPending && !DeveloperMode.restartPending)
        precondition(AppServices.relayBaseURL.scheme == "https" && AppServices.relayBaseURL.host == AppServices.inviteHost)
        precondition(AISource.current == .cloud && !AISource.selectable.contains(.local))
        defaults.set("lobehub", forKey: AISource.choiceKey)
        precondition(AISource.current == .lobehub)
        let store = LedgerStore()
        DeveloperMode.resetSyncIfPending(store)
        precondition(!store.detached)
        print("Release safety ok: stale developer, sandbox, server and AI-source preferences are ignored; explicit LobeHub choice still works")
    }
}
'''
(work / 'proof.swift').write_text(developer + source + stubs + probe)
PY
xcrun swiftc -parse-as-library "$WORK/proof.swift" -o "$WORK/musubicho-release-proof"
"$WORK/musubicho-release-proof"

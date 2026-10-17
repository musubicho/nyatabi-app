#!/bin/bash
# Executes the real preference-selection code for App Store, TestFlight and Debug builds.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d /tmp/musubicho-release-proof.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
python3 - "$ROOT" "$WORK" <<'PY'
from pathlib import Path
import sys
root, work = map(Path, sys.argv[1:])
developer = (root / 'App/Sources/Features/Debug/DeveloperMode.swift').read_text()
developer = developer.replace('import LedgerPersistence\n', '').replace('import LedgerSync\n', '')
# Substitute only StoreKit's verified app transaction; keep channel decisions intact.
developer = developer.replace('import StoreKit\n', '')
source = (root / 'App/Sources/Features/Agent/AISource.swift').read_text()
source = source[source.index('enum AISource:'):source.index('    @MainActor static var isCloud')] + '}\n'
sync = (root / 'App/Sources/Application/SyncServices.swift').read_text()
relay = sync[sync.index('    static let relayBaseURL:'):sync.index('    static let relay =')]
scene = (root / 'App/Sources/Features/Account/LoginScene.swift').read_text()
backdrop = scene[scene.index('enum LoginBackdrop:'):scene.index('@MainActor @Observable')]
stubs = '''
enum ProofVerification<T> { case verified(T), unverified }
struct AppTransaction {
    enum Environment { case production, sandbox }
    let environment: Environment
    static var shared: ProofVerification<AppTransaction> {
        get async throws {
            if CommandLine.arguments[1] == "missing" { return .unverified }
            return .verified(AppTransaction(environment: ["testflight", "sandbox"].contains(CommandLine.arguments[1]) ? .sandbox : .production))
        }
    }
}
enum SyncInspection { @MainActor static func refresh() {} }
enum SocketOverlay { static let key = "proof.socketOverlay" }
enum JoinLink {
    static let host = "release.example.invalid"
    static let apiHost = "api.release.example.invalid"
}
enum RelayClient { static let tokenKey = "proof.relayToken" }
struct LedgerLink { var ledgerId: String }
final class LedgerStore {
    var detached = false
    func detachAccount(soloLedgerIds: [String]) throws { detached = true }
    func syncLedgers() throws -> [LedgerLink] { [] }
    func clearUsage() throws {}
}
enum AppServices {
    static let relayURLKey = "relayBaseURL"
    static let inviteHost = "release.example.invalid"
    static let store = LedgerStore()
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
    @MainActor static func main() async {
        await DeveloperMode.prepare()
        let defaults = UserDefaults.standard
        let keys = [DeveloperMode.enabledKey, DeveloperMode.sandboxKey, DeveloperMode.loginBackdropKey, "developer.syncResetPending", AppServices.relayURLKey, AISource.debugKey, AISource.choiceKey]
        defer { for key in keys { defaults.removeObject(forKey: key) } }
        for key in keys { defaults.removeObject(forKey: key) }
        let regionalBackdrop = LoginBackdrop.current
        if ["testflight", "sandbox", "debug"].contains(CommandLine.arguments[1]) {
            precondition(DeveloperMode.isAvailable)
            #if DEBUG
            precondition(DeveloperMode.isEnabled)
            #else
            precondition(!DeveloperMode.isEnabled, "TestFlight must require opting in")
            #endif
            DeveloperMode.enable()
            precondition(DeveloperMode.isEnabled)
            for selected in LoginBackdrop.allCases {
                defaults.set(selected.rawValue, forKey: DeveloperMode.loginBackdropKey)
                precondition(LoginBackdrop.current == selected, "Catalog selection must apply in developer channels")
            }
            defaults.removeObject(forKey: DeveloperMode.loginBackdropKey)
            precondition(LoginBackdrop.current == regionalBackdrop, "By Region must clear the catalog override")
            defaults.set("invalid-backdrop", forKey: DeveloperMode.loginBackdropKey)
            precondition(LoginBackdrop.current == regionalBackdrop)
            defaults.set(LoginBackdrop.japan.rawValue, forKey: DeveloperMode.loginBackdropKey)
            if CommandLine.arguments[1] == "sandbox" {
                DeveloperMode.sandboxRequested = true
                precondition(DeveloperMode.isSandbox && DeveloperMode.sandboxRequested)
                precondition(!AISource.selectable.contains(.cloud))
                LobeHubAccount.shared.isSignedIn = false
                precondition(AISource.current == .local)
                DeveloperMode.setServer("https://override.example.invalid")
                precondition(DeveloperMode.serverOverride == nil && !DeveloperMode.syncResetPending)
                DeveloperMode.disable()
                precondition(LoginBackdrop.current == regionalBackdrop)
                precondition(!DeveloperMode.isEnabled && !DeveloperMode.sandboxRequested && DeveloperMode.restartPending)
            } else {
                precondition(!DeveloperMode.isSandbox)
                defaults.set("local", forKey: AISource.debugKey)
                precondition(AISource.current == .local && AISource.selectable.contains(.local))
                DeveloperMode.setServer("  https://override.example.invalid  ")
                precondition(AppServices.relayBaseURL.host == "override.example.invalid")
                precondition(DeveloperMode.syncResetPending && DeveloperMode.restartPending)
                let store = LedgerStore()
                defaults.set("old-token", forKey: RelayClient.tokenKey)
                DeveloperMode.resetSyncIfPending(store)
                precondition(store.detached && defaults.string(forKey: RelayClient.tokenKey) == nil)
                precondition(!DeveloperMode.syncResetPending)
                DeveloperMode.sandboxRequested = true
                precondition(DeveloperMode.sandboxRequested && DeveloperMode.restartPending)
                DeveloperMode.disable()
                precondition(LoginBackdrop.current == regionalBackdrop)
                precondition(!DeveloperMode.isEnabled && !DeveloperMode.sandboxRequested)
                precondition(DeveloperMode.serverOverride == nil && AISource.current == .cloud)
                precondition(DeveloperMode.syncResetPending)
                DeveloperMode.enable()
                precondition(DeveloperMode.isEnabled)
            }
            print("Developer channel ok: \\(CommandLine.arguments[1])")
            return
        }
        precondition(!DeveloperMode.isAvailable)
        for selected in LoginBackdrop.allCases {
            defaults.set(selected.rawValue, forKey: DeveloperMode.loginBackdropKey)
            precondition(LoginBackdrop.current == regionalBackdrop, "App Store must ignore stale catalog overrides")
        }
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
        precondition(AppServices.relayBaseURL.scheme == "https" && AppServices.relayBaseURL.host == JoinLink.apiHost)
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
(work / 'proof.swift').write_text(developer + source + backdrop + stubs + probe)
PY
xcrun swiftc -parse-as-library "$WORK/proof.swift" -o "$WORK/musubicho-release-proof"
"$WORK/musubicho-release-proof" store
"$WORK/musubicho-release-proof" missing
"$WORK/musubicho-release-proof" testflight
"$WORK/musubicho-release-proof" sandbox
xcrun swiftc -D DEBUG -parse-as-library "$WORK/proof.swift" -o "$WORK/musubicho-debug-proof"
"$WORK/musubicho-debug-proof" debug

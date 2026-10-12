import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import os
import UIKit

enum ClipHandover {
    struct Outcome: Equatable {
        var actorId: EntityID
        var ledgerId: EntityID?
    }

    @MainActor static var openLedgerId: EntityID?
    private static let log = Logger(subsystem: "dev.innei.musubicho", category: "clip-handover")

    @MainActor static func adoptIfPresent() {
        guard let clip = ClipContainer.shared(), FileManager.default.fileExists(atPath: clip.databaseURL.path),
              let directory = try? AppServices.dataset.currentDirectory() else { return }
        guard let outcome = run(from: clip, appDefaults: .standard, into: directory) else {
            log.notice("App Clip data left in place: this app already has its own identity or data")
            return
        }
        openLedgerId = outcome.ledgerId
    }

    @MainActor static func openAdoptedLedger(in navigation: UINavigationController) -> Bool {
        guard let id = openLedgerId else { return false }
        openLedgerId = nil
        guard let ledger = try? AppServices.store.writer.read({ try Ledger.fetchOne($0, key: id.description) }) else { return false }
        FirstLaunch.done = true
        navigation.pushViewController(LedgerViewController(ledger: ledger), animated: false)
        return true
    }

    static func run(from clip: ClipContainer, appDefaults: UserDefaults, into directory: URL, fileManager: FileManager = .default) -> Outcome? {
        guard appDefaults.string(forKey: ClipContainer.actorIdKey) == nil,
              !fileManager.fileExists(atPath: directory.appending(path: "ledger.sqlite").path),
              fileManager.fileExists(atPath: clip.databaseURL.path),
              let rawActor = clip.defaults.string(forKey: ClipContainer.actorIdKey), let actorId = EntityID(rawActor),
              let items = try? fileManager.contentsOfDirectory(at: clip.root, includingPropertiesForKeys: nil) else { return nil }
        var moved: [(from: URL, to: URL)] = []
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            for item in items {
                let target = directory.appending(path: item.lastPathComponent)
                try fileManager.moveItem(at: item, to: target)
                moved.append((item, target))
            }
        } catch {
            for step in moved.reversed() { try? fileManager.moveItem(at: step.to, to: step.from) }
            return nil
        }
        appDefaults.set(actorId.description, forKey: ClipContainer.actorIdKey)
        if let token = clip.defaults.string(forKey: RelayClient.tokenKey) { appDefaults.set(token, forKey: RelayClient.tokenKey) }
        let ledgerId = clip.defaults.string(forKey: ClipContainer.lastLedgerKey).flatMap { EntityID($0) }
        try? fileManager.removeItem(at: clip.root)
        for key in [ClipContainer.actorIdKey, RelayClient.tokenKey, ClipContainer.lastLedgerKey, ClipContainer.signedInKey, ClipContainer.invitesKey] { clip.defaults.removeObject(forKey: key) }
        return Outcome(actorId: actorId, ledgerId: ledgerId)
    }
}

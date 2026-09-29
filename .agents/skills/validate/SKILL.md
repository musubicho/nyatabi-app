---
name: validate
description: Validate Musubicho on connected physical iPhones using sim-use and a standalone XCUITest runner, including form input, shared-ledger sync, offline recovery, and recorded evidence. Use for this project's real-device acceptance and regression checks.
---

# Validate Musubicho

Use sim-use for quick accessibility reads and activations; use XCUITest for text input, gestures, system UI, or reliable assertions. The physical sim-use audit channel has no text-input or coordinate support. Do not ask the user to type merely because `sim-use type` is unavailable. XCUITest has been verified on iPhone 12 and iPhone 17 with iOS 27.

## Prepare

- Read the touched flow and `git status --short`. Preserve existing work and device data. Use a uniquely named QA ledger; only mutate/remove membership in that ledger.
- Discover current devices with `sim-use devices` and `xcrun devicectl list devices`. Never assume a remembered UDID is still connected. Devices must be trusted, in Developer Mode, and unlocked. Ask for unlocking only when launch/UI evidence shows it is needed.
- Bundle: `dev.innei.musubicho`. Read `project.yml` for the current signing team and deployment target; the runner script currently uses team `433DLLA855` and iOS 26. Update if the project changes.
- Installed builds may predate HEAD. Record which build you test; if changed app code matters, build and install that version. Do not uninstall to install an update or reset existing databases/preferences. Legacy UUID databases are currently reset by `LedgerStore.onDisk`; check compatibility before installing across that boundary.
- `AppServices.relayBaseURL` reads `relayBaseURL` from UserDefaults, otherwise Debug uses localhost. A physical phone needs the Mac's reachable LAN hostname/IP. Read Debug → 同步 for actual URL, status, cursor, pending/rejected counts. Do not overwrite the preferences file to change one setting or expose relay tokens in logs.

## Inspect and interact

```sh
xcrun devicectl device process launch --device "$qa_device" dev.innei.musubicho
sim-use ios-device ui --device "$qa_device" --fast
sim-use ios-device tap --device "$qa_device" --label '添加'
sim-use ios-device tap --device "$qa_device" --label '新建账本'
sim-use ios-device tap --device "$qa_device" --id BackButton
sim-use ios-device screenshot --device "$qa_device" --output /tmp/qa-screen.png
```

Use a full `ui` read when `--fast` hides nested labels. Physical element handles do not survive between commands; use observed labels or identifiers. Inspect again after navigation. Lock screens and system UI may return sparse trees; do not infer that the app disappeared. For lifecycle regression, background and reactivate each phone while keeping its nearby page open. Require automatic rediscovery and a received invitation without navigating out and back; reopening the page is only a diagnostic fallback and does not pass this check.

## XCUITest without changing the app project

Write a small test to a temporary `.swift` file, then run:

```sh
bash .agents/skills/validate/scripts/run-ui-tests.sh "$qa_device" /tmp/Validate.swift
# Optionally select one method: ... /tmp/Validate.swift 'Validate/testCreateLedger'
```

The script generates a standalone, development-signed `bundle.ui-testing` runner in a fresh temporary directory. It drives the already installed app by bundle ID; it does not rebuild or replace Musubicho. It keeps the Swift source, build log and `.xcresult` for evidence. Run one runner per device at a time and await completion before changing that device's UI with another tool. Run shell commands with short tool yield times and poll the returned process ID so progress remains visible.

Example; adapt observed labels and scenario, rather than always creating this fixture:

```swift
import XCTest
final class Validate: XCTestCase {
    @MainActor func testCreateLedger() {
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho")
        app.activate() // preserves navigation; launch() is for intentional restarts
        app.buttons["添加"].tap()
        app.buttons["新建账本"].firstMatch.tap()
        let name = app.textFields["账本名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Sync QA unique-run-name")
        let member = app.textFields["添加成员"]
        member.tap()
        member.typeText("QA17\n") // onSubmit commits the member
        app.buttons["创建"].tap()
        XCTAssertTrue(app.navigationBars["Sync QA unique-run-name"].waitForExistence(timeout: 5))
        print(app.debugDescription)
    }
}
```

Amount fields use decimal keyboards. To replace an amount, call `field.tap()` to acquire keyboard focus, send delete keys for its current text, then type the replacement. Tapping trailing blank space by coordinate failed to focus the SwiftUI amount field in this run. Verify the resulting saved amount, not merely that `typeText` returned. Use `app.debugDescription` to diagnose query failures. Prefer accessibility identifiers/labels; element-relative coordinates are acceptable for caret positioning and swipe actions.

## Shared-ledger acceptance

Read `verification/sync/README.md` for the established baseline. For a new run:

1. Create a dedicated two-person ledger on A. Open More → 共享账本. On B open ＋ → 加入附近的账本; observe discovery, invite, accept, and claim the precreated member. Distinguish tapping 邀请 from physically triggering UWB touch.
2. Enter 100 CNY paid by A and 40 CNY paid by B, equally split. Both must show total 140, A +30 and B −30. Verify both payer and consumers.
3. Check offline writes, restart durability, conflicting edits, restoration, and member removal. Use concrete expected amounts and check journal-derived balances on both devices, not just merchant names.
4. Link joining via `musubicho://join?token=…` proves custom URL handling only. Universal links require the deployed HTTPS domain/AASA/entitlement path. Avoid declaring universal links accepted from a local relay or custom URL launch.

For a controlled **relay-unreachable** test without changing the phone's Wi-Fi/cellular settings:

```swift
app.terminate()
app.launchArguments = ["-relayBaseURL", "http://127.0.0.1:9"]
app.launch()
```

This argument overrides UserDefaults only for that process. Record it as relay-unreachable, not airplane-mode validation. Edit through the UI, assert local success and pending upload, kill and relaunch with the same override, then verify persistence. Restore service by terminating and launching **without** the override; `activate()` alone does not change a running process's arguments. Verify the effective URL and pending queue drains. Restore normal launches on both phones at the end even after a failed test. Do not stop a shared relay just to disconnect one test device.

Member removal is in the member row's swipe actions. XCUITest can swipe that row; sim-use physical cannot. Assert the removed phone shows read-only and disables detail editing, place changes, restoration, row swipes, and home composition targeting. For a form opened before removal, saving must show a visible failure alert and preserve its draft; verify no additional financial record/action. Only remove the QA member of the QA ledger.

`verification/sync/FollowUpQA.swift` contains rerunnable checks for the retained QA ledger: run `testReadOnlyOnB`, then `testSaveErrorAndInviterResumeOnA`; next start `testJoinerResumeOnB` and, once it is waiting for an invitation, run `testInviteAfterJoinerResumeOnA`. The latter pair dismisses the invitation without joining. Empty text fields may expose their placeholder as the XCUITest `value`; compare the draft before and after an error rather than assuming the accessibility value is an empty string.

## Evidence and reporting

- Save a concise report under `verification/<scenario>/`, with tested build, device/OS, relay, steps, concrete amounts, failures, and unresolved coverage. Keep credentials and full device database copies out of Git.
- For database evidence, stop the app first, copy `Library/Application Support/ledger.sqlite` and any `-wal` to a private temporary directory using `devicectl device copy from`, and query only the QA ledger. Never copy a modified database back. Relaunch the app when done. A non-atomic copy of a live WAL database is not reliable evidence.
- Journal balance query: join `journalEntry.txId` to `journalTx.id`, filter `journalTx.ledgerId`, group by participant and currency, sum `amountMinor`. Also compare expenses, sync cursor, pending `action.serverSeq IS NULL`, and rejected `serverSeq = -1` for the QA ledger.
- Read actual `.xcresult` summaries with `xcrun xcresulttool get test-results summary`. Separate simulator tests, fake-relay tests, real server tests, true device UI, and manually assisted steps.
- Update `docs/technical/todo.md`: implementation and acceptance are separate. Do not mark skipped or blocked cases as passed. A failed harness compile is not an app failure; fix the harness and rerun the affected case.

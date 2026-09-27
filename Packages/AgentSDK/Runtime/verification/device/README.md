# Physical iPhone verification

Run from the repository root with an unlocked, connected development device:

```sh
python3 Packages/AgentSDK/Runtime/verification/device/run.py \
  --device <physical-device-udid> \
  --profile '<installed manual development wildcard profile name or UUID>'
```

The runner generates an isolated Xcode project under `output/agent-device-verification` and signs it with the selected profile. The profile must include the device and match an installed Apple Development identity. It does not change the production project or request new Apple profiles.

The host app uses the current Musubicho sources and package products, with bundle ID `dev.innei.musubicho.agentverification`. Its database, defaults and default Keychain access group are separate from the production app. XCTest launches this host app; keep the iPhone unlocked while tests start.

Coverage:

- Existing `SDKProbe`: ordered hooks, transformed model requests, typed tool arguments/events, snapshots and continuation without replay, recoverable tool rejection versus fatal storage failure, checkpoint barriers, cancellation and busy/closed sessions.
- Production `ChatSession`: a tool creates a pending card without committing an expense; accepting it commits the expense; cancelling a streamed reply persists an aborted run and suppresses late text.

`LoopbackProvider` binds only `127.0.0.1` on the phone. The default tests use the real provider implementation and native HTTP transport against deterministic SSE fixtures.

The optional `testDeepSeekBusinessFlowOnDevice` uses `deepseek-flash` through the production home `ChatSession` to create a ledger card, confirms it, then asks the same conversation to add a USD 12.50 receipt to that ledger. It checks pending-card behavior, the confirmed expense and payment amount, and writes the synthetic conversation to `Documents/live-chat-transcript.txt`. It skips unless `Library/Caches/deepseek-verification-key` exists in the isolated app container. Supply this file with `devicectl device copy to` after installing the host app; keep the host file private and delete it after copying. The test removes the device file before making a request and clears its temporary Keychain credential on completion. Only synthetic ledger data is used. Never commit credentials or place them in command-line arguments or test logs.

Results are saved as `device-tests.log` and a timestamped `.xcresult` bundle beside the generated project. The verification app remains installed so failures can be inspected.

If XCTest cannot establish its device connection, run `run.py` with `--prepare-only`, then `python3 Packages/AgentSDK/Runtime/verification/device/standalone.py`. Run the printed XcodeGen command and build its `AgentDeviceVerification` scheme for the device. Install and launch the app using `devicectl --console`. This fallback compiles the same SDK and business checks into a small Scene-based host, reports failures on screen, and writes `Documents/verification-result.txt`. It does not exercise the production screen layout. Allow the isolated app's wireless-data access before running the live provider check.

"""Generate an app-hosted fallback for devices where XCTest cannot connect.
First run run.py --prepare-only with the device and signing profile.
Build the printed project, install, and launch with devicectl --console.
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[5]
out = ROOT / 'output/agent-device-verification'
spec = json.loads((out / 'project.json').read_text())
spec['targets'].pop('AgentDeviceTests')
app = spec['targets']['Musubicho']
source = out / 'StandaloneSources'
source.mkdir(exist_ok=True)
# Compile the actual business path without depending on unrelated UI work in progress.
app['sources'] = [str(ROOT / 'App/Sources' / name) for name in [
    'Application/AppServices.swift', 'Screen/Debug/DebugSeed.swift', 'Screen/Debug/DebugSeedGuests.swift',
    'Screen/Chat/AgentPersistence.swift', 'Screen/Chat/AgentContextBuilder.swift',
    'Screen/Chat/AgentSettings.swift', 'Screen/Chat/ChatScope.swift', 'Screen/Chat/ChatSession.swift',
    'Screen/Ledger/ExchangeRateFetcher.swift',
]] + [str(ROOT / 'App/Resources'), str(source)]
app['info']['properties']['UIApplicationSceneManifest'] = {
    'UIApplicationSupportsMultipleScenes': False,
    'UISceneConfigurations': {'UIWindowSceneSessionRoleApplication': [{
        'UISceneConfigurationName': 'Default',
        'UISceneDelegateClassName': '$(PRODUCT_MODULE_NAME).VerificationSceneDelegate',
    }]},
}
for name in ['DeviceTests.swift', 'LoopbackProvider.swift']:
    text = (Path(__file__).parent / name).read_text().replace('import XCTest', 'import Foundation')
    text = text.replace('@testable import Musubicho', '').replace('final class DeviceTests: XCTestCase', 'final class DeviceTests')
    if name == 'DeviceTests.swift':
        for assertion in ['XCTAssertTrue', 'XCTAssertFalse', 'XCTAssertNil', 'XCTAssertEqual']:
            text = text.replace(assertion + '(', 'try Device' + assertion + '(')
    (source / name).write_text(text)
(source / 'SDKProbe.swift').write_text((out / 'SDKProbe.swift').read_text().replace('precondition(', 'probePrecondition('))
(source / 'Main.swift').write_text((Path(__file__).parent / 'StandaloneMain.swift.txt').read_text())
runtime = f'/bin/sh "{ROOT}/Packages/AgentSDK/Runtime/build-for-xcode.sh"'
agent_runtime = [{'name': 'Build pi Agent runtime', 'script': runtime, 'settingsTarget': 'Musubicho'}]
spec['schemes'] = {'AgentDeviceVerification': {
    'build': {'preActions': agent_runtime, 'targets': {'Musubicho': 'all'}},
    'run': {'config': 'Debug', 'preActions': agent_runtime},
}}
(out / 'standalone.json').write_text(json.dumps(spec, indent=2))
(out / 'StandaloneProject').mkdir(exist_ok=True)
print(f'xcodegen generate --spec {out}/standalone.json --project {out}/StandaloneProject')

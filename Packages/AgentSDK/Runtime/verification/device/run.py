"""Run SDK and ChatSession tests on a physical iPhone in an isolated app container.
Requires Xcode, XcodeGen, a development signing identity and a manually managed
wildcard provisioning profile covering the device. Does not alter project.yml.
"""
import argparse
from datetime import datetime
import json
from pathlib import Path
import plistlib
import subprocess

ROOT = Path(__file__).resolve().parents[5]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--device', required=True)
parser.add_argument('--profile', required=True, help='Installed development wildcard profile name or UUID')
parser.add_argument('--prepare-only', action='store_true', help='Generate the signed project without running XCTest')
args = parser.parse_args()
profiles = []
for directory in [Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles',
                  Path.home() / 'Library/MobileDevice/Provisioning Profiles']:
    for file in directory.glob('*.mobileprovision'):
        result = subprocess.run(['security', 'cms', '-D', '-i', str(file)], capture_output=True)
        if result.returncode:
            continue
        profile = plistlib.loads(result.stdout)
        if args.profile in [profile.get('Name'), profile.get('UUID')]:
            profiles.append(profile)
if not profiles:
    parser.error('Profile not found')
profile = max(profiles, key=lambda p: p['ExpirationDate'])
entitlements = profile['Entitlements']
if (profile.get('IsXcodeManaged') or not entitlements.get('get-task-allow')
        or not entitlements.get('application-identifier', '').endswith('.*')
        or args.device not in profile.get('ProvisionedDevices', [])
        or profile['ExpirationDate'] <= datetime.utcnow()):
    parser.error('Need an unexpired, manually managed development wildcard profile covering this device')

out = ROOT / 'output/agent-device-verification'
out.mkdir(parents=True, exist_ok=True)
spec = json.loads(subprocess.check_output(['ruby', '-ryaml', '-rjson', '-e',
                                          'puts JSON.generate(YAML.load_file(ARGV[0]))', str(ROOT / 'project.yml')]))
spec['name'] = 'MusubichoDeviceVerification'
# Hosted tests cause shared package products to link dynamically; declare the GRDB imports explicitly.
spec['packages']['GRDB'] = {'url': 'https://github.com/groue/GRDB.swift.git', 'from': '7.11.1'}
spec['packages']['AgentSDK']['path'] = str(ROOT / 'Packages/AgentSDK')
spec['packages']['LedgerKit']['path'] = str(ROOT / 'Packages/LedgerKit')
spec['settings']['base']['DEVELOPMENT_TEAM'] = profile['TeamIdentifier'][0]
app = spec['targets']['Musubicho']
app['dependencies'].append({'package': 'GRDB', 'product': 'GRDB'})
app['sources'] = [str(ROOT / 'App/Sources'), str(ROOT / 'App/Resources')]
app['info']['path'] = str(out / 'App-Info.plist')
app['info']['properties']['CFBundleDisplayName'] = 'Agent Verification'
signing = {'CODE_SIGN_STYLE': 'Manual', 'CODE_SIGN_IDENTITY': 'Apple Development',
           'PROVISIONING_PROFILE_SPECIFIER': profile['UUID']}
app['settings']['base'].update(signing)
app['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'] = 'dev.innei.musubicho.agentverification'
runtime = f'/bin/sh "{ROOT}/Packages/AgentSDK/Runtime/build-for-xcode.sh"'
app['preBuildScripts'] = [{'name': 'Build pi Agent runtime', 'script': runtime, 'basedOnDependencyAnalysis': False}]
agent_runtime = [{'name': 'Build pi Agent runtime', 'script': runtime, 'settingsTarget': 'Musubicho'}]
app['settings']['base']['TARGETED_DEVICE_FAMILY'] = '1'
spec['targets']['AgentDeviceTests'] = {
    'type': 'bundle.unit-test', 'platform': 'iOS',
    'sources': [str(ROOT / 'Packages/AgentSDK/Runtime/verification/device'), str(out / 'SDKProbe.swift')],
    'dependencies': [{'target': 'Musubicho'}, {'package': 'AgentSDK', 'product': 'AgentClient'},
                     {'package': 'LedgerKit', 'product': 'LedgerDomain'}, {'package': 'LedgerKit', 'product': 'LedgerPersistence'},
                     {'package': 'GRDB', 'product': 'GRDB'}],
    'settings': {'base': dict(signing, PRODUCT_BUNDLE_IDENTIFIER='dev.innei.musubicho.agentverification.tests',
                             GENERATE_INFOPLIST_FILE=True)},
}
spec['schemes'] = {'AgentDeviceVerification': {
    'build': {'preActions': agent_runtime, 'targets': {'Musubicho': 'all', 'AgentDeviceTests': 'test'}},
    'test': {'config': 'Debug', 'preActions': agent_runtime, 'targets': ['AgentDeviceTests']},
}}
(out / 'SDKProbe.swift').write_text('@testable import AgentClient\n' + (ROOT / 'Packages/AgentSDK/Runtime/verification/SDKProbe.swift').read_text())
(out / 'project.json').write_text(json.dumps(spec, indent=2))
subprocess.run(['xcodegen', 'generate', '--spec', str(out / 'project.json'), '--project', str(out)], check=True)
if args.prepare_only:
    raise SystemExit(0)
log = out / 'device-tests.log'
result_bundle = out / (datetime.now().strftime('%Y%m%d-%H%M%S') + '.xcresult')
print(f'Testing on {args.device}; log: {log}', flush=True)
with log.open('w') as stream:
    result = subprocess.run(['xcodebuild', '-project', str(out / 'MusubichoDeviceVerification.xcodeproj'),
                             '-scheme', 'AgentDeviceVerification', '-destination', f'platform=iOS,id={args.device}',
                             '-derivedDataPath', str(out / 'DerivedData'), '-resultBundlePath', str(result_bundle), 'test'],
                            stdout=stream, stderr=subprocess.STDOUT)
print('\n'.join(log.read_text().splitlines()[-25:]))
result.check_returncode()

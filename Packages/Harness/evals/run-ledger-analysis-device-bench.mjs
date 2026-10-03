import { build } from 'rolldown';
import { mkdtempSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
const device = process.argv[2];
if (!device) throw new Error('Pass a connected physical iPhone UDID');
const output = resolve(process.argv[3] ?? 'evals/results/2026-10-04-ledger-analysis-native');
mkdirSync(output, { recursive: true });
const temp = mkdtempSync(resolve(tmpdir(), 'ledger-analysis-bench-'));
const bundle = 'dev.innei.musubicho.analysisbench';
await build({ input: resolve(import.meta.dirname, 'ledger-analysis-bench.ts'), output: { file: `${temp}/bench.js`, format: 'iife', name: 'LedgerAnalysisBench' }, platform: 'browser', logLevel: 'warn' });
writeFileSync(`${temp}/Bench.swift`, String.raw`import SwiftUI
import JavaScriptCore
import CryptoKit
import Darwin

func runBench() throws -> String {
    let context = JSContext()!
    let nativeHash: @convention(block) (String) -> String = { text in
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    context.setObject(nativeHash, forKeyedSubscript: "nativeHash" as NSString)
    let script = String(data: Data(base64Encoded: "${readFileSync(`${temp}/bench.js`).toString('base64')}")!, encoding: .utf8)!
    context.evaluateScript(script)
    if let error = context.exception { throw NSError(domain: error.toString(), code: 1) }
    var rows: [[String: Any]] = []
    for mode in ["portable", "native"] {
      for kind in ["expense_total", "paid", "borne"] {
        for count in [100, 1000, 10000] {
            let facts = context.evaluateScript("JSON.stringify(ledgerAnalysisFixture(\(count)))")!.toString()!
            let readFacts: @convention(block) () -> String = { facts }
            context.setObject(readFacts, forKeyedSubscript: "nativeFacts" as NSString)
            let digest = mode == "native" ? "nativeHash" : "undefined"
            context.evaluateScript("globalThis.benchResult = null; ledgerAnalysisBenchmark(\(count), nativeFacts, '\(kind)', \(digest)).then(r => globalThis.benchResult = JSON.stringify(r), e => globalThis.benchResult = JSON.stringify({error: String(e)}));")
            if let error = context.exception { throw NSError(domain: error.toString(), code: 2) }
            let text = context.objectForKeyedSubscript("benchResult")!.toString()!
            var row = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
            if let error = row["error"] { throw NSError(domain: String(describing: error), code: 3) }
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            row["processMaxRSSBytes"] = usage.ru_maxrss
            row["mode"] = mode
            rows.append(row)
        }
      }
    }
    let result: [String: Any] = ["runtime": "physical iPhone JavaScriptCore standalone Release app", "os": ProcessInfo.processInfo.operatingSystemVersionString, "rows": rows]
    return String(data: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!
}

@main struct AnalysisBenchApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Measuring ledger queries…").task {
                await Task.detached(priority: .userInitiated) {
                    do {
                        let text = try runBench()
                        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("bench.json")
                        try text.write(to: url, atomically: true, encoding: .utf8)
                        print("ANALYSIS_BENCH " + text)
                        exit(0)
                    } catch { print("ANALYSIS_BENCH_ERROR " + String(describing: error)); exit(1) }
                }.value
            }
        }
    }
}
`);
writeFileSync(`${temp}/project.yml`, `name: AnalysisBench
options:
  deploymentTarget:
    iOS: '26.0'
settings:
  base:
    DEVELOPMENT_TEAM: 433DLLA855
    CODE_SIGN_STYLE: Automatic
    GENERATE_INFOPLIST_FILE: YES
    SWIFT_VERSION: '6.0'
targets:
  AnalysisBench:
    type: application
    platform: iOS
    sources: [Bench.swift]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: ${bundle}
        TARGETED_DEVICE_FAMILY: 1
        INFOPLIST_KEY_UILaunchScreen_Generation: YES
        INFOPLIST_KEY_UIApplicationSceneManifest_Generation: YES
`);
function command(name, args, logName) {
  const result = spawnSync(name, args, { encoding: 'utf8', timeout: 240_000, maxBuffer: 16 << 20 });
  const text = (result.stdout ?? '') + (result.stderr ?? '');
  if (logName) writeFileSync(`${output}/${logName}`, text);
  if (result.status !== 0) { console.error(text.slice(-6000)); throw new Error(`${name} failed: ${result.status}`); }
  return text;
}
console.log(`Evidence directory: ${temp}`);
command('xcodegen', ['generate', '--spec', `${temp}/project.yml`]);
command('xcodebuild', ['-project', `${temp}/AnalysisBench.xcodeproj`, '-scheme', 'AnalysisBench', '-configuration', 'Release', '-destination', `platform=iOS,id=${device}`, '-derivedDataPath', `${temp}/build`, '-allowProvisioningUpdates', 'build'], 'build.log');
command('xcrun', ['devicectl', 'device', 'install', 'app', '--device', device, `${temp}/build/Build/Products/Release-iphoneos/AnalysisBench.app`]);
const launch = command('xcrun', ['devicectl', 'device', 'process', 'launch', '--device', device, '--terminate-existing', '--console', bundle], 'launch.log');
const match = /ANALYSIS_BENCH (\{[^\n]+\})/.exec(launch);
if (!match) throw new Error('No benchmark result in app output');
const result = JSON.parse(match[1]);
for (const row of result.rows.filter(r => r.mode === 'native')) {
  const portable = result.rows.find(r => r.mode === 'portable' && r.kind === row.kind && r.count === row.count);
  if (row.snapshot !== portable?.snapshot || JSON.stringify(row.totals) !== JSON.stringify(portable?.totals)) throw new Error('Native snapshot or totals differ');
}
writeFileSync(`${output}/iphone17.json`, JSON.stringify({ date: new Date().toISOString(), ...result }, null, 2));
for (const row of result.rows.filter(r => r.count === 10000)) console.log(JSON.stringify(row));

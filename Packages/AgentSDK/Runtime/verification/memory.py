"""Repeatable isolated runtime memory baseline; no credentials or app data.
Usage: python3 verification/memory.py [--ios BOOTED_UDID] [--repeats 3]
"""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import threading
import time

RUNTIME = Path(__file__).resolve().parents[1]
ROOT = RUNTIME.parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--ios')
parser.add_argument('--repeats', type=int, default=3)
args = parser.parse_args()
assert args.repeats > 0

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        def chunk(delta, finish=None):
            event = {'id': 'memory', 'choices': [{'index': 0, 'delta': delta, 'finish_reason': finish}]}
            self.wfile.write(('data: ' + json.dumps(event) + '\n\n').encode())
            self.wfile.flush()
        if any(m['role'] == 'tool' for m in body['messages']):
            for _ in range(20):
                chunk({'content': 'x' * 1024})
                time.sleep(0.005)
            chunk({}, 'stop')
        else:
            chunk({'tool_calls': [{'index': 0, 'id': 'probe-call', 'type': 'function',
                                  'function': {'name': 'probe', 'arguments': '{}'}}]}, 'tool_calls')
        self.wfile.write(b'data: [DONE]\n\n')

subprocess.run(['corepack', 'pnpm', 'run', 'build'], cwd=RUNTIME, check=True,
                env=os.environ | {'COREPACK_ENABLE_DOWNLOAD_PROMPT': '0'})
# Instrument a build copy: production code and user's edits stay untouched.
source = (ROOT / 'Packages/AgentSDK/Sources/AgentClient/PiAgentRuntime.swift').read_text()
needle = 'try install(script: script, source: scriptURL)'
assert source.count(needle) == 1
source = source.replace(needle, needle + '\n                memoryMark("bundle_loaded")')
needle = '_ = try invoke("configure", [configurationJSON])'
assert source.count(needle) == 1
source = source.replace(needle, needle + '\n                memoryMark("configured")')
host = RUNTIME / 'dist/MemoryHost.swift'
host.write_text(source)
sdk_name = 'iphonesimulator' if args.ios else 'macosx'
sdk = subprocess.check_output(['xcrun', '--sdk', sdk_name, '--show-sdk-path'], text=True).strip()
binary = RUNTIME / f'dist/memory-{sdk_name}'
subprocess.run(['xcrun', '--sdk', sdk_name, 'swiftc', '-O', '-swift-version', '6', '-parse-as-library',
                str(ROOT / 'Packages/AgentSDK/Sources/AppDiagnostics/NetworkDiagnostics.swift'),
                '-sdk', sdk, '-target', 'arm64-apple-ios26.0-simulator' if args.ios else 'arm64-apple-macosx26.0',
                str(host), str(RUNTIME / 'verification/MemoryProbe.swift'), '-o', str(binary)], check=True)
subprocess.run(['codesign', '--force', '--sign', '-', str(binary)], check=True)
server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
rows = []
try:
    for mode in ['empty', 'cold', 'history', 'cycles', 'turns']:
        for repeat in range(args.repeats):
            command = [str(binary), mode, str(RUNTIME / 'dist/agent.js'), f'http://127.0.0.1:{server.server_port}/v1']
            if args.ios: command = ['xcrun', 'simctl', 'spawn', args.ios, *command]
            result = subprocess.run(command, capture_output=True, text=True, timeout=90)
            if result.returncode:
                print(result.stdout, result.stderr)
                result.check_returncode()
            samples = [json.loads(line) for line in result.stdout.splitlines() if line.startswith('{')]
            assert samples and samples[-1]['stage'] in ['closed', 'settled']
            rows.append({'mode': mode, 'repeat': repeat, 'samples': samples})
            print(f'{sdk_name} {mode} #{repeat + 1}: peak {max(s["sampledPeak"] for s in samples)/1048576:.2f} MiB', flush=True)
finally:
    server.shutdown()
output = RUNTIME / f'dist/memory-{sdk_name}.json'
output.write_text(json.dumps({'platform': sdk_name, 'device': args.ios, 'optimization': '-O',
                              'samplingMs': 10, 'bundleBytes': (RUNTIME / 'dist/agent.js').stat().st_size,
                              'runs': rows}, indent=2) + '\n')
print(output)

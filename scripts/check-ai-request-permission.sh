#!/bin/bash
# Tests the actual Swift native HTTP bridge against a loopback server, without calling an AI model.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d /tmp/musubicho-ai-permission.XXXXXX)
SERVER_PID=
cleanup() {
  if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null || true; wait "$SERVER_PID" 2>/dev/null || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT
cat > "$WORK/server.py" <<'PY'
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import sys
class Handler(BaseHTTPRequestHandler):
    count = 0
    def do_GET(self):
        if self.path != '/count': Handler.count += 1
        self.send_response(200); self.end_headers()
        self.wfile.write(str(Handler.count).encode())
    def log_message(self, *args): pass
server = HTTPServer(('127.0.0.1', 0), Handler)
Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
PY
python3 "$WORK/server.py" "$WORK/port" & SERVER_PID=$!
for _ in $(seq 1 50); do [ ! -f "$WORK/port" ] || break; sleep 0.1; done
cat > "$WORK/bridge.js" <<'JS'
globalThis.NyatabiAgent = {
  configure(raw) { this.url = JSON.parse(raw).model.baseUrl; this.seq = 0; },
  run(id) { this.runId = id; nativeFetch(++this.seq, JSON.stringify({ url: this.url + '/input', method: 'GET', headers: {} })); },
  receiveHTTP(id, kind, raw) {
    if (kind === 'chunk') nativeResumeHTTP(id);
    if (kind === 'end') nativeFinish(this.runId, 'allowed');
    if (kind === 'error') nativeFinish(this.runId, JSON.parse(raw));
    return true;
  },
  abort() {}, close() {},
};
JS
cat > "$WORK/probe.swift" <<'SWIFT'
import Foundation
enum Denied: LocalizedError {
    case permission
    var errorDescription: String? { "permission withdrawn" }
}
actor Permission {
    var allowed = true
    var checks = 0
    func require() throws { checks += 1; if !allowed { throw Denied.permission } }
    func revoke() { allowed = false }
}
@main struct PermissionProof {
    static func main() async throws {
        let address = CommandLine.arguments[1]
        let script = URL(filePath: CommandLine.arguments[2])
        let permission = Permission()
        let config = String(decoding: try JSONSerialization.data(withJSONObject: ["model": ["baseUrl": address]]), as: UTF8.self)
        let runtime = try PiAgentRuntime(configurationJSON: config, scriptURL: script, authorizeHTTPRequest: { try await permission.require() }) { _, _ in "{}" }
        let allowed = try await runtime.run(id: "allowed")
        precondition(allowed == "allowed")
        await permission.revoke()
        let denied = try await runtime.run(id: "denied")
        precondition(denied == "permission withdrawn")
        let (data, _) = try await URLSession.shared.data(from: URL(string: address + "/count")!)
        precondition(String(decoding: data, as: UTF8.self) == "1", "the denied request reached the upstream server")
        let checks = await permission.checks
        precondition(checks == 2)
        runtime.close()
        print("AI request permission ok: one allowed request reached upstream; the request after withdrawal was blocked before sending")
    }
}
SWIFT
xcrun swiftc -parse-as-library "$ROOT/Packages/AgentSDK/Sources/AppDiagnostics/NetworkDiagnostics.swift" "$ROOT/Packages/AgentSDK/Sources/AgentClient/PiAgentRuntime.swift" "$WORK/probe.swift" -o "$WORK/proof"
"$WORK/proof" "http://127.0.0.1:$(cat "$WORK/port")" "$WORK/bridge.js"

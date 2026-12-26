#if DEBUG
import CQuickJS
import Darwin
import JavaScriptCore
import SwiftUI

struct SandboxSpikeView: View {
    @State private var last = "Tap a probe."
    @State private var log: [String] = []
    @State private var running = false

    var body: some View {
        Form {
            Section {
                Text(verbatim: last).font(.footnote.monospaced()).textSelection(.enabled)
            } header: { Text(verbatim: "Last result") }
            Section {
                Button {
                    running = true
                    last = "Running all probes…"
                    Task {
                        for (title, action) in SandboxProbes.all {
                            let result = await Task.detached(priority: .userInitiated) { await action() }.value
                            record("\(title)\n\(result)")
                        }
                        running = false
                    }
                } label: { Text(verbatim: "Run all probes except the JSC runaway") }
                .accessibilityIdentifier("sandbox-run-all")
            }
            Section {
                probe("QuickJS · while(true) {} with a 500 ms deadline") { SandboxProbes.quickJS("while (true) {}", timeoutMs: 500) }
                probe("QuickJS · sum 1e7") { SandboxProbes.quickJS(SandboxProbes.sum, timeoutMs: 10_000) }
                probe("QuickJS · 1,000 host calls") { SandboxProbes.quickJS(SandboxProbes.hostCalls, timeoutMs: 10_000) }
                probe("QuickJS · what the script can reach") { SandboxProbes.quickJS(SandboxProbes.reach, timeoutMs: 1000) }
                probe("QuickJS · 64 MB allocation over a 16 MB cap") { SandboxProbes.quickJS("return 'x'.repeat(64 * 1024 * 1024).length", timeoutMs: 5000) }
            } header: { Text(verbatim: "QuickJS") }
            Section {
                probe("JSC · sum 1e7") { SandboxProbes.jsc(SandboxProbes.sum) }
                probe("JSC · 1,000 host calls") { SandboxProbes.jsc(SandboxProbes.hostCalls) }
                probe("JSC · what the script can reach") { SandboxProbes.jsc(SandboxProbes.reach) }
                probe("JSC · while(true) {} (leaks a spinning thread until relaunch)") { await SandboxProbes.jscRunaway() }
                probe("JSC · private time-limit symbol present?") { SandboxProbes.jscPrivateTimeLimit() }
            } header: { Text(verbatim: "JavaScriptCore (separate JSVirtualMachine)") } footer: {
                Text(verbatim: "The public JSC API cannot stop a script. The private JSContextGroupSetExecutionTimeLimit is only probed, never called: it is not App Store–safe.")
            }
            Section {
                ForEach(Array(log.enumerated().reversed()), id: \.offset) { Text(verbatim: $0.element).font(.caption.monospaced()) }
            } header: { Text(verbatim: "Log") }
        }
        .disabled(running)
        .navigationTitle(Text(verbatim: "JS sandbox engines"))
    }

    private func probe(_ title: String, _ action: @escaping @Sendable () async -> String) -> some View {
        Button {
            running = true
            last = "Running: \(title)…"
            Task {
                let result = await Task.detached(priority: .userInitiated) { await action() }.value
                record("\(title)\n\(result)")
                running = false
            }
        } label: { Text(verbatim: title) }
    }

    // Also appended to Documents/sandbox-spike.log so a run can be read back from the simulator.
    private func record(_ entry: String) {
        last = entry
        log.append(entry)
        let url = URL.documentsDirectory.appending(path: "sandbox-spike.log")
        let line = Data((entry.replacingOccurrences(of: "\n", with: " => ") + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }
}

enum SandboxProbes {
    static let all: [(String, @Sendable () async -> String)] = [
        ("QuickJS · while(true) {} with a 500 ms deadline", { quickJS("while (true) {}", timeoutMs: 500) }),
        ("QuickJS · sum 1e7", { quickJS(sum, timeoutMs: 10_000) }),
        ("QuickJS · 1,000 host calls", { quickJS(hostCalls, timeoutMs: 10_000) }),
        ("QuickJS · what the script can reach", { quickJS(reach, timeoutMs: 1000) }),
        ("QuickJS · 64 MB allocation over a 16 MB cap", { quickJS("return 'x'.repeat(64 * 1024 * 1024).length", timeoutMs: 5000) }),
        ("QuickJS · deep recursion", { quickJS("const f = n => f(n + 1); return f(0)", timeoutMs: 5000) }),
        ("JSC · sum 1e7", { jsc(sum) }),
        ("JSC · 1,000 host calls", { jsc(hostCalls) }),
        ("JSC · what the script can reach", { jsc(reach) }),
        ("JSC · private time-limit symbol present?", { jscPrivateTimeLimit() }),
    ]

    static let sum = "let s = 0; for (let i = 0; i < 1e7; i++) s += i; return s"
    static let hostCalls = "let n = 0; for (let i = 0; i < 1000; i++) n += host('echo', { i }).i; return n"
    static let reach = """
        return ['fetch', 'XMLHttpRequest', 'require', 'process', 'setTimeout', 'os', 'std', 'nativeFetch', 'harness']
          .map(k => k + ':' + typeof globalThis[k]).join(' ')
        """

    private final class Box: @unchecked Sendable { var calls = 0 }

    static func quickJS(_ source: String, timeoutMs: Double) -> String {
        let box = Box()
        let host: qjs_host_fn = { context, name, arguments in
            let box = Unmanaged<Box>.fromOpaque(context!).takeUnretainedValue()
            box.calls += 1
            _ = name
            return strdup(arguments.map { String(cString: $0) } ?? "null")
        }
        let program = "JSON.stringify((function () {\n\(source)\n})()) ?? 'null'"
        var result = program.withCString { qjs_sandbox_run($0, timeoutMs, 16 * 1024 * 1024, 10_000, nil, host, Unmanaged.passUnretained(box).toOpaque()) }
        defer { qjs_result_free(&result) }
        let status = ["finished", "threw", "interrupted"][Int(result.status)]
        return "\(status) in \(format(result.elapsed_ms)) · host calls \(result.host_calls) · \(String(cString: result.output).prefix(300))"
    }

    static func jsc(_ source: String) -> String {
        guard let context = JSContext(virtualMachine: JSVirtualMachine()) else { return "no context" }
        let host: @convention(block) (String, JavaScriptCore.JSValue) -> JavaScriptCore.JSValue = { _, arguments in arguments }
        context.setObject(host, forKeyedSubscript: "host" as NSString)
        var thrown: String?
        context.exceptionHandler = { _, error in thrown = error?.toString() }
        let start = CFAbsoluteTimeGetCurrent()
        let value = context.evaluateScript("JSON.stringify((function () {\n\(source)\n})())")
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        return thrown.map { "threw in \(format(elapsed)) · \($0)" } ?? "finished in \(format(elapsed)) · \(value?.toString() ?? "nil")"
    }

    static func jscRunaway() async -> String {
        final class Flag: @unchecked Sendable { var finished = false }
        let flag = Flag()
        let thread = Thread {
            let context = JSContext(virtualMachine: JSVirtualMachine())
            context?.evaluateScript("while (true) {}")
            flag.finished = true
        }
        thread.start()
        try? await Task.sleep(for: .seconds(2))
        thread.cancel()
        try? await Task.sleep(for: .milliseconds(500))
        return flag.finished ? "stopped (unexpected)" : "still running 2.5 s later; Thread.cancel() has no effect and the thread cannot be reclaimed"
    }

    static func jscPrivateTimeLimit() -> String {
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit")
        return symbol == nil ? "not found" : "present at runtime (private API; not used)"
    }

    private static func format(_ ms: Double) -> String { String(format: "%.1f ms", ms) }
}
#endif

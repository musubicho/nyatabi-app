import Foundation
import JavaScriptCore
import Darwin

// Process footprint, not JS heap size. No forced GC or allocator trimming.
private func memory() -> (UInt64, UInt64) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS)
    return (info.phys_footprint, info.resident_size)
}

private final class Sampler: @unchecked Sendable {
    let lock = NSLock()
    var peak: UInt64 = 0
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "memory-sampler"))
    init() {
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let value = memory().0
            lock.lock(); peak = max(peak, value); lock.unlock()
        }
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.resume()
    }
    func mark(_ stage: String) {
        let (footprint, rss) = memory()
        lock.lock(); let maximum = max(peak, footprint); peak = footprint; lock.unlock()
        let row: [String: Any] = ["stage": stage, "footprint": footprint, "rss": rss, "sampledPeak": maximum]
        print(String(decoding: try! JSONSerialization.data(withJSONObject: row, options: .sortedKeys), as: UTF8.self))
    }
}
private let sampler = Sampler()
// Called only by an instrumented build copy of the production host.
func memoryMark(_ stage: String) { sampler.mark(stage) }

private func json(_ object: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
}

@main struct MemoryProbe {
    static func main() async throws {
        let mode = CommandLine.arguments[1]
        let script = URL(fileURLWithPath: CommandLine.arguments[2])
        let base = CommandLine.arguments[3]
        memoryMark("warmup") // Warm measurement/JSON machinery before baseline.
        try await Task.sleep(for: .milliseconds(100))
        memoryMark("baseline")
        if mode == "empty" {
            autoreleasepool {
                let context = JSContext()!
                context.evaluateScript("1 + 1")
                memoryMark("empty_jsc")
                withExtendedLifetime(context) {}
            }
            try await Task.sleep(for: .seconds(1))
            memoryMark("closed")
            return
        }
        let count = ["cycles", "turns"].contains(mode) ? 30 : 1
        for iteration in 1...count {
            var runtime: PiAgentRuntime? = try autoreleasepool {
                let history: [[String: Any]] = mode == "history" ? (0..<100).map { index in
                    ["id": "history-\(index)", "message": ["role": "user", "content": String(repeating: "x", count: 4096), "timestamp": index]]
                } : []
                let config = try json([
                    "conversationId": "memory", "systemPrompt": "Memory fixture", "apiKey": "fixture",
                    "model": ["id": "fixture", "name": "fixture", "provider": "openai", "api": "openai-completions",
                              "baseUrl": base, "reasoning": false, "input": ["text"], "contextWindow": 200000,
                              "maxTokens": 256, "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0]],
                    "history": history,
                    "tools": [["name": "probe", "label": "Probe", "description": "Memory fixture tool",
                               "parameters": ["type": "object", "properties": [:] as [String: String]]]],
                ])
                return try PiAgentRuntime(configurationJSON: config, scriptURL: script) { operation, _ in
                    // Awaited no-op checkpoint isolates runtime from database/UI memory.
                    if operation == "tool" { return "{\"content\":[{\"type\":\"text\",\"text\":\"ok\"}],\"details\":{}}" }
                    return "null"
                }
            }
            memoryMark("ready_\(iteration)")
            if mode == "turns" {
                let result = try await runtime!.run(id: "run-\(iteration)", inputJSON: json([
                    "id": "input-\(iteration)", "message": ["role": "user", "content": "Run tool then respond", "timestamp": iteration],
                ]))
                let value = try JSONSerialization.jsonObject(with: Data(result.utf8)) as! [String: Any]
                precondition(value["status"] as? String == "complete", result)
                memoryMark("completed_\(iteration)")
            }
            runtime?.close()
            runtime = nil
            try await Task.sleep(for: .milliseconds(500))
            memoryMark("closed_\(iteration)")
        }
        try await Task.sleep(for: .seconds(2))
        memoryMark("settled")
    }
}

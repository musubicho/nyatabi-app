import CQuickJS
import Foundation
import Testing

private final class Host: @unchecked Sendable {
    var calls: [String] = []
    var cancelAfterFirst: UnsafeMutablePointer<Int32>?
}

private let settle = """
    globalThis.__settle = () => {
      const pending = globalThis.__pending;
      delete globalThis.__output;
      pending.then(result => { globalThis.__output = JSON.stringify(result.value); }, error => { globalThis.__output = 'error: ' + error.message; });
    };
    """

private func run(_ session: OpaquePointer, _ source: String, host: Host, cancelled: UnsafeMutablePointer<Int32>) -> (Int32, String) {
    let callback: qjs_host_fn = { opaque, name, _ in
        guard let opaque, let name else { return nil }
        let host = Unmanaged<Host>.fromOpaque(opaque).takeUnretainedValue()
        host.calls.append(String(cString: name))
        host.cancelAfterFirst?.pointee = 1
        return strdup("1")
    }
    var result = settle.withCString { setup in
        source.withCString { qjs_session_run(session, setup, $0, 2000, 50, cancelled, callback, Unmanaged.passUnretained(host).toOpaque()) }
    }
    defer { qjs_result_free(&result) }
    return (result.status, result.output.map { String(cString: $0) } ?? "")
}

@Test func declarationsCarryOverBetweenRunsOfOneSession() throws {
    let session = try #require(qjs_session_new(16 << 20))
    defer { qjs_session_free(session) }
    let cancelled = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    cancelled.initialize(to: 0)
    defer { cancelled.deallocate() }
    let host = Host()
    #expect(run(session, "const a = await Promise.resolve(20); a + 1", host: host, cancelled: cancelled) == (0, "21"))
    #expect(run(session, "a * 2", host: host, cancelled: cancelled) == (0, "40"))
}

@Test func aCancelledSessionMakesNoFurtherHostCalls() throws {
    let session = try #require(qjs_session_new(16 << 20))
    defer { qjs_session_free(session) }
    let cancelled = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    cancelled.initialize(to: 0)
    defer { cancelled.deallocate() }
    let host = Host()
    host.cancelAfterFirst = cancelled
    let (status, _) = run(session, "host('first', '{}'); host('second', '{}'); 'done'", host: host, cancelled: cancelled)
    #expect(host.calls == ["first"])
    #expect(status != 0)
}

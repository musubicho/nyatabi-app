import Foundation
import Synchronization
import XCTest
@testable import Nyatabi

final class BackupLockTests: XCTestCase {
    func testOnlyOneHolderRunsAtATime() async {
        let lock = BackupLock()
        let events = Mutex([String]())
        await withTaskGroup(of: Void.self) { group in
            for name in ["a", "b", "c"] {
                group.addTask {
                    await lock.withLock {
                        events.withLock { $0.append("start \(name)") }
                        try? await Task.sleep(for: .milliseconds(20))
                        events.withLock { $0.append("end \(name)") }
                    }
                }
            }
        }
        let order = events.withLock { $0 }
        XCTAssertEqual(order.count, 6)
        for index in stride(from: 0, to: order.count, by: 2) {
            XCTAssertEqual(order[index].dropFirst("start ".count), order[index + 1].dropFirst("end ".count))
        }
    }
}

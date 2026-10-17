import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private func folder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "spoken-\(UUID().uuidString)")
}

private func job(_ text: String, at date: Date = Date()) -> SpokenExpenseJob {
    SpokenExpenseJob(id: EntityID(), ledgerId: EntityID(), text: text, createdAt: date, timeZone: "Asia/Tokyo")
}

@Test func anAddedJobStaysPendingAcrossRelaunches() throws {
    let directory = folder()
    let ramen = job("拉面 3000")
    try SpokenExpenseQueue(directory: directory).add(ramen)

    let reopened = SpokenExpenseQueue(directory: directory)
    #expect(reopened.pending().map(\.id) == [ramen.id])
    #expect(reopened.job(ramen.id)?.state == .pending)
}

@Test func aFinishedJobLeavesThePendingList() throws {
    let queue = SpokenExpenseQueue(directory: folder())
    let ramen = job("拉面 3000"), water = job("水 300")
    try queue.add(ramen)
    try queue.add(water)

    try queue.update(ramen.id, state: .saved(reply: "已记好"))
    try queue.update(water.id, state: .failed(reason: "没听清金额"))

    #expect(queue.pending().isEmpty)
    #expect(queue.job(ramen.id)?.state == .saved(reply: "已记好"))
}

@Test func pruningDropsOldFinishedJobsButKeepsPendingOnes() throws {
    let queue = SpokenExpenseQueue(directory: folder())
    let old = Date(timeIntervalSinceNow: -3 * 86_400)
    let done = job("早饭", at: old), waiting = job("午饭", at: old)
    try queue.add(done)
    try queue.add(waiting)
    try queue.update(done.id, state: .saved(reply: ""))

    queue.prune(before: Date(timeIntervalSinceNow: -86_400))

    #expect(queue.job(done.id) == nil)
    #expect(queue.job(waiting.id) != nil)
}

@Test func aRunCutOffBySuspensionStaysPendingForTheNextLaunch() {
    #expect(SpokenExpenseJob.interrupted(by: CancellationError(), failureCode: nil))
    #expect(SpokenExpenseJob.interrupted(by: URLError(.networkConnectionLost), failureCode: nil))
    #expect(SpokenExpenseJob.interrupted(by: NetworkFailure(code: URLError.Code.cancelled.rawValue), failureCode: nil))
    for code in ["interrupted", "backgroundStopped", "backgroundStoppedLocal", "transportError:-1005"] {
        #expect(SpokenExpenseJob.interrupted(by: URLError(.unknown), failureCode: code), "\(code)")
    }
}

@Test func anOfflineOrRefusedRunFails() {
    #expect(!SpokenExpenseJob.interrupted(by: URLError(.notConnectedToInternet), failureCode: nil))
    #expect(!SpokenExpenseJob.interrupted(by: URLError(.unknown), failureCode: "quotaExceeded"))
    #expect(!SpokenExpenseJob.interrupted(by: URLError(.unknown), failureCode: "transportError:-1009"))
}

@Test func aResultReachesTheUserAsANotificationOnlyOnceTheCardIsGone() {
    let ramen = job("拉面 3000", at: Date(timeIntervalSince1970: 1_000))
    let soon = Date(timeIntervalSince1970: 1_010), late = Date(timeIntervalSince1970: 1_100)
    #expect(!ramen.notifies(.saved(reply: ""), resumed: false, now: soon))
    #expect(ramen.notifies(.saved(reply: ""), resumed: false, now: late))
    #expect(ramen.notifies(.failed(reason: "x"), resumed: true, now: soon))
    #expect(!ramen.notifies(.pending, resumed: true, now: late))
}

import Foundation

extension RelayClient {
    // Throws .rejected(429, "FEEDBACK_LIMIT_REACHED") once the account has sent its reports for the day.
    public func sendFeedback(_ report: FeedbackReport, sessionToken: String) async throws -> FeedbackReceipt {
        try await request("POST", "feedback", body: JSONEncoder().encode(report), token: sessionToken, as: FeedbackReceipt.self).value
    }
}

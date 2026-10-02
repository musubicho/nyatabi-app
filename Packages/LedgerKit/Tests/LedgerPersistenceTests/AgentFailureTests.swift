import LedgerPersistence
import Testing

@Test func failedRepliesNeverShowRawEnglish() {
    #expect(AgentFailure.text("Aborted") == "已停止")
    #expect(AgentFailure.text("已停止") == "已停止")
    #expect(AgentFailure.text("interrupted") == "回复被打断了")
    #expect(AgentFailure.text("The request timed out.") == "网络不可用，请联网后重试")
    #expect(AgentFailure.text("LobeHub 登录已失效") == "LobeHub 登录已失效")
    #expect(AgentFailure.text("TypeError: undefined is not a function") == "没能完成，请重试")
    #expect(AgentFailure.text(nil) == "没能完成，请重试")
}

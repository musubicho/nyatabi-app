public enum AgentFailure {
    public static func text(_ error: String?) -> String {
        let code = (error ?? "").lowercased()
        if code == "interrupted" { return "回复被打断了" }
        if code == "aborted" || code == "已停止" || code.contains("cancel") { return "已停止" }
        return known(error) ?? "没能完成，请重试"
    }

    static func known(_ error: String?) -> String? {
        let code = (error ?? "").lowercased()
        if ["network", "offline", "internet", "timed out", "-1009", "-1001"].contains(where: code.contains) { return "网络不可用，请联网后重试" }
        if ["unauthorized", "401", "expired"].contains(where: code.contains) { return "登录已过期，请重新登录" }
        if code.contains("quota") { return "AI 额度已用完" }
        if ["relay", "forbidden", "disabled", "server", "503", "502", "500"].contains(where: code.contains) { return "AI 暂不可用" }
        if let error, error.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return error }
        return nil
    }
}

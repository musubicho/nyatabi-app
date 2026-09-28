import Foundation
import LedgerDomain
import Testing

@Test func coversMatchActivityBeforeDestination() {
    #expect(LedgerCovers.cover(for: "东京五日游") == "fuji")
    #expect(LedgerCovers.cover(for: "北海道滑雪") == "snow")
    #expect(LedgerCovers.cover(for: "冲绳海岛") == "island")
    #expect(LedgerCovers.cover(for: "上海出差") == "city")
    #expect(LedgerCovers.cover(for: "Tokyo Trip") == "fuji")
    #expect(LedgerCovers.cover(for: "周五火锅") == "hotpot")
    #expect(LedgerCovers.cover(for: "五一出游") == "suitcase")
    #expect(LedgerCovers.cover(for: "零碎开销") == LedgerCovers.fallback)
}

@Test func agentCoverWinsOverKeywordsAndInvalidCoverIsDropped() throws {
    #expect(LedgerCovers.cover(type: "hotpot", name: "东京五日游") == "hotpot")
    #expect(LedgerCovers.cover(type: "trip", name: "东京五日游") == "fuji")
    let picked = try LedgerProposal.decode(#"{"name":"周末","currency":"CNY","members":[],"cover":"camping"}"#)
    #expect(picked.cover == "camping")
    let bogus = try LedgerProposal.decode(#"{"name":"周末","currency":"CNY","members":[],"cover":"spaceship"}"#)
    #expect(bogus.cover == nil)
    let schema = try JSONSerialization.jsonObject(with: Data(LedgerProposal.inputSchema.utf8)) as! [String: Any]
    let cover = (schema["properties"] as! [String: Any])["cover"] as! [String: Any]
    #expect(cover["enum"] as? [String] == LedgerCovers.all)
}

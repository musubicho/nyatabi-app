import AgentClient
import Foundation
@testable import Nyatabi
import Testing

private let stored = #"{"v":1,"head":{"icon":"battery","eyebrow":"Settings","title":"Trip battery"},"program":"(function () {})","data":{"days":3},"tree":[{"id":"r/0","type":"Setting","props":{"id":"footprint.tripDefault"},"children":[]},{"id":"r/1","type":"Footer","props":{},"children":[{"id":"r/1/0","type":"Submit","props":{"label":"Done"},"children":[],"handlers":["summary"]}]}],"hooks":{"state":{},"inputs":{}},"compact":false,"changes":[{"id":"footprint.tripDefault","from":"fine","to":"saver","at":"2026-12-29T12:15:00Z"},{"id":"liveActivity.liveDistance","from":"true","to":"false","at":"2026-12-29T12:15:10Z"}],"submitted":{"values":{},"summary":"All set","at":"2026-12-29T12:15:30Z"},"device":"7"}"#

@Test func aStoredCardDecodesWithItsTreeAndWhatTheUserDidOnIt() throws {
    let card = try #require(UICardPayload.decode(stored))
    #expect(card.head.title == "Trip battery" && card.symbol == "battery.75percent")
    #expect(card.tree.map(\.type) == ["Setting", "Footer"] && card.tree[1].children.first?.handlers == ["summary"])
    #expect(card.changes?.count == 2 && card.device == "7")
    #expect(card.submittedAt == Date(timeIntervalSince1970: 1_798_546_530))
    #expect(UICardPayload.decode(#"{"v":1}"#) == nil)
}

@Test func theFrozenSummaryListsEachChangedSettingFromItsOldValueToItsNewOne() throws {
    let card = try #require(UICardPayload.decode(stored))
    let lines = UICardSummary.lines(card.changes ?? [])
    #expect(lines == [
        .init(title: SettingsLabels.title("footprint.tripDefault"), from: SettingsLabels.value("footprint.tripDefault", "fine"),
              to: SettingsLabels.value("footprint.tripDefault", "saver")),
        .init(title: SettingsLabels.title("liveActivity.liveDistance"), from: SettingsLabels.value("liveActivity.liveDistance", "true"),
              to: SettingsLabels.value("liveActivity.liveDistance", "false")),
    ])
    #expect(lines[1].from != lines[1].to)
}

@Test func theSubmitBubbleIsTheCardsSummaryThenTheChangesOrElseTheButton() throws {
    let card = try #require(UICardPayload.decode(stored))
    let bubble = UICardSummary.bubble(summary: "All set", changes: card.changes ?? [], label: "Done")
    #expect(bubble.hasPrefix("All set\n") && bubble.contains(SettingsLabels.title("liveActivity.liveDistance")))
    #expect(UICardSummary.bubble(summary: "  ", changes: [], label: "Done") == "Done")
}

// In a completed ledger the card shows its settings as text, but its screen buttons still open their screens.
@Test func aCardInACompletedLedgerStillTakesTapsForItsScreenButtons() {
    #expect(ChatViewController.takesTaps(.uiCard, pending: true, readOnly: true))
}

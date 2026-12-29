import Foundation
import LedgerDomain
import LedgerPersistence
import UIKit

// show_card cards on the real chat page over an in-memory trip, one deeplink per state (-debug-open open-ui-card:<variant>).
// The payloads are what the harness stores: compiled by Packages/Harness/src/cards/compile.ts and rendered once in QuickJS.
@MainActor enum DebugUICards {
    static let variants = ["settings", "settings-changed", "frozen", "dismissed", "read-only", "display", "form", "compact", "draft", "broken", "dependent"]

    private static let payloads: [String: String] = [
        "settings": ##"{"v":1,"head":{"icon":"battery","eyebrow":"Settings","title":"Save battery on the trip"},"program":"(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n\"use strict\";Object.defineProperty(exports, \"__esModule\", {value: true}); function Body() {\n  return (h(Fragment, null\n    , h(Section, { title: \"Footprint\",}\n      , h(Setting, { id: \"footprint.tripDefault\", note: \"Fine keeps a denser track and uses more battery\"        ,} )\n      , h(Setting, { id: \"footprint.pauseWhenStill\", note: \"Stops locating after about ten minutes in one place\"        ,} )\n      , h(Setting, { id: \"footprint.autoFine\", note: \"Switches to fine when you move fast or explore\"        ,} )\n    )\n    , h(Section, { title: \"Live Activities\" ,}\n      , h(Setting, { id: \"liveActivity.liveDistance\", note: \"Keeps the distance to your next stop on the Lock Screen\"          ,} )\n    )\n    , h(Note, null, \"For the trip: Saver, and Fine When Moving and Live Distance off. Keep Pause When Still on.\"                )\n    , h(Footer, null, h(OpenScreen, { screen: \"settings.footprint\",} ), h(Submit, { label: \"Done\", summary: () => \"Done\",} ))\n  ));\n} exports.default = Body;\nreturn exports.default;\n})","data":null,"tree":[{"id":"r/0.Body/0","type":"Section","props":{"title":"Footprint"},"children":[{"id":"r/0.Body/0/0","type":"Setting","props":{"id":"footprint.tripDefault","note":"Fine keeps a denser track and uses more battery"},"children":[]},{"id":"r/0.Body/0/1","type":"Setting","props":{"id":"footprint.pauseWhenStill","note":"Stops locating after about ten minutes in one place"},"children":[]},{"id":"r/0.Body/0/2","type":"Setting","props":{"id":"footprint.autoFine","note":"Switches to fine when you move fast or explore"},"children":[]}]},{"id":"r/0.Body/1","type":"Section","props":{"title":"Live Activities"},"children":[{"id":"r/0.Body/1/0","type":"Setting","props":{"id":"liveActivity.liveDistance","note":"Keeps the distance to your next stop on the Lock Screen"},"children":[]}]},{"id":"r/0.Body/2","type":"Note","props":{},"children":[{"id":"r/0.Body/2/0","type":"#text","props":{"text":"For the trip: Saver, and Fine When Moving and Live Distance off. Keep Pause When Still on."},"children":[]}]},{"id":"r/0.Body/3","type":"Footer","props":{},"children":[{"id":"r/0.Body/3/0","type":"OpenScreen","props":{"screen":"settings.footprint"},"children":[]},{"id":"r/0.Body/3/1","type":"Submit","props":{"label":"Done"},"children":[],"handlers":["summary"]}]}],"hooks":{"state":{},"inputs":{}},"compact":false}"##,
        "display": ##"{"v":1,"head":{"icon":"wallet","eyebrow":"Today · Jan 14","title":"Kyoto, day 3"},"program":"(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n\"use strict\";Object.defineProperty(exports, \"__esModule\", {value: true}); function Body({ data }) {\n  return (h(Fragment, null\n    , h(Stats, { items: [{ value: h(Money, { amount: data.today, currency: \"JPY\",} ), label: \"Today\" }, { value: data.expenses.length + \" paid\", label: \"Expenses\" }, { value: h(Money, { amount: data.average, currency: \"JPY\",} ), label: \"Daily average\" }],} )\n    , h(Chart, { points: data.days, highlight: data.days.length - 1,} )\n    , h(Section, null, data.expenses.map(expense => h(ExpenseRow, { key: expense.id, expense: expense,} )))\n    , h(Section, null, h(Setting, { id: \"liveActivity.showsSpend\", note: \"Shows today's spend on the Lock Screen and in the Dynamic Island\"           ,} ))\n  ));\n} exports.default = Body;\nreturn exports.default;\n})","data":{"today":"4600","average":"6120","days":[{"x":"1/12","y":8500},{"x":"1/13","y":6200},{"x":"1/14","y":4600}],"expenses":[{"id":"debug-ichiran","merchant":"Ichiran Kawaramachi","category_id":"food","occurred_at":"2027-01-14T12:40:00+09:00","local_date":"2027-01-14","total":{"amount":"2980","currency":"JPY"}},{"id":"debug-keihan","merchant":"Keihan Line","category_id":"transit","occurred_at":"2027-01-14T10:05:00+09:00","local_date":"2027-01-14","total":{"amount":"420","currency":"JPY"}},{"id":"debug-arabica","merchant":"% Arabica Higashiyama","category_id":"drinks","occurred_at":"2027-01-14T09:20:00+09:00","local_date":"2027-01-14","total":{"amount":"1200","currency":"JPY"}}]},"tree":[{"id":"r/0.Body/0","type":"Stats","props":{"items":[{"value":{"$node":{"id":"r/0.Body/0@items.0.value/0","type":"Money","props":{"amount":"4600","currency":"JPY"},"children":[]}},"label":"Today"},{"value":"3 paid","label":"Expenses"},{"value":{"$node":{"id":"r/0.Body/0@items.2.value/0","type":"Money","props":{"amount":"6120","currency":"JPY"},"children":[]}},"label":"Daily average"}]},"children":[]},{"id":"r/0.Body/1","type":"Chart","props":{"points":[{"x":"1/12","y":8500},{"x":"1/13","y":6200},{"x":"1/14","y":4600}],"highlight":2},"children":[]},{"id":"r/0.Body/2","type":"Section","props":{},"children":[{"id":"r/0.Body/2/0/k:debug-ichiran","type":"ExpenseRow","props":{"expense":{"id":"debug-ichiran","merchant":"Ichiran Kawaramachi","category_id":"food","occurred_at":"2027-01-14T12:40:00+09:00","local_date":"2027-01-14","total":{"amount":"2980","currency":"JPY"}}},"children":[]},{"id":"r/0.Body/2/0/k:debug-keihan","type":"ExpenseRow","props":{"expense":{"id":"debug-keihan","merchant":"Keihan Line","category_id":"transit","occurred_at":"2027-01-14T10:05:00+09:00","local_date":"2027-01-14","total":{"amount":"420","currency":"JPY"}}},"children":[]},{"id":"r/0.Body/2/0/k:debug-arabica","type":"ExpenseRow","props":{"expense":{"id":"debug-arabica","merchant":"% Arabica Higashiyama","category_id":"drinks","occurred_at":"2027-01-14T09:20:00+09:00","local_date":"2027-01-14","total":{"amount":"1200","currency":"JPY"}}},"children":[]}]},{"id":"r/0.Body/3","type":"Section","props":{},"children":[{"id":"r/0.Body/3/0","type":"Setting","props":{"id":"liveActivity.showsSpend","note":"Shows today's spend on the Lock Screen and in the Dynamic Island"},"children":[]}]}],"hooks":{"state":{},"inputs":{}},"compact":false}"##,
        "draft": ##"{"v":1,"head":{"icon":"wallet","eyebrow":"Today · Jan 14","title":"Kyoto, day 3"},"program":"(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n\"use strict\";Object.defineProperty(exports, \"__esModule\", {value: true}); function Body({ data }) {\n  return (h(Fragment, null\n    , h(Stats, { items: [{ value: h(Money, { amount: data.today, currency: \"JPY\",} ), label: \"Today\" }, { value: data.expenses.length + \" paid\", label: \"Expenses\" }, { value: h(Money, { amount: data.average, currency: \"JPY\",} ), label: \"Daily average\" }],} )\n    , h(Chart, { points: data.days, highlight: data.days.length - 1,} )\n    , h(Section, null, data.expenses.map(expense => h(ExpenseRow, { key: expense.id, expense: expense,} )))\n    , h(Section, null, h(Setting, { id: \"liveActivity.showsSpend\", note: \"Shows today's spend on the Lock Screen and in the Dynamic Island\"           ,} ))\n  ));\n} exports.default = Body;\nreturn exports.default;\n})","data":null,"tree":[{"id":"r/0.Body/0","type":"Stats","props":{"items":[{"value":{"$node":{"id":"r/0.Body/0@items.0.value/0","type":"Money","props":{"amount":"⁣","currency":"JPY"},"children":[]}},"label":"Today"},{"value":"⁣ paid","label":"Expenses"},{"value":{"$node":{"id":"r/0.Body/0@items.2.value/0","type":"Money","props":{"amount":"⁣","currency":"JPY"},"children":[]}},"label":"Daily average"}]},"children":[]},{"id":"r/0.Body/1","type":"Chart","props":{"points":"⁣","highlight":null},"children":[]},{"id":"r/0.Body/2","type":"Section","props":{},"children":[{"id":"r/0.Body/2/0","type":"#placeholder","props":{},"children":[]}]},{"id":"r/0.Body/3","type":"Section","props":{},"children":[{"id":"r/0.Body/3/0","type":"Setting","props":{"id":"liveActivity.showsSpend","note":"Shows today's spend on the Lock Screen and in the Dynamic Island"},"children":[]}]}],"hooks":{"state":{},"inputs":{}},"compact":false}"##,
        "form": ##"{"v":1,"head":{"icon":"suitcase","eyebrow":"Plans","title":"How should I plan it?"},"program":"(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n\"use strict\";Object.defineProperty(exports, \"__esModule\", {value: true}); function Body() {\n  const [days, setDays] = useState(3);\n  return (h(Fragment, null\n    , h(Section, { title: \"Your trip\" ,}\n      , h(Picker, { name: \"pace\", label: \"Pace\", options: [{ value: \"slow\", label: \"Slow\" }, { value: \"normal\", label: \"Normal\" }, { value: \"packed\", label: \"Packed\" }], defaultValue: \"normal\",} )\n      , h(Stepper, { name: \"days\", label: \"Days\", value: days, onChange: setDays, min: 1, max: 14, unit: \"days\",} )\n      , h(Toggle, { name: \"rain\", label: \"Plan for rain\"  ,} )\n      , h(TextField, { name: \"avoid\", label: \"Anything to avoid?\"  , placeholder: \"Long queues, early starts…\"   ,} )\n    )\n    , h(Text, { tone: \"secondary\",}, days, \" days at your pace; I'll plan the mornings first.\"         )\n    , h(Footer, null, h(Submit, { label: \"Plan it\" , summary: values => values.days + \" days, \" + values.pace + (values.rain ? \", rain plan\" : \"\"),} ))\n  ));\n} exports.default = Body;\nreturn exports.default;\n})","data":null,"tree":[{"id":"r/0.Body/0","type":"Section","props":{"title":"Your trip"},"children":[{"id":"r/0.Body/0/0","type":"Picker","props":{"name":"pace","label":"Pace","options":[{"value":"slow","label":"Slow"},{"value":"normal","label":"Normal"},{"value":"packed","label":"Packed"}],"defaultValue":"normal","value":"normal"},"children":[]},{"id":"r/0.Body/0/1","type":"Stepper","props":{"name":"days","label":"Days","value":3,"min":1,"max":14,"unit":"days"},"children":[],"handlers":["onChange"]},{"id":"r/0.Body/0/2","type":"Toggle","props":{"name":"rain","label":"Plan for rain","value":false},"children":[]},{"id":"r/0.Body/0/3","type":"TextField","props":{"name":"avoid","label":"Anything to avoid?","placeholder":"Long queues, early starts…","value":""},"children":[]}]},{"id":"r/0.Body/1","type":"Text","props":{"tone":"secondary"},"children":[{"id":"r/0.Body/1/0","type":"#text","props":{"text":"3"},"children":[]},{"id":"r/0.Body/1/1","type":"#text","props":{"text":" days at your pace; I'll plan the mornings first."},"children":[]}]},{"id":"r/0.Body/2","type":"Footer","props":{},"children":[{"id":"r/0.Body/2/0","type":"Submit","props":{"label":"Plan it"},"children":[],"handlers":["summary"]}]}],"hooks":{"state":{"r/0:Body":[3]},"inputs":{"pace":"normal","rain":false,"avoid":""}},"compact":false}"##,
        "dependent": ##"{"v":1,"head":{"icon":"live-activity","eyebrow":"Settings","title":"Today's spend on the Lock Screen"},"program":"(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n\"use strict\";Object.defineProperty(exports, \"__esModule\", {value: true}); function Body() {\n  const on = useSetting(\"liveActivity.showsDuringTrips\");\n  return (h(Fragment, null\n    , h(Section, { title: \"Live Activities\" ,}\n      , h(Setting, { id: \"liveActivity.showsDuringTrips\",} )\n      , on ? h(Setting, { id: \"liveActivity.showsSpend\", note: \"Shows today's spend on the Lock Screen\"      ,} ) : h(Note, null, \"Turn on Live Activities first; then today's spend can show there.\"          )\n    )\n  ));\n} exports.default = Body;\nreturn exports.default;\n})","data":null,"tree":[{"id":"r/0.Body/0","type":"Section","props":{"title":"Live Activities"},"children":[{"id":"r/0.Body/0/0","type":"Setting","props":{"id":"liveActivity.showsDuringTrips"},"children":[]},{"id":"r/0.Body/0/1","type":"Setting","props":{"id":"liveActivity.showsSpend","note":"Shows today's spend on the Lock Screen"},"children":[]}]}],"hooks":{"state":{},"inputs":{}},"compact":false}"##,
        "compact": ##"{"v":1,"head":{"icon":"widgets","title":"Widget settings"},"program":"(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n\"use strict\";Object.defineProperty(exports, \"__esModule\", {value: true}); function Body() { return (h(Footer, null, h(OpenScreen, { screen: \"settings.widgets\",} ))); } exports.default = Body;\nreturn exports.default;\n})","data":null,"tree":[{"id":"r/0.Body","type":"Footer","props":{},"children":[{"id":"r/0.Body/0","type":"OpenScreen","props":{"screen":"settings.widgets"},"children":[]}]}],"hooks":{"state":{},"inputs":{}},"compact":true}"##,
        "broken": ##"{"v":1,"head":{"icon":"sparkle","title":"A card that breaks"},"program":"(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n\"use strict\";Object.defineProperty(exports, \"__esModule\", {value: true}); function Body() {\n  const [n, setN] = useState(0);\n  return (h(Fragment, null, h(Text, null, \"Pressed \" , n, \" times\" ), h(Button, { label: \"Press\", onPress: () => { if (n > 0) throw new Error(\"broken on purpose\"); setN(n + 1); },} )));\n} exports.default = Body;\nreturn exports.default;\n})","data":null,"tree":[{"id":"r/0.Body/0","type":"Text","props":{},"children":[{"id":"r/0.Body/0/0","type":"#text","props":{"text":"Pressed "},"children":[]},{"id":"r/0.Body/0/1","type":"#text","props":{"text":"0"},"children":[]},{"id":"r/0.Body/0/2","type":"#text","props":{"text":" times"},"children":[]}]},{"id":"r/0.Body/1","type":"Button","props":{"label":"Press"},"children":[],"handlers":["onPress"]}],"hooks":{"state":{"r/0:Body":[0]},"inputs":{}},"compact":false}"##,
    ]

    private static func base(_ variant: String) -> String {
        switch variant {
        case "display": "display"
        case "draft", "form", "compact", "broken", "dependent": variant
        default: "settings"
        }
    }

    private static func exchange(_ base: String) -> (ask: String, intro: String) {
        switch base {
        case "display": ("Can the Live Activity show what I spent today?", "Yes, it's off right now. Here is today; turn it on below:")
        case "form": ("Plan tomorrow for me", "A few things first:")
        case "compact": ("Where do I turn off amounts on widgets?", "In widget settings:")
        case "broken": ("Show me a card", "Here:")
        case "dependent": ("Can the Live Activity show today's spend?", "It needs Live Activities on; both are here:")
        default: ("Can footprint use less battery next week in Kyoto?", "These four settings use the most battery; changing them takes effect at once:")
        }
    }

    private static func state(_ variant: String) -> ProposalState {
        switch variant {
        case "frozen": .accepted
        case "dismissed": .dismissed
        case "draft": .drafting
        default: .pending
        }
    }

    private static func payload(_ variant: String, store: LedgerStore, at date: Date) throws -> String {
        guard let json = payloads[base(variant)], var card = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw ProposalError.malformed(.debugSeed)
        }
        card["device"] = variant == "read-only" ? EntityID().description : store.actorId.description
        let at = ISO8601DateFormatter().string(from: date)
        if ["settings-changed", "frozen"].contains(variant) {
            card["changes"] = [["id": "footprint.tripDefault", "from": "fine", "to": "saver", "at": at],
                               ["id": "liveActivity.liveDistance", "from": "true", "to": "false", "at": at]]
        }
        if variant == "frozen" { card["submitted"] = ["values": [String: Any](), "summary": "Done", "at": at] }
        return String(decoding: try JSONSerialization.data(withJSONObject: card, options: [.sortedKeys]), as: UTF8.self)
    }

    static func make(_ variant: String) throws -> ChatViewController {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Kyoto Trip", currency: "JPY", startsOn: "2027-01-12", endsOn: "2027-01-16", myName: "Me")
        let conversation = try store.openConversation(ledgerId: ledger.id)
        var clock = Date().addingTimeInterval(-600)
        func add(_ role: MessageRole, _ text: String = "", kind: MessageKind = .text, payload: String? = nil, state: ProposalState? = nil) throws {
            var message = Message.draft(conversationId: conversation.id, kind: kind, payload: payload, targetLedgerId: nil)
            clock = clock.addingTimeInterval(5)
            message.id = EntityID()
            message.role = role
            message.text = text
            message.status = state == .drafting ? .streaming : .complete
            message.proposalState = state
            message.createdAt = clock
            message.updatedAt = clock
            try store.writer.write { try message.insert($0) }
        }
        let (ask, intro) = exchange(variant == "draft" ? "display" : base(variant))
        try add(.user, ask)
        try add(.assistant, intro)
        try add(.assistant, kind: .uiCard, payload: payload(variant, store: store, at: clock.addingTimeInterval(20)), state: state(variant))
        if variant == "frozen" {
            try add(.user, "Done\nFootprint · During Trips → Saver, Live Distance to Arrival → Off")
            try add(.assistant, "Done. Fine When Moving is still on; turn it off too if you want to save more.")
        }
        if variant == "dismissed" { try add(.user, "Never mind") }
        let session = ChatSession(fakeConversation: conversation, scope: .ledger(ledger), reply: "Got it.", store: store)
        return ChatViewController(session: session)
    }
}

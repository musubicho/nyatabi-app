@testable import AgentClient
import Foundation
import Testing

// Compiled by Packages/Harness/src/cards/compile.ts (compileCard) from the TSX in each comment.

// const [n, setN] = useState(data.start); <Section title={data.title}><Text>{n} nights</Text><Button label="More" onPress={() => setN(n + 1)} /></Section>
private let counter = #"""
(function (h, Fragment, useState, useMemo, useSetting) {
const exports = {};
"use strict";Object.defineProperty(exports, "__esModule", {value: true}); function Body({ data }) {
  const [n, setN] = useState(data.start);
  return (h(Section, { title: data.title,}, h(Text, null, n, " nights" ), h(Button, { label: "More", onPress: () => setN(n + 1),} )));
} exports.default = Body;
return exports.default;
})
"""#

// <TextField name="worry" /><Footer><Submit label="Done" summary={values => "worry: " + values.worry} /></Footer>
private let form = #"""
(function (h, Fragment, useState, useMemo, useSetting) {
const exports = {};
"use strict";Object.defineProperty(exports, "__esModule", {value: true}); function Body() {
  return (h(Fragment, null, h(TextField, { name: "worry", placeholder: "Anything else?" ,} ), h(Footer, null, h(Submit, { label: "Done", summary: values => "worry: " + values.worry,} ))));
} exports.default = Body;
return exports.default;
})
"""#

// <Button label="Spin" onPress={() => { for (;;) {} }} />
private let endless = #"""
(function (h, Fragment, useState, useMemo, useSetting) {
const exports = {};
"use strict";Object.defineProperty(exports, "__esModule", {value: true}); function Body() {
  return (h(Button, { label: "Spin", onPress: () => { for (;;) {} },} ));
} exports.default = Body;
return exports.default;
})
"""#

// const [open, setOpen] = useState(false); <Section><Button label="More" onPress={() => setOpen(true)} />{open && <Setting id="ai.enabled" />}</Section>
private let revealer = ##"""
(function (h, Fragment, useState, useMemo, useSetting) {
const exports = {};
"use strict";Object.defineProperty(exports, "__esModule", {value: true}); function Body() {
  const [open, setOpen] = useState(false);
  return (h(Section, null, h(Button, { label: "More", onPress: () => setOpen(true),} ), open && h(Setting, { id: "ai.enabled",} )));
} exports.default = Body;
return exports.default;
})
"""##

private func find(_ nodes: [CardSession.Node], _ type: String) -> CardSession.Node? {
    for node in nodes {
        if node.type == type { return node }
        if let inner = find(node.children, type) { return inner }
    }
    return nil
}

private func text(_ nodes: [CardSession.Node]) -> String {
    nodes.map { $0.type == "#text" ? $0.props["text"].map(describe) ?? "" : text($0.children) }.joined()
}

private func describe(_ value: AgentValue) -> String {
    switch value {
    case .string(let string): string
    case .number(let number): "\(number)"
    default: ""
    }
}

@Test func aCardRendersItsProgramWithDataIntoNodes() async throws {
    let session = CardSession(program: counter)
    let render = try await session.render(data: .object(["start": .number(2), "title": .string("Kyoto")]))
    #expect(find(render.tree, "Section")?.props["title"] == .string("Kyoto"))
    #expect(text(render.tree) == "2 nights")
    #expect(find(render.tree, "Button")?.handlers == ["onPress"])
}

@Test func aPressUpdatesTheTreeAndItsHooksRestoreTheCardInANewSession() async throws {
    let data: AgentValue = .object(["start": .number(2), "title": .string("Kyoto")])
    let session = CardSession(program: counter)
    let first = try await session.render(data: data)
    let button = try #require(find(first.tree, "Button"))
    async let one = session.dispatch(node: button.id, event: .press)
    async let two = session.dispatch(node: button.id, event: .press)
    _ = try await (one, two)
    let pressed = try await session.settings([:])
    #expect(text(pressed.tree) == "4 nights", "two taps made at once both land, one after the other")
    let reopened = try await CardSession(program: counter).render(data: data, hooks: pressed.hooks)
    #expect(text(reopened.tree) == "4 nights")
}

@Test func submitCollectsNamedInputsWithTheSummary() async throws {
    let session = CardSession(program: form)
    let render = try await session.render()
    let field = try #require(find(render.tree, "TextField"))
    _ = try await session.dispatch(node: field.id, event: .change, value: .string("rain"))
    let submitted = try await session.submit()
    #expect(submitted.values["worry"] == .string("rain") && submitted.summary == "worry: rain")
}

@Test func aHandlerThatNeverEndsIsStoppedAtTheTimeLimit() async throws {
    let session = CardSession(program: endless)
    let render = try await session.render()
    let button = try #require(find(render.tree, "Button"))
    await #expect(throws: CardSession.Failure.timeout) { _ = try await session.dispatch(node: button.id, event: .press) }
}

@Test func aProgramThatThrowsSurfacesItsError() async throws {
    let session = CardSession(program: "(function () { throw new Error('broken card'); })")
    await #expect { _ = try await session.render() } throws: { error in
        guard case CardSession.Failure.script(let message) = error else { return false }
        return message.contains("broken card")
    }
}

@Test func everyFrameMeetsTheHarnessRulesNotOnlyTheFirst() async throws {
    let session = CardSession(program: revealer)
    let first = try await session.render(scope: .home)
    let button = try #require(find(first.tree, "Button"))
    await #expect {
        _ = try await session.dispatch(node: button.id, event: .press)
    } throws: { error in
        guard case CardSession.Failure.script(let message) = error else { return false }
        return message.contains("ai.enabled")
    }
}

import AgentClient
import LedgerDomain
import UIKit

// What a card's controls do: the chat view controller fills these in for a card it runs; a read-only or settled card leaves them be.
struct UICardActions {
    var event: @MainActor (_ node: String, _ event: CardSession.Event, _ value: AgentValue?) -> Void = { _, _, _ in }
    var setting: @MainActor (_ id: String, _ value: String) -> Void = { _, _ in }
    var openScreen: @MainActor (_ screen: String) -> Void = { _ in }
    var screenTitle: @MainActor (_ screen: String) -> String? = { _ in nil }
    var openExpense: @MainActor (_ id: String) -> Void = { _ in }
    var submit: @MainActor (_ node: String) -> Void = { _ in }
}

@MainActor
protocol UICardNodeView: UIView {
    func update(_ node: CardSession.Node, _ renderer: UICardRenderer)
}

// Turns a card's tree into UIKit views. A view is kept per node id and type across renders and only updated, so a control the user
// is working (a text field being typed in, a stepper mid-press) keeps its identity and state when the card renders again.
@MainActor
final class UICardRenderer {
    struct Context {
        var interactive = false
        var drafting = false
        var hidesFooter = false
        // This device's values of the bound settings, raw as SettingsWriter stores them.
        var settings: [String: String] = [:]
        var changes: [String: UICardPayload.Change] = [:]
        var actions = UICardActions()
    }

    enum Placement { case body, footer }

    var context = Context()
    private(set) var placement = Placement.body
    private var cache: [String: UIView] = [:]
    private var used: Set<String> = []

    func render(_ nodes: [CardSession.Node], into stack: UIStackView) {
        used = []
        stack.setArranged(views(for: nodes, top: true))
        cache = cache.filter { used.contains($0.key) }
    }

    // Rows inside a section get a hairline between them; at the top level a hairline goes before every section but the first.
    func views(for nodes: [CardSession.Node], top: Bool = false, separated: Bool = false) -> [UIView] {
        var out: [UIView] = []
        for node in Self.flatten(nodes) {
            if context.hidesFooter, node.type == "Footer" { continue }
            guard let view = view(for: node) else { continue }
            if !out.isEmpty, separated || (top && node.type == "Section") {
                out.append(reuse("divider:" + node.id) { ChatCardParts.divider(inset: 0) })
            }
            out.append(view)
        }
        return out
    }

    func inFooter<T>(_ body: () -> T) -> T {
        placement = .footer
        defer { placement = .body }
        return body()
    }

    func reuse<View: UIView>(_ key: String, _ make: () -> View) -> View {
        used.insert(key)
        if let view = cache[key] as? View { return view }
        let view = make()
        cache[key] = view
        return view
    }

    static func flatten(_ nodes: [CardSession.Node]) -> [CardSession.Node] {
        nodes.flatMap { $0.type == "#fragment" ? flatten($0.children) : [$0] }
    }

    static func find(_ type: String, in nodes: [CardSession.Node]) -> [CardSession.Node] {
        nodes.flatMap { $0.type == type ? [$0] : find(type, in: $0.children) }
    }

    private func view(for node: CardSession.Node) -> UIView? {
        let key = node.id + "|" + node.type
        let view: any UICardNodeView
        switch node.type {
        case "Section": view = reuse(key) { UICardSectionView() }
        case "Row": view = reuse(key) { UICardRowView() }
        case "Text", "#text", "Money": view = reuse(key) { UICardTextView() }
        case "Note": view = reuse(key) { UICardNoteView() }
        case "Button": view = reuse(key) { UICardButtonView() }
        case "OpenScreen": view = reuse(key) { UICardOpenScreenView() }
        case "Submit": view = reuse(key) { UICardSubmitView() }
        case "Footer": view = reuse(key) { UICardFooterView() }
        case "Stats": view = reuse(key) { UICardStatsView() }
        case "ExpenseRow": view = reuse(key) { UICardExpenseView() }
        case "Chart": view = reuse(key) { UICardChartView() }
        case "#placeholder": view = reuse(key) { UICardSkeletonView() }
        case "Setting", "Toggle", "Picker", "Stepper", "TextField", "DatePicker": view = input(node, key)
        default: return nil
        }
        view.update(node, self)
        return view
    }

    // Live controls on the device that runs the card; elsewhere (read-only, settled, drafting) the values as text.
    private func input(_ node: CardSession.Node, _ key: String) -> any UICardNodeView {
        guard context.interactive else { return reuse(key) { UICardValueRow() } }
        return node.type == "Setting" ? reuse(key) { UICardSettingView() } : reuse(key) { UICardInputView() }
    }
}

// Text from a card: its text nodes and amounts run together, and anything a draft could not read yet drawn as a grey bar.
@MainActor
enum UICardText {
    // A card switch is on in the app's accent (朱), as the approved card draws it, not the system green.
    static func toggle() -> UISwitch {
        let toggle = UISwitch()
        toggle.onTintColor = .accent
        return toggle
    }

    static let mark = "\u{2063}"

    static func string(_ value: AgentValue?) -> String? {
        switch value {
        case .string(let text): text.contains(mark) ? nil : text
        case .number(let number): number.formatted()
        case .bool(let flag): flag ? String(localized: "On") : String(localized: "Off")
        default: nil
        }
    }

    static func number(_ style: UIFont.TextStyle, weight: UIFont.Weight = .semibold, rounded: Bool = true) -> UIFont {
        let size = UIFont.appPreferredFont(forTextStyle: style).pointSize
        var font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        if rounded, let descriptor = font.fontDescriptor.withDesign(.rounded) { font = UIFont(descriptor: descriptor, size: size) }
        return font
    }

    static func money(_ node: CardSession.Node) -> String { money(node.props["amount"]?.string, node.props["currency"]?.string) }

    static func money(_ amount: String?, _ currency: String?) -> String {
        let amount = amount ?? "", currency = currency ?? ""
        return Money(parsing: amount, currency: currency)?.formatted ?? "\(amount) \(currency)"
    }

    static func skeleton(_ font: UIFont) -> NSAttributedString {
        NSAttributedString(string: String(repeating: "\u{2007}", count: 6), attributes: [.font: font, .backgroundColor: UIColor.tertiarySystemFill])
    }

    static func attributed(_ nodes: [CardSession.Node], font: UIFont, color: UIColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for node in UICardRenderer.flatten(nodes) {
            switch node.type {
            case "#text":
                if let text = string(node.props["text"]) { out.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])) }
                else { out.append(skeleton(font)) }
            case "Money" where (node.props["amount"]?.string ?? "").contains(mark):
                out.append(skeleton(font))
            case "Money":
                let digits = UIFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .medium)
                out.append(NSAttributedString(string: money(node), attributes: [.font: digits, .foregroundColor: color]))
            case "#placeholder": out.append(skeleton(font))
            default: break
            }
        }
        return out
    }

    // A prop that holds text, a number or one element (<Money />).
    static func content(_ value: AgentValue?, font: UIFont, color: UIColor) -> NSAttributedString? {
        if let node = value?["$node"], let element = try? node.decode(CardSession.Node.self) {
            return attributed([element], font: font, color: color)
        }
        if case .string(let text) = value, text.contains(mark) { return skeleton(font) }
        return string(value).map { NSAttributedString(string: $0, attributes: [.font: font, .foregroundColor: color]) }
    }
}

extension UIStackView {
    // Puts these views in order, moving only what changed, so views that stay keep their place and state.
    func setArranged(_ views: [UIView]) {
        guard arrangedSubviews != views else { return }
        let keep = Set(views.map(ObjectIdentifier.init))
        for view in arrangedSubviews where !keep.contains(ObjectIdentifier(view)) { view.removeFromSuperview() }
        for (index, view) in views.enumerated() where arrangedSubviews.firstIndex(of: view) != index { insertArrangedSubview(view, at: index) }
    }
}

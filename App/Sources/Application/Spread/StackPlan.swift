import LedgerDomain

enum SpreadRole: Equatable {
    case home
    case ledger(EntityID)
    case chat(EntityID)
    case page
    case rightPage
    case cover
    case filler
}

struct SpreadGroup<Page> {
    enum Kind: Equatable {
        case home
        case ledger(EntityID)
        case cover
    }

    var kind: Kind
    var left: [Page]
    var right: [Page]
}

extension SpreadGroup: Equatable where Page: Equatable {}

enum StackPlan {
    static func split<Page>(_ stack: [Page], role: (Page) -> SpreadRole) -> [SpreadGroup<Page>] {
        var groups: [SpreadGroup<Page>] = []
        var onRight = false
        for page in stack {
            switch role(page) {
            case .home:
                groups.append(SpreadGroup(kind: .home, left: [page], right: []))
                onRight = true
            case .ledger(let id):
                groups.append(SpreadGroup(kind: .ledger(id), left: [page], right: []))
                onRight = false
            case .cover:
                groups.append(SpreadGroup(kind: .cover, left: [page], right: []))
                onRight = false
            case .chat(let id) where groups.last?.kind == .ledger(id):
                groups[groups.count - 1].right.append(page)
                onRight = true
            case .chat(let id):
                groups.append(SpreadGroup(kind: .ledger(id), left: [], right: [page]))
                onRight = true
            case .rightPage where groups.last.map(isLedger) ?? false:
                groups[groups.count - 1].right.append(page)
                onRight = true
            case .filler:
                continue
            default:
                guard !groups.isEmpty else {
                    groups.append(SpreadGroup(kind: .cover, left: [page], right: []))
                    continue
                }
                if onRight { groups[groups.count - 1].right.append(page) } else { groups[groups.count - 1].left.append(page) }
            }
        }
        return groups
    }

    static func flatten<Page>(_ groups: [SpreadGroup<Page>], role: (Page) -> SpreadRole) -> [Page] {
        groups.flatMap { $0.left + $0.right }.filter { role($0) != .filler }
    }

    private static func isLedger<Page>(_ group: SpreadGroup<Page>) -> Bool {
        if case .ledger = group.kind { return true }
        return false
    }
}

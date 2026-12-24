import Foundation

struct PhotoPanelSelection: Equatable {
    let limit: Int
    private(set) var ids: [String] = []

    init(limit: Int) {
        self.limit = max(0, limit)
    }

    var isFull: Bool { ids.count >= limit }
    var remaining: Int { max(0, limit - ids.count) }

    func order(of id: String) -> Int? {
        ids.firstIndex(of: id).map { $0 + 1 }
    }

    @discardableResult
    mutating func toggle(_ id: String) -> Bool {
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
            return true
        }
        guard !isFull else { return false }
        ids.append(id)
        return true
    }

    mutating func retain(_ existing: Set<String>) {
        ids.removeAll { !existing.contains($0) }
    }
}

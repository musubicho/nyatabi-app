import Foundation
import Synchronization

public struct EntityID: Hashable, Comparable, Sendable, Codable, LosslessStringConvertible {
    public static let epochMs: Int64 = 1_790_553_600_000
    static let randomBits: Int64 = 22

    public let rawValue: Int64

    public init(rawValue: Int64) {
        self.rawValue = rawValue
    }

    public init() {
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
        let random = UInt64.random(in: 0..<(1 << UInt64(Self.randomBits)))
        self = shared.withLock { $0.next(nowMs: nowMs, random: random) }
    }

    public init?(_ description: String) {
        guard !description.isEmpty, description.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int64(description) else { return nil }
        rawValue = value
    }

    public var description: String { String(rawValue) }

    public static func advance(beyond id: EntityID) {
        shared.withLock { $0.advance(beyond: id.rawValue) }
    }

    // Keeps the base's timestamp bits so derived ids stay time-ordered; distinct slots never collide with each other or with the base.
    public static func derived(from base: EntityID, slot: Int) -> EntityID {
        let mask: Int64 = (1 << randomBits) - 1
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in base.description.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let step = 1 + (Int64(hash & UInt64(mask)) + Int64(slot)) % mask
        return EntityID(rawValue: (base.rawValue & ~mask) | ((base.rawValue &+ step) & mask))
    }

    public var timestamp: Date {
        Date(timeIntervalSince1970: Double((rawValue >> Self.randomBits) + Self.epochMs) / 1000)
    }

    public static func < (lhs: EntityID, rhs: EntityID) -> Bool { lhs.rawValue < rhs.rawValue }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self), let id = EntityID(text) {
            self = id
        } else if let value = try? container.decode(Int64.self), value >= 0 {
            rawValue = value
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a non-negative decimal entity id")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

struct EntityIDGenerator {
    private var last: Int64 = 0

    mutating func advance(beyond value: Int64) {
        last = max(last, value)
    }

    mutating func next(nowMs: Int64, random: UInt64) -> EntityID {
        let elapsed = max(0, nowMs - EntityID.epochMs)
        let candidate = elapsed << EntityID.randomBits | Int64(random & ((1 << UInt64(EntityID.randomBits)) - 1))
        last = max(candidate, last + 1)
        return EntityID(rawValue: last)
    }
}

private let shared = Mutex(EntityIDGenerator())

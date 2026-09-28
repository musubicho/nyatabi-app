import Foundation
import LedgerDomain

public struct HLC: Hashable, Sendable, Comparable {
    public var physicalMs: Int64
    public var counter: Int
    public var deviceId: EntityID

    public init(physicalMs: Int64, counter: Int, deviceId: EntityID) {
        self.physicalMs = physicalMs
        self.counter = counter
        self.deviceId = deviceId
    }

    public init?(_ id: String) {
        let parts = id.split(separator: "-", maxSplits: 2)
        guard parts.count == 3, parts[0].count == 13, parts[1].count == 4,
              let physicalMs = Int64(parts[0]), let counter = Int(parts[1], radix: 16),
              let deviceId = EntityID(String(parts[2])) else { return nil }
        self.init(physicalMs: physicalMs, counter: counter, deviceId: deviceId)
    }

    public var id: String {
        String(format: "%013lld-%04x-", physicalMs, counter) + deviceId.description
    }

    public static func < (lhs: HLC, rhs: HLC) -> Bool { lhs.id < rhs.id }
}

public struct HybridClock: Hashable, Sendable {
    public var physicalMs: Int64
    public var counter: Int

    public init(physicalMs: Int64 = 0, counter: Int = 0) {
        self.physicalMs = physicalMs
        self.counter = counter
    }

    public mutating func tick(now: Date, device: EntityID) -> HLC {
        let wall = Self.milliseconds(now)
        if wall > physicalMs {
            physicalMs = wall
            counter = 0
        } else {
            counter += 1
        }
        carry()
        return HLC(physicalMs: physicalMs, counter: counter, deviceId: device)
    }

    public mutating func observe(_ remote: HLC, now: Date) {
        let physical = max(Self.milliseconds(now), physicalMs, remote.physicalMs)
        switch (physical == physicalMs, physical == remote.physicalMs) {
        case (true, true): counter = max(counter, remote.counter) + 1
        case (true, false): counter += 1
        case (false, true): counter = remote.counter + 1
        case (false, false): counter = 0
        }
        physicalMs = physical
        carry()
    }

    private mutating func carry() {
        guard counter > 0xFFFF else { return }
        physicalMs += 1
        counter = 0
    }

    private static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) }
}

import Foundation

// A preview and its motion component are one eviction unit. Manual downloads
// never enter this list. The viewer debounces page changes before fetching.
enum PhotoRecovery {
    static let budget: Int64 = 200 * 1024 * 1024
    static let maximumAutomaticSize: Int64 = 80 * 1024 * 1024
    enum Source: String {
        case telegram = "Telegram"
        case cache = "Cache Telegram"
        case device = "Perangkat"
        case cloud = "iCloud"
    }

    static func source(backedUp: Bool, cached: Bool) -> Source {
        if cached { return .cache }
        return backedUp ? .telegram : .device
    }

    static func valid(_ parts: [(index: Int, size: Int64, id: String)], expected: Int64) -> Bool {
        guard !parts.isEmpty, expected >= 0 else { return false }
        var remaining = expected
        for (i, part) in parts.enumerated() {
            guard part.index == i, !part.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  part.size >= 0, part.size <= 20 * 1024 * 1024 else { return false }
            if expected > 0 {
                guard part.size > 0, part.size <= remaining else { return false }
                remaining -= part.size
            }
        }
        return remaining == 0
    }

    static func evictions(_ entries: [(id: UUID, size: Int64, used: Date)],
                          protected: Set<UUID>, limit: Int64 = budget) -> [UUID] {
        var remaining = limit
        var victims = [UUID]()
        for entry in entries where protected.contains(entry.id) {
            remaining -= entry.size
        }
        for entry in entries.sorted(by: { $0.used > $1.used }) where !protected.contains(entry.id) {
            if entry.size > remaining { victims.append(entry.id) }
            else { remaining -= entry.size }
        }
        return victims
    }

    static func isFinal(degraded: Bool, cancelled: Bool, failed: Bool) -> Bool {
        cancelled || failed || !degraded
    }
}

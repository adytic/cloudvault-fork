import Foundation

enum TransferMetrics {
    static let startupSeconds = 0.75
    static let cruisingSeconds = 5.0

    static func canStart(waiting: Bool, ready: Bool, ahead: Double, remaining: Double) -> Bool {
        waiting && ready && remaining.isFinite && remaining > 0 && ahead.isFinite &&
            ahead >= min(startupSeconds, remaining)
    }

    // Only playable ranges touching the current position count after a seek.
    static func buffered(at time: Double, duration: Double, ranges: [(Double, Double)]) -> Double {
        guard time.isFinite, time >= 0, duration.isFinite, duration > time else { return 0 }
        var end = time
        for (start, stop) in ranges.sorted(by: { $0.0 < $1.0 }) {
            guard start.isFinite, stop.isFinite, start <= end + 0.05, stop > end else { continue }
            end = stop
        }
        return min(duration, end) - time
    }

    static func percent(done: Int, total: Int, partial: Double) -> Int {
        guard total > 0 else { return 0 }
        if done == total { return 100 }
        let fraction = (Double(done) + (partial.isFinite ? partial : 0)) / Double(total)
        return Int(min(99, max(0, (100 * fraction).rounded(.down))))
    }
}

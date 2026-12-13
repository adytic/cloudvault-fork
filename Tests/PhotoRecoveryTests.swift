import Foundation

@main
struct PhotoRecoveryTests {
    static func main() {
        precondition(PhotoRecovery.source(backedUp: true, cached: false) == .telegram)
        precondition(PhotoRecovery.source(backedUp: true, cached: true) == .cache)
        precondition(PhotoRecovery.source(backedUp: false, cached: false) == .device)
        precondition(PhotoRecovery.valid([(0, 15, "a"), (1, 5, "b")], expected: 20))
        precondition(!PhotoRecovery.valid([], expected: 20))
        precondition(!PhotoRecovery.valid([(0, 15, "a"), (0, 5, "b")], expected: 20))
        precondition(!PhotoRecovery.valid([(0, 15, "a"), (2, 5, "b")], expected: 20))
        precondition(!PhotoRecovery.valid([(0, 15, "a")], expected: 20))
        precondition(!PhotoRecovery.valid([(0, 15, "")], expected: 15))
        precondition(!PhotoRecovery.isFinal(degraded: true, cancelled: false, failed: false))
        precondition(PhotoRecovery.isFinal(degraded: true, cancelled: true, failed: false))
        precondition(PhotoRecovery.isFinal(degraded: false, cancelled: false, failed: false))
        let a = UUID(), b = UUID(), c = UUID()
        let entries: [(UUID, Int64, Date)] = [(a, 5, .distantPast), (b, 6, .now), (c, 4, .distantFuture)]
        precondition(PhotoRecovery.evictions(entries, protected: [], limit: 10) == [a])
        precondition(PhotoRecovery.evictions(entries, protected: [a], limit: 10) == [b])
        print("Photo recovery, manifest integrity, callback and cache checks passed")
    }
}

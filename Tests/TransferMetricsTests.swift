import Foundation

@main
struct TransferMetricsTests {
    static func main() {
        precondition(TransferMetrics.percent(done: 2, total: 5, partial: 0.5) == 50)
        precondition(TransferMetrics.percent(done: 0, total: 1, partial: 1) == 99)
        precondition(TransferMetrics.percent(done: 5, total: 5, partial: 0) == 100)
        precondition(TransferMetrics.percent(done: 0, total: 0, partial: 0) == 0)
        precondition(!TransferMetrics.canStart(waiting: false, ready: true, ahead: 8, remaining: 10))
        precondition(!TransferMetrics.canStart(waiting: true, ready: false, ahead: 8, remaining: 10))
        precondition(!TransferMetrics.canStart(waiting: true, ready: true, ahead: 0.5, remaining: 10))
        precondition(TransferMetrics.canStart(waiting: true, ready: true, ahead: 0.75, remaining: 10))
        precondition(TransferMetrics.canStart(waiting: true, ready: true, ahead: 0.3, remaining: 0.3))
        precondition(!TransferMetrics.canStart(waiting: true, ready: true, ahead: 0, remaining: 0))
        let ranges: [(Double, Double)] = [(22, 50), (0, 5), (4, 10)]
        precondition(TransferMetrics.buffered(at: 2, duration: 40, ranges: ranges) == 8)
        precondition(TransferMetrics.buffered(at: 12, duration: 40, ranges: ranges) == 0)
        precondition(TransferMetrics.buffered(at: 31, duration: 40, ranges: ranges) == 9)
        precondition(TransferMetrics.buffered(at: .nan, duration: 40, ranges: ranges) == 0)
    }
}

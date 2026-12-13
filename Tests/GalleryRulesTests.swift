import Foundation
import CoreGraphics

@main
struct GalleryRulesTests {
    static func main() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for (seconds, days) in [(0, 30), (86400, 29), (2591999, 1), (2592000, 0), (2592001, 0)] {
            precondition(TrashPolicy.remaining(start, now: start.addingTimeInterval(Double(seconds))) == days)
        }
        for columns in 2...6 {
            let shapes: [(Int, Int)] = (0..<5000).map { i in
                if i % 17 == 0 { return (2, 3) }
                if i % 9 == 0 { return (2, 2) }
                return (1, 1)
            }
            let layout = PackedGrid(columns: columns, spans: shapes)
            precondition(layout.cells.count == shapes.count)
            var occupied = Set<Int>()
            for (index, cell) in layout.cells.enumerated() {
                precondition(cell.x + cell.width <= columns && cell.y + cell.height <= layout.rows)
                precondition((cell.width, cell.height) == shapes[index])
                if index < 150 {
                    for p in 0..<(cell.y * columns + cell.x) where p % columns + cell.width <= columns {
                        var blocked = false
                        for y in 0..<cell.height {
                            for x in 0..<cell.width where occupied.contains(p + y * columns + x) { blocked = true }
                        }
                        precondition(blocked)
                    }
                }
                for y in cell.y..<(cell.y + cell.height) {
                    for x in cell.x..<(cell.x + cell.width) {
                        precondition(occupied.insert(y * columns + x).inserted)
                    }
                }
            }
        }
        // The top of the library shows a count, scrolling reveals dates.
        precondition(GalleryWindow.rows(width: 399, height: 400, offset: -50, columns: 4, spacing: 1) == .start)
        let range = GalleryWindow.rows(width: 399, height: 400, offset: 100, columns: 4, spacing: 1)
        precondition(range == GalleryWindow(first: 1, last: 4))
        var timeline = GalleryDates()
        let end = start.addingTimeInterval(86400)
        timeline.record(end, row: 0, height: 3)
        timeline.record(start, row: 2)
        timeline.record(start.addingTimeInterval(-86400), row: 5)
        precondition(timeline.span(in: .start) == nil)
        precondition(timeline.span(in: range) == (start...end))
        precondition(timeline.span(in: GalleryWindow(first: 6, last: 20)) == nil)
        let pins = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 10), CGPoint(x: 70, y: 0),
                    CGPoint(x: 70, y: 0), CGPoint(x: 0, y: 80)]
        precondition(PinGrouping.groups(points: pins) == [[0,1], [2,3], [4]])
        precondition(PinGrouping.groups(points: []).isEmpty)
        print("Grid, retention, visible dates and pin grouping tests passed")
    }
}

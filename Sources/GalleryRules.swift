import Foundation

enum TrashPolicy {
    static let lifetime: TimeInterval = 30 * 86400

    static func remaining(_ date: Date, now: Date = Date()) -> Int {
        max(0, min(30, Int(ceil((lifetime - now.timeIntervalSince(date)) / 86400))))
    }
}

// Each footprint has a monotonic cursor. An occupied cell never becomes free.
struct PackedGrid {
    struct Cell: Equatable {
        let x: Int, y: Int, width: Int, height: Int
    }
    private(set) var cells: [Cell] = []
    private(set) var rows = 0

    init(columns: Int, spans: [(colSpan: Int, rowSpan: Int)]) {
        precondition((2...6).contains(columns))
        var masks: [Int] = []
        var cursors = [Int: Int]()
        cells.reserveCapacity(spans.count)
        for span in spans {
            let w = min(columns, span.colSpan)
            let h = span.rowSpan
            let key = h * columns + w
            var pos = cursors[key, default: 0]
            while true {
                let x = pos % columns, y = pos / columns
                if x + w > columns { pos += columns - x; continue }
                let mask = ((1 << w) - 1) << x
                while masks.count < y + h { masks.append(0) }
                if (y..<(y + h)).allSatisfy({ masks[$0] & mask == 0 }) {
                    for row in y..<(y + h) { masks[row] |= mask }
                    cells.append(Cell(x: x, y: y, width: w, height: h))
                    rows = max(rows, y + h)
                    cursors[key] = pos + 1
                    break
                }
                pos += 1
            }
        }
    }
}

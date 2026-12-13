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

// Calculate a new subtitle only at row boundaries, not once per scroll pixel.
struct GalleryWindow: Equatable {
    let first: Int
    let last: Int
    static let start = GalleryWindow(first: 0, last: 0)

    static func rows(width: CGFloat, height: CGFloat, offset: CGFloat,
                     columns: Int, spacing: CGFloat) -> GalleryWindow {
        guard width > 0, height > 0, columns > 0, offset.isFinite,
              width.isFinite, height.isFinite else { return .start }
        let step = max(1, (width + spacing) / CGFloat(columns))
        guard offset > step * 0.35 else { return .start }
        let first = max(0, Int(floor((offset + step * 0.15) / step)))
        let last = max(first, Int(ceil((offset + height - step * 0.15) / step)) - 1)
        return GalleryWindow(first: first, last: last)
    }
}

// Both layouts use an index of visible days per row, including tall mosaic cells.
struct GalleryDates {
    private var rows: [ClosedRange<Date>?] = []

    mutating func record(_ date: Date, row: Int, height: Int = 1) {
        for index in row..<(row + height) {
            while rows.count <= index { rows.append(nil) }
            if let span = rows[index] {
                rows[index] = min(span.lowerBound, date)...max(span.upperBound, date)
            } else {
                rows[index] = date...date
            }
        }
    }

    func span(in window: GalleryWindow) -> ClosedRange<Date>? {
        guard window != .start, window.first >= 0, window.first < rows.count else { return nil }
        let visible = rows[window.first...min(window.last, rows.count - 1)].compactMap { $0 }
        guard let oldest = visible.map(\.lowerBound).min(),
              let newest = visible.map(\.upperBound).max() else { return nil }
        return oldest...newest
    }
}

// Keep one stable anchor per overlapping group. Adjacent groups never chain
// into a single pin across an entire city.
enum PinGrouping {
    static func groups(points: [CGPoint], separation: CGFloat = 62) -> [[Int]] {
        var anchors: [CGPoint] = []
        var groups: [[Int]] = []
        for (index, point) in points.enumerated() {
            if let target = anchors.indices.first(where: {
                abs(anchors[$0].x - point.x) < separation && abs(anchors[$0].y - point.y) < separation
            }) {
                groups[target].append(index)
            } else {
                anchors.append(point)
                groups.append([index])
            }
        }
        return groups
    }
}

import CoreVideo
import Foundation

/// The screen with one brightness for every 4 by 4 pixels, to tell which apps' windows look different from a moment ago: an app that is
/// animating anything reports most of its window as redrawn at every frame, and nearly all of it is the same as before.
struct Sketch: Sendable {
    let columns: Int
    let cells: [UInt8]
    init(columns: Int, cells: [UInt8]) { self.columns = columns; self.cells = cells }

    init(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let columns = CVPixelBufferGetWidth(buffer) / 4, rows = CVPixelBufferGetHeight(buffer) / 4, stride = CVPixelBufferGetBytesPerRow(buffer) * 4
        self.columns = columns
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { cells = []; return }
        cells = Array(unsafeUninitializedCapacity: columns * rows) { cells, count in
            for row in 0..<rows {
                let line = base + row * stride + 1
                for column in 0..<columns { cells[row * columns + column] = line[column * 16] }
            }
            count = columns * rows
        }
    }

    /// Whose window is on show in each cell: a place in `pids` counted from one, and zero where there is none.
    struct Ground: Sendable {
        let pids: [pid_t]
        let cells: [UInt8]
        init(_ windows: [WindowKey], display: CGRect, over sketch: Sketch) {
            let columns = sketch.columns, rows = columns > 0 ? sketch.cells.count / columns : 0
            var pids = [pid_t](), cells = [UInt8](repeating: 0, count: columns * rows)
            for window in windows.reversed() where window.solid && pids.count < 250 {
                let area = window.bounds.intersection(display)
                guard !area.isEmpty else { continue }
                if !pids.contains(window.pid) { pids.append(window.pid) }
                let mark = UInt8((pids.firstIndex(of: window.pid) ?? 0) + 1)
                let across = Self.span(area.minX - display.minX, area.maxX - display.minX, of: display.width, cells: columns)
                for row in Self.span(area.minY - display.minY, area.maxY - display.minY, of: display.height, cells: rows) {
                    for column in across { cells[row * columns + column] = mark }
                }
            }
            self.pids = pids; self.cells = cells
        }
        static func span(_ from: Double, _ to: Double, of whole: Double, cells: Int) -> Range<Int> {
            let start = min(cells, max(0, Int(from / whole * Double(cells))))
            return start..<max(start, min(cells, Int((to / whole * Double(cells)).rounded(.up))))
        }
    }

    /// How many cells of one place on the display look different in another sketch, and what share of that place they are.
    func difference(to other: Sketch, in place: CGRect, of display: CGRect) -> (cells: Int, share: Double)? {
        guard columns > 0, columns == other.columns, cells.count == other.cells.count, !display.isEmpty else { return nil }
        let rows = cells.count / columns, across = Ground.span(place.minX - display.minX, place.maxX - display.minX, of: display.width, cells: columns)
        let down = Ground.span(place.minY - display.minY, place.maxY - display.minY, of: display.height, cells: rows)
        guard !across.isEmpty, !down.isEmpty else { return nil }
        var different = 0
        for row in down.map({ $0 * columns }) {
            for column in across where abs(Int(cells[row + column]) - Int(other.cells[row + column])) > 12 { different += 1 }
        }
        return (different, Double(different) / Double(across.count * down.count))
    }

    /// The apps whose windows look different by more than `few` cells. Left alone, a blinking caret or a small spinner is the same window and
    /// a change the size of a checkbox is not. Nil when the two cannot be compared.
    func changed(to other: Sketch, on ground: Ground, few: Int = 8) -> Set<pid_t>? {
        guard !cells.isEmpty, columns == other.columns, cells.count == other.cells.count, cells.count == ground.cells.count else { return nil }
        var different = [Int](repeating: 0, count: 256)
        for index in cells.indices where abs(Int(cells[index]) - Int(other.cells[index])) > 12 { different[Int(ground.cells[index])] += 1 }
        return Set(ground.pids.indices.filter { different[$0 + 1] > few }.map { ground.pids[$0] })
    }
}

/// One app's window followed from frame to frame, for a screen where something else is moving and how much was redrawn says nothing about it.
struct Watch: Sendable {
    let pid: pid_t, ground: Sketch.Ground
    private let first: Sketch
    private var last: Sketch
    private var changed: Double?
    init(_ pid: pid_t, on ground: Sketch.Ground, from before: Sketch) { self.pid = pid; self.ground = ground; first = before; last = before }

    /// When the window last looked different, by the frames seen so far. A change that covers next to nothing of the screen is not one.
    mutating func see(_ next: Sketch, at time: Double) -> Double? {
        if last.changed(to: next, on: ground, few: next.cells.count / 1000)?.contains(pid) ?? true { changed = time }
        last = next
        return changed
    }
    /// The window came to look different from how it began and has then stood still for `calm` seconds. A button that only lit up while it was
    /// pressed is back to how it was, and says no.
    func settled(at now: Double, for calm: Double) -> Bool {
        guard let changed, now - changed >= calm else { return false }
        return first.changed(to: last, on: ground, few: last.cells.count / 1000)?.contains(pid) ?? false
    }
}

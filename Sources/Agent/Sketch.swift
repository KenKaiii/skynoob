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

/// How much two pictures of one place show the same thing: 1 is the same, and about 0 is nothing in common. Judged by how the brightness steps
/// from cell to cell along each row, up or down alike: a button that lights up under the pointer is still that button, and other writing on the
/// same lines is not the same writing.
struct Likeness {
    private var both = 0.0, mine = 0.0, theirs = 0.0, marked = 0, apart = 0, all = 0
    /// Next to nothing is drawn there, in either picture.
    var bare: Bool { marked < 6 }

    mutating func add(_ now: (UInt8, UInt8), _ then: (UInt8, UInt8)) {
        let a = Double(now.0) - Double(now.1), b = Double(then.0) - Double(then.1)
        both += a * b; mine += a * a; theirs += b * b; all += 1
        if max(abs(a), abs(b)) > 12 { marked += 1 }
        if abs(Int(now.0) - Int(then.0)) > 12 { apart += 1 }
    }
    var value: Double {
        // Bare ground has only its brightness to go by.
        if bare { return all > 0 ? 1 - Double(apart) / Double(all) : 1 }
        return mine * theirs > 0 ? abs(both) / (mine * theirs).squareRoot() : 0
    }
}

/// The picture a drawing was made from, to tell whether what it was drawn on is still there.
struct Footing: Sendable {
    /// Where a drawing was made and in what window, how far that window has moved since and its page has scrolled, and where the window is now.
    struct Spot { let place: CGRect, home: CGRect, moved: CGPoint, drift: CGFloat, window: CGRect }
    struct Glance {
        /// How much the place looks as it did, and the share of what is round it that does.
        let likeness: Double, around: Double
        /// The cells of the place as they are, and when the picture of them was taken.
        let now: [UInt8], at: Double
        /// Looks for the place further up or down in its window: how far down it has gone.
        var find: () -> CGFloat? = { nil }
    }
    let sketch: Sketch, display: CGRect
    private struct Cells { let across: Range<Int>, down: Range<Int> }
    /// The place itself, and with what is round it.
    private struct Area { let own: Cells, wide: Cells }

    private func cells(_ place: CGRect) -> Cells? {
        let area = place.intersection(display)
        guard !area.isEmpty, sketch.columns > 0 else { return nil }
        let across = Sketch.Ground.span(area.minX - display.minX, area.maxX - display.minX, of: display.width, cells: sketch.columns)
        let down = Sketch.Ground.span(area.minY - display.minY, area.maxY - display.minY, of: display.height, cells: sketch.cells.count / sketch.columns)
        return across.count > 1 && !down.isEmpty ? Cells(across: across, down: down) : nil
    }

    func glance(at frame: CVPixelBuffer, taken: Double, of spot: Spot) -> Glance? {
        guard sketch.columns == CVPixelBufferGetWidth(frame) / 4, let own = cells(spot.place),
              let wide = cells(spot.place.insetBy(dx: -240, dy: -48).intersection(spot.home)) else { return nil }
        let area = Area(own: own, wide: wide), scale = Double(CVPixelBufferGetWidth(frame)) / display.width, x = Int((spot.moved.x * scale).rounded())
        let y = Int(((spot.moved.y + spot.drift) * scale).rounded()), start = Int((spot.moved.y * scale).rounded())
        let inside = spot.window.intersection(display).offsetBy(dx: -display.minX, dy: -display.minY).applying(CGAffineTransform(scaleX: scale, y: scale))
        // A window that has gone to another display has no place in this picture.
        guard inside.width >= 1, inside.height >= 1 else { return nil }
        return Self.read(frame) { pixels in
            // A window that moved, or a page, seldom lands on whole pixels of the smaller picture.
            let near = spot.moved == .zero && spot.drift == 0 ? [0] : [0, -1, 1]
            let fixed = spot.drift == 0 ? [] : fixed(pixels, wide, x: x, y: start)
            let tries = near.flatMap { dy in near.compactMap { compare(pixels, area, x: x + $0, y: y + dy, inside: inside, fixed: fixed) } }
            guard let best = tries.max(by: { $0.own.value < $1.own.value }) else { return nil }
            // The page is where it was, so a place further on is not this one, however alike.
            let astray = spot.drift != 0 && home(pixels, area, x: x, y: start, inside: inside)
            var glance = Glance(likeness: best.own.value, around: astray ? 0 : best.around, now: pixels.cells(own.across, own.down, x: x, y: y), at: taken)
            glance.find = { Self.read(frame) { search($0, area, x: x, from: start, inside: inside) }.map { CGFloat($0 - start) / scale } }
            return glance
        }
    }

    private struct Pixels {
        let base: UnsafePointer<UInt8>, stride: Int, width: Int, height: Int
        func cell(_ column: Int, _ row: Int, x: Int, y: Int) -> UInt8 { base[(row * 4 + y) * stride + (column * 4 + x) * 4 + 1] }
        func cells(_ across: Range<Int>, _ down: Range<Int>, x: Int, y: Int) -> [UInt8] {
            down.flatMap { row in
                across.map { (0..<width).contains($0 * 4 + x) && (0..<height).contains(row * 4 + y) ? cell($0, row, x: x, y: y) : 0 }
            }
        }
    }
    private static func read<T>(_ frame: CVPixelBuffer, _ body: (Pixels) -> T?) -> T? {
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(frame)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return body(Pixels(base: base, stride: CVPixelBufferGetBytesPerRow(frame), width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame)))
    }

    /// Whether the place and what is round it are where they were.
    private func home(_ pixels: Pixels, _ area: Area, x: Int, y: Int, inside: CGRect) -> Bool {
        (-1...1).contains { dy in
            (-1...1).contains { dx in
                guard let seen = compare(pixels, area, x: x + dx, y: y + dy, inside: inside, fixed: []) else { return false }
                return seen.own.value >= Hold.sure && seen.around >= Hold.known
            }
        }
    }

    /// The columns that look just as they did where they were: a side bar the page scrolls beside, or the buttons of a list that has gone by a
    /// whole row. They say nothing about where the page is now.
    private func fixed(_ pixels: Pixels, _ wide: Cells, x: Int, y: Int) -> Set<Int> {
        Set(wide.across.dropLast().filter { column in
            guard column * 4 + x >= 0, column * 4 + 4 + x < pixels.width else { return false }
            var marked = 0, same = 0
            for row in wide.down where (0..<pixels.height).contains(row * 4 + y) {
                let index = row * sketch.columns + column, then = Int(sketch.cells[index]) - Int(sketch.cells[index + 1])
                guard abs(then) > 12 else { continue }
                marked += 1
                if abs(Int(pixels.cell(column, row, x: x, y: y)) - Int(pixels.cell(column + 1, row, x: x, y: y)) - then) <= 12 { same += 1 }
            }
            return marked > 2 && same * 10 >= marked * 9
        })
    }

    /// The place as it was against the same cells `x` and `y` pixels further on, and the share of the blocks round it that look the same there.
    /// Nil when it is not all in its window.
    private func compare(_ pixels: Pixels, _ area: Area, x: Int, y: Int, inside: CGRect, fixed: Set<Int>) -> (own: Likeness, around: Double)? {
        let own = area.own, wide = area.wide, columns = max(0, Int(inside.minX.rounded(.up)))..<max(1, min(pixels.width, Int(inside.maxX)))
        let rows = max(0, Int(inside.minY.rounded(.up)))..<max(1, min(pixels.height, Int(inside.maxY)))
        // The first and last cell may lie half over the edge of the window.
        guard own.across.lowerBound * 4 + x > columns.lowerBound - 4, own.across.upperBound * 4 + x < columns.upperBound + 4,
              own.down.lowerBound * 4 + y > rows.lowerBound - 4, own.down.upperBound * 4 + y < rows.upperBound + 4 else { return nil }
        var mine = Likeness(), blocks = [Likeness](repeating: Likeness(), count: 3 * (wide.across.count / 14 + 1))
        for row in wide.down where rows.contains(row * 4 + y) {
            let level = own.down.contains(row), band = level ? 1 : row < own.down.lowerBound ? 0 : 2
            for column in wide.across.dropLast() where columns.contains(column * 4 + x) && columns.contains(column * 4 + 4 + x) {
                let index = row * sketch.columns + column, within = level && own.across.contains(column)
                if level, within != own.across.contains(column + 1) { continue }
                let now = (pixels.cell(column, row, x: x, y: y), pixels.cell(column + 1, row, x: x, y: y)), then = (sketch.cells[index], sketch.cells[index + 1])
                if within { mine.add(now, then) } else if !fixed.contains(column) { blocks[(column - wide.across.lowerBound) / 14 * 3 + band].add(now, then) }
            }
        }
        let telling = blocks.filter { !$0.bare }
        // With only such columns round it nothing speaks for this place.
        return (mine, telling.isEmpty ? (fixed.isEmpty ? 1 : 0) : Double(telling.count { $0.value >= 0.45 }) / Double(telling.count))
    }

    /// The one height at which both the place and what is round it look as they did. Many rows of a list can have the same button.
    private func search(_ pixels: Pixels, _ area: Area, x: Int, from start: Int, inside: CGRect) -> Int? {
        if home(pixels, area, x: x, y: start, inside: inside) { return start }
        let own = area.own
        // A few of its rows are enough to pass over most heights.
        let some = Array(stride(from: own.down.lowerBound, to: own.down.upperBound, by: max(1, own.down.count * own.across.count / 400)))
        let from = max(0, Int(inside.minY)) - own.down.lowerBound * 4, to = min(pixels.height, Int(inside.maxY)) - own.down.upperBound * 4
        guard from <= to, own.across.lowerBound * 4 + x >= 0, own.across.upperBound * 4 + x <= pixels.width else { return nil }
        var likely = [(y: Int, value: Double)]()
        for y in from...to {
            var tally = Likeness()
            for row in some {
                for column in own.across.dropLast() {
                    let index = row * sketch.columns + column
                    tally.add((pixels.cell(column, row, x: x, y: y), pixels.cell(column + 1, row, x: x, y: y)), (sketch.cells[index], sketch.cells[index + 1]))
                }
            }
            guard !tally.bare, tally.value > 0.5 else { continue }
            if let last = likely.last, y - last.y < 4 { if tally.value > last.value { likely[likely.count - 1] = (y, tally.value) } }
            else { likely.append((y, tally.value)) }
        }
        let fixed = fixed(pixels, area.wide, x: x, y: start)
        var best: (y: Int, value: Double)?
        for spot in likely.sorted(by: { $0.value > $1.value }).prefix(40) {
            for dy in -1...1 {
                for dx in -1...1 {
                    guard let seen = compare(pixels, area, x: x + dx, y: spot.y + dy, inside: inside, fixed: fixed), !seen.own.bare,
                          seen.own.value >= Hold.sure, seen.around >= Hold.known, seen.around + seen.own.value > best?.value ?? 0 else { continue }
                    best = (spot.y + dy, seen.around + seen.own.value)
                }
            }
        }
        return best?.y
    }
}

/// Whether a drawing still has what it was drawn on under it.
struct Hold {
    static let sure = 0.6, known = 0.75
    private var there: Bool?
    private var last: [UInt8]?
    /// The place has looked different since it was last known for certain: another row with the same button may lie there now.
    private var stirred = false
    private var searched: Double?
    /// How far down its page has taken it.
    private(set) var drift: CGFloat = 0
    var gone: Bool { there == false }
    /// A place that already looks different when the drawing arrives is given one more look before anything shows.
    var shows: Bool { there ?? (last == nil) }

    /// Content that moves by itself, such as a video, is not taken for a page that went away: that takes a scroll, or a change that has come to rest.
    mutating func judge(_ glance: Footing.Glance?, scrolling: Bool) {
        defer { last = glance?.now }
        guard let glance else { return }
        let alike = glance.likeness >= (gone ? Self.sure : 0.45), known = glance.around >= Self.known
        if alike, known { there = true; stirred = false; return }
        // A side bar beside a page that scrolls is still just as it was. The same button in a row that came by seldom lies as exactly.
        if glance.likeness >= 0.9, !stirred { there = there ?? true } else { stirred = true }
        if scrolling { if stirred { there = false }; return }
        guard let last, last.count == glance.now.count else { return }
        guard zip(last, glance.now).count(where: { abs(Int($0) - Int($1)) > 12 }) * 100 <= last.count else { there = there ?? true; return }
        if stirred { there = false }
        guard searched != glance.at else { return }
        searched = glance.at
        // Shown once the next look finds it there, in case the page is still on its way.
        guard let found = glance.find(), abs(found - drift) > 1 else { return }
        drift = found; there = false; stirred = true; self.last = nil
    }
    /// Its place is covered or out of its window, so where the page has taken it is not known any more.
    mutating func lose() { there = false; stirred = true; drift = 0; searched = nil }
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

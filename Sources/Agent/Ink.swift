import CoreGraphics
import Foundation

package enum Ink: Sendable, Equatable {
    enum Shape: String, Sendable, CaseIterable { case stroke, line, arrow, circle, box, shape, highlight }
    enum Pen: String, Sendable, CaseIterable {
        case pen1, pen2, pen3, pen4, pen5, pen6, pen7
        /// What the model is told it looks like. `InkStyle.color` draws it.
        var colour: String {
            switch self {
            case .pen1: "gold"
            case .pen2: "red"
            case .pen3: "green"
            case .pen4: "sky blue"
            case .pen5: "purple"
            case .pen6: "orange"
            case .pen7: "white"
            }
        }
        static let legend = allCases.map { $0.rawValue + " " + $0.colour }.joined(separator: ", ")
    }
    enum Content: Sendable, Equatable {
        case label(CGPoint, String)
        case path(Shape, Pen, CGFloat, [CGPoint])

        var anchor: CGPoint {
            switch self {
            case .label(let point, _): return point
            case .path(.arrow, _, _, let points): return points.last ?? .zero
            case .path(_, _, _, let points):
                let bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                return CGPoint(x: bounds.midX, y: bounds.midY)
            }
        }
        /// The part of the screen it is about: what it goes round or over, or what lies at the tip of an arrow or beside a label.
        var place: CGRect {
            var box = CGRect(origin: anchor, size: .zero)
            if case .path(let shape, _, let width, let points) = self, shape != .arrow {
                box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -width / 2, dy: -width / 2)
            }
            return box.insetBy(dx: min(-8, (box.width - 88) / 2), dy: min(-8, (box.height - 48) / 2))
        }
    }
    package struct Mark: Sendable, Equatable {
        let id: String
        let content: Content
        var name: String {
            switch content {
            case .label(_, let text): return "label \(id) “\(text.prefix(60))”"
            case .path(let shape, let pen, _, _): return "\(shape.rawValue) \(id) (\(pen.rawValue))"
            }
        }
    }
    case put(Mark), select(String), erase(String), invalid

    var summary: String {
        switch self {
        case .put(let mark): return mark.name
        case .select(let id): return "select \(id)"
        case .erase(let id): return "erase \(id)"
        case .invalid: return "invalid annotation"
        }
    }

    static func parse(_ verb: String, _ rest: String, shot: Shot) -> Ink {
        let fields = rest.split(maxSplits: 3, whereSeparator: \.isWhitespace)
        guard let first = fields.first, first.count <= 64,
              first.allSatisfy({ $0.isLetter || $0.isNumber || "_-".contains($0) }) else { return .invalid }
        let id = first.lowercased()
        if verb == "select", fields.count == 1 { return .select(id) }
        if verb == "erase", fields.count == 1 { return .erase(id) }
        guard !["all", "selected", "window", "none"].contains(id) else { return .invalid }
        if verb == "label" {
            let parts = rest.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard parts.count == 3, let at = shot.point(parts[1]) else { return .invalid }
            return .put(Mark(id: id, content: .label(at, parts[2].replacingOccurrences(of: "\\n", with: "\n"))))
        }
        guard verb == "draw", fields.count == 4, let shape = Shape(rawValue: fields[2].lowercased()) else { return .invalid }
        let nib = fields[1].split(separator: "@", omittingEmptySubsequences: false)
        guard nib.count <= 2, let pen = Pen(rawValue: nib[0].lowercased()) else { return .invalid }
        var width: CGFloat = shape == .highlight ? 18 : 3.5
        if nib.count == 2 {
            guard let pixels = Double(nib[1]), pixels.isFinite, pixels > 0 else { return .invalid }
            width = min(100, max(1, pixels * shot.bounds.width / Double(max(1, shot.width))))
        }
        let pairs = fields[3].split(whereSeparator: \.isWhitespace), points = pairs.compactMap(shot.point)
        if let monitor = shot.layout?.monitor(shot.displayID), !points.allSatisfy({ monitor.bounds.contains($0) }) { return .invalid }
        guard pairs.count == points.count, points.count >= (shape == .shape ? 3 : 2),
              let start = points.first, points.contains(where: { $0 != start }),
              shape == .stroke || shape == .shape || shape == .highlight || points.count == 2 else { return .invalid }
        if shape == .box || shape == .circle, start.x == points[1].x || start.y == points[1].y { return .invalid }
        return .put(Mark(id: id, content: .path(shape, pen, width, points)))
    }
}

/// The picture one drawing was made from and how its place has looked since.
@MainActor final class InkGround {
    let source: Task<Sketch, Never>
    let display: CGRect
    var footing: Footing?, hold = Hold()
    init(_ source: Task<Sketch, Never>, display: CGRect) { self.source = source; self.display = display }
}

struct Annotation {
    let mark: Ink.Mark
    let window: WindowKey?
    /// Nil without a picture to compare with: it then shows for as long as its window does.
    let ground: InkGround?

    init(_ mark: Ink.Mark, over windows: [WindowKey], on ground: InkGround? = nil) {
        self.mark = mark; self.ground = ground
        window = windows.first { $0.level == 0 && $0.bounds.contains(mark.content.anchor) }
    }

    /// What has to look the same for it to still mean something, as far as its window goes.
    var place: CGRect { window.map { mark.content.place.intersection($0.bounds) } ?? mark.content.place }

    // Attach to the window in the picture, not a different window that came forward while the model wrote.
    func offset(in windows: [WindowKey], drift: CGFloat = 0) -> CGPoint? {
        guard let window else { return CGPoint(x: 0, y: drift) }
        guard let current = windows.first(where: { $0.id == window.id && $0.pid == window.pid }) else { return nil }
        let delta = CGPoint(x: current.bounds.minX - window.bounds.minX, y: current.bounds.minY - window.bounds.minY + drift)
        let anchor = mark.content.anchor
        let target = CGPoint(x: anchor.x + delta.x, y: anchor.y + delta.y)
        guard windows.first(where: { $0.level == 0 && $0.bounds.contains(target) }) == current else { return nil }
        return delta
    }

    func exposed(_ rect: CGRect, in windows: [WindowKey]) -> Bool {
        for other in windows where other.level == 0 {
            if window?.id == other.id && window?.pid == other.pid { return true }
            if other.bounds.intersects(rect) { return false }
        }
        return window == nil
    }
}

struct InkBoard {
    private(set) var items = [Annotation]()
    private(set) var selection: String?
    var inventory: String {
        items.map { $0.mark.name + ($0.mark.id == selection ? " selected" : "") }.joined(separator: ", ")
    }

    mutating func apply(_ command: Ink, over windows: [WindowKey], on ground: InkGround? = nil) throws {
        switch command {
        case .put(let mark):
            items.removeAll { $0.mark.id == mark.id }
            items.append(Annotation(mark, over: windows, on: ground))
        case .select("none"): selection = nil
        case .select(let id):
            guard items.contains(where: { $0.mark.id == id }) else { throw Issue("No drawing named “\(id)”") }
            selection = id
        case .erase("all"): items.removeAll()
        case .erase("window"):
            guard let front = windows.first(where: { $0.level == 0 }) else { throw Issue("No front window") }
            items.removeAll { $0.window?.id == front.id && $0.window?.pid == front.pid }
        case .erase(let name):
            let id = name == "selected" ? selection : name
            guard let i = items.firstIndex(where: { $0.mark.id == id }) else { throw Issue("No drawing named “\(name)”") }
            items.remove(at: i)
        case .invalid: throw Issue("Use draw ID pen1 SHAPE X,Y X2,Y2, label ID X,Y WORDS, select ID or erase ID")
        }
        if !items.contains(where: { $0.mark.id == selection }) { selection = nil }
    }
}

@MainActor protocol ScreenWriting: AnyObject {
    var inventory: String { get }
    /// `picture` is the one the model drew on.
    func apply(_ command: Ink, over windows: [WindowKey], from picture: Shot?) throws
    func draft(_ move: Move?, on display: CGRect, over windows: [WindowKey], from picture: Shot?)
    func answer(_ text: String, on display: CGRect, near point: CGPoint?, asking: Bool)
    func resetReply()
    func clear()
}

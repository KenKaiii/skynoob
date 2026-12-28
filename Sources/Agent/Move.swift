import AppKit

package enum Move: Equatable, Sendable {
    case click(CGPoint, right: Bool, count: Int)
    /// Rest the cursor on a point so what only shows under the cursor appears.
    case hover(CGPoint)
    case drag(CGPoint, CGPoint)
    case type(String)
    case key(String)
    static let pointsPerNotch = 120
    case scroll(CGPoint, dx: Int, dy: Int)
    /// Scroll by an exact distance in points, positive down or right. Used for a scroll carried out on this Mac; the model's own scroll counts notches.
    case glide(CGPoint, dx: Int, dy: Int)
    /// Experiment: scroll down at a point, screen by screen, until these words can be read there. Carried out on this Mac between scrolls.
    case seek(CGPoint, String)
    /// Scroll through that many screens at a point (negative goes up) and bring back the writing that passed, as text.
    case read(CGPoint, Int)
    /// The model writing something down for itself: it only ever sees the newest screenshot.
    case note(String)
    case remember(String)
    case recall(String)
    /// Take up an earlier request again where it stopped: its number, or nothing for the latest.
    case resume(String)
    /// A line that is one of the commands with something it needs left out. Told to the model, never taken for its answer.
    case unread(String)
    case ink(Ink)
    case tool(ToolCall)
    case openURL(URL)
    case openApp(String)
    case wait(Double)
    /// Ask the user before something that cannot be undone. The model decides when; no code does.
    case confirm(String, near: CGPoint? = nil)
    case done(String, near: CGPoint? = nil)

    /// Where it presses the button down or lets it go: what lies there matters, unlike for looking or scrolling.
    var presses: [CGPoint] {
        switch self {
        case .click(let point, _, _): [point]
        case .drag(let start, let end): [start, end]
        default: []
        }
    }
    var focus: CGPoint? {
        switch self {
        case .click(let point, _, _), .hover(let point), .drag(_, let point), .scroll(let point, _, _),
             .glide(let point, _, _), .seek(let point, _), .read(let point, _): return point
        case .ink(.put(let mark)): return mark.content.anchor
        default: return nil
        }
    }
}

extension Move {
    /// Whether two commands written for the same picture are the same act: the same kind on the same listed control,
    /// or within a few points of each other where no control is listed.
    func matches(_ other: Move, in shot: Shot) -> Bool {
        func together(_ a: CGPoint, _ b: CGPoint) -> Bool {
            var smallest: CGRect?
            for window in shot.controls {
                for item in window.items {
                    guard let bounds = item.bounds, bounds.contains(a) else { continue }
                    if smallest.map({ bounds.width * bounds.height < $0.width * $0.height }) ?? true { smallest = bounds }
                }
            }
            return smallest?.contains(b) ?? (hypot(a.x - b.x, a.y - b.y) <= 16)
        }
        switch (self, other) {
        case (.click(let a, let right, let count), .click(let b, let otherRight, let otherCount)):
            return right == otherRight && count == otherCount && together(a, b)
        case (.scroll(let a, let dx, let dy), .scroll(let b, let otherDx, let otherDy)): return dx == otherDx && dy == otherDy && together(a, b)
        case (.key(let a), .key(let b)): return a == b || KeyCombo(a).map { $0 == KeyCombo(b) } ?? false
        case (.openApp(let a), .openApp(let b)): return a.caseInsensitiveCompare(b) == .orderedSame
        case (.openURL(let a), .openURL(let b)): return a == b
        default: return false
        }
    }
}

package struct Step: Equatable, Sendable {
    package let move: Move
    package let note: String
    var historyNavigation: Bool {
        guard case .key(let keys) = move, let combo = KeyCombo(keys) else { return false }
        return combo == KeyCombo("back") || combo == KeyCombo("forward")
    }
    var holdsInput: Bool {
        guard case .tool(let call) = move, call.name == .input, let op = call.arguments["op"] as? String else { return false }
        return op == "down" || op == "keydown"
    }
    var moreText = false
    var isDraft = false
    /// False when the model gave no position: a reading then goes on where the last one was.
    var placed = true
    enum NextLook: String, Sendable { case screen, writer }
    var nextLook: NextLook?
    var decisionFollowup = false
    /// A `done` that ends with work left: its words say what and why, and the job stays open.
    var stuck = false
    /// A decision model's step that the writer's plan from the same picture may still add to: look again without waiting for it.
    /// A mark for the loop and no part of what the step is, so two steps that differ only in it are equal.
    var carried: Bool {
        get { mark.on }
        set { mark.on = newValue }
    }
    /// Chosen by a decision model from the picture it was shown, not written by the writer. A mark like the one above.
    var quick: Bool {
        get { mark.quick }
        set { mark.quick = newValue }
    }
    private var mark = Mark()
    private struct Mark: Equatable, Sendable {
        var on = false, quick = false
        static func == (first: Mark, second: Mark) -> Bool { true }
    }
    /// A plain act a plan could begin with, whose result needs no check of its own.
    var plain: Bool {
        switch move {
        case .click, .scroll, .openApp, .openURL: true
        case .key: !historyNavigation
        default: false
        }
    }
    /// The model that chose it says it could not be put right afterwards.
    var lasting = false
    /// May go ahead while they are still talking: if their next words take it back, it can be put right.
    var early: Bool {
        switch move {
        case .click, .hover, .scroll, .glide, .key, .openApp, .openURL: !lasting
        default: false
        }
    }
    var waitUntil: Double?
    /// How long a wait was before the time the reply took was taken off it.
    var asked: Double?
    var checkAt: Date?
    var reference: Double?
    func dispatched(at now: Double) -> Step {
        guard let waitUntil, case .wait(let left) = move else { return self }
        // Hands sleeps in whole milliseconds. Never round a live deadline down.
        let ms = (min(left, max(0, waitUntil - now)) * 1000).rounded(.up)
        var wait = Step(.wait(ms > 0 ? (ms / 1000).nextUp : 0), note: note)
        wait.nextLook = nextLook
        return wait
    }
    static func typed(_ raw: Substring, more: Bool = false) -> Step {
        var step = Step(.type(raw.replacingOccurrences(of: "\\n", with: "\n")))
        step.moreText = more
        return step
    }
    package init(_ move: Move, note: String = "") { self.move = move; self.note = note }
    /// It does something in an app, where looking, waiting and drawing do not.
    var works: Bool {
        switch move {
        case .click, .drag, .type, .key, .openURL, .openApp: true
        default: false
        }
    }
    var archivedSummary: String {
        switch move {
        case .type: return "type text"
        case .openURL(let url): return "open_url " + (url.host ?? "address")
        default: return summary
        }
    }
    var summary: String {
        let label = note.isEmpty ? "" : " “\(note)”"
        switch move {
        case .click(_, let right, let count): return (right ? "right-click" : count > 1 ? "double-click" : "click") + label
        case .hover: return "hover" + label
        case .drag: return "drag" + label
        case .type(let text): return "type “\(text.prefix(80))”"
        case .key(let keys): return "key \(keys)"
        case .scroll(_, let dx, let dy): return "scroll " + (dy != 0 ? (dy > 0 ? "down \(dy)" : "up \(-dy)") : (dx > 0 ? "right \(dx)" : "left \(-dx)"))
        case .glide(_, let dx, let dy): return "scroll " + (dy != 0 ? (dy > 0 ? "down \(dy)" : "up \(-dy)") : (dx > 0 ? "right \(dx)" : "left \(-dx)")) + " points"
        case .seek(_, let text): return "scrollto “\(text.prefix(80))”"
        case .read(_, let screens): return "read \(screens.magnitude) screens \(screens < 0 ? "up" : "down")"
        case .note(let text): return "note “\(text.prefix(80))”"
        case .remember: return "update preference"
        case .recall: return "look up history"
        case .resume: return "take up an earlier request"
        case .unread(let line): return "“\(line.prefix(80))”"
        case .ink(let command): return command.summary
        case .tool(let call): return "tool " + call.name.rawValue + label
        case .openURL(let url): return "open_url \(url.absoluteString.prefix(120))"
        case .openApp(let name): return "open_app \(name)"
        case .wait(let seconds):
            if let reference { return "wait until \(reference)" }
            if let checkAt { return "wait until " + SessionClock.timestamp(checkAt) }
            return "wait \(Int(seconds * 1000))ms"
        case .confirm(let question, _): return "asked the user “\(question.prefix(120))”"
        case .done: return stuck ? "stuck" : "done"
        }
    }
    /// The command's name alone, for the run log.
    var kind: String {
        switch move {
        case .confirm: "confirm"
        case .resume: "resume"
        case .unread: "unread"
        case .ink: "ink"
        case .tool(let call): "tool " + call.name.rawValue
        default: String(summary.prefix { $0 != " " })
        }
    }
}

package typealias TypeText = @MainActor (String) async throws -> String

@MainActor package protocol Acting: AnyObject {
    var target: pid_t? { get }
    var heldState: String { get }
    func releaseInputs()
    /// The request is over and what it did stays to be seen.
    func finish()
    func rest()
    func typist() throws -> TypeText
    /// What the field reads where `text` was just typed, when that is certain and something else.
    func misread(_ text: String) async -> String?
    func preview(_ point: CGPoint?)
    func perform(_ move: Move) async throws -> String
}

package extension Acting {
    var target: pid_t? { nil }
    var heldState: String { "" }
    func releaseInputs() {}
    func finish() { releaseInputs() }
    func rest() { releaseInputs(); preview(nil) }
    func typist() throws -> TypeText { { try await self.perform(.type($0)) } }
    func misread(_ text: String) async -> String? { nil }
    func preview(_ point: CGPoint?) {}
}

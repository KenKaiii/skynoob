import AppKit

extension Aim {
    static func window(_ pid: pid_t, id: Int64? = nil) -> Aim? {
        let own = WindowKey.desktop().filter { $0.pid == pid }
        guard let found = id.map({ id in own.first { id == Int64($0.id) } }) ?? own.first(where: { $0.level == 0 }) ?? own.first(where: \.floats) else { return nil }
        return Aim(pid: pid, window: Int64(found.id), bounds: found.bounds)
    }
}

@MainActor final class HeldInput {
    enum Event {
        case key(CGKeyCode, Bool, Bool)
        case mouse(CGEventType, CGPoint, Bool, Int)
        case wheel(CGPoint, Int32, Int32)
    }
    typealias Post = (Event, Aim, CGEventFlags) throws -> Void
    let post: Post
    let valid: (Aim) -> Bool
    let pointer: AgentPointer?
    var lifetime: Duration = .seconds(30)
    private var timer: Task<Void, Never>?
    private(set) var epoch = 0
    private(set) var aim: Aim?
    private(set) var reason = ""
    private var keys: [(name: String, key: KeyCombo)] = []
    private var buttons: [(right: Bool, flags: CGEventFlags, count: Int)] = []
    private(set) var last = CGPoint.zero
    var dragging: Bool { !buttons.isEmpty }
    var flags: CGEventFlags { keys.reduce(CGEventFlags()) { $0.union($1.key.flags) } }
    var status: String {
        let held = keys.map(\.name) + buttons.map { $0.right ? "right button" : "left button" }
        return held.isEmpty ? reason : "Held: " + held.joined(separator: ", ")
    }
    init(pointer: AgentPointer? = nil, valid: @escaping (Aim) -> Bool, post: @escaping Post) {
        self.pointer = pointer; self.valid = valid; self.post = post
    }
    convenience init(_ pointer: AgentPointer) {
        self.init(pointer: pointer, valid: { Aim.window($0.pid, id: $0.window) != nil }, post: { event, aim, flags in
            switch event {
            case .key(let code, let down, let modifier): try Reach.key(code, flags, to: aim.pid, down: down, modifier: modifier, window: aim.window)
            case .mouse(let type, let point, let right, let clicks):
                guard Reach.mouse(type, point, to: aim, right: right, clicks: clicks, flags: flags) else { throw Issue("Mouse event could not be sent") }
            case .wheel(let point, let dx, let dy):
                guard Reach.wheel(point, to: aim, dx: dx, dy: dy, flags: flags) else { throw Issue("Scroll event could not be sent") }
            }
        })
    }
    func check(_ token: Int) throws {
        try Task.checkCancellation()
        guard token == epoch else { throw Issue(reason.isEmpty ? "Input interrupted" : reason) }
    }
    func begin(_ target: Aim) throws {
        try Task.checkCancellation()
        guard valid(target), aim == nil || (aim?.pid == target.pid && aim?.window == target.window) else { throw Issue("Original input target lost or changed") }
        if aim == nil {
            reason = ""; aim = target
            let token = epoch, end = ContinuousClock.now + lifetime
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(until: min(end, .now + .milliseconds(200)), clock: .continuous) } catch { return }
                    guard let self, token == epoch else { return }
                    if ContinuousClock.now >= end || !valid(target) { releaseAll("Input released: timeout or window lost"); return }
                }
            }
        }
    }
    func key(_ name: String, down: Bool) throws {
        guard let aim, let key = KeyCombo(held: name) else { throw Issue("Specify one key or modifier") }
        let index = keys.firstIndex { $0.key.code == key.code }
        if down {
            guard index == nil else { throw Issue("Key already down") }
            try post(.key(key.code, true, !key.flags.isEmpty), aim, flags.union(key.flags))
            keys.append((name, key))
        } else {
            guard let index else { throw Issue("Key is not held") }
            try post(.key(key.code, false, !key.flags.isEmpty), aim, flags.subtracting(key.flags))
            keys.remove(at: index)
            finish()
        }
    }
    func down(_ point: CGPoint, right: Bool, modifiers: CGEventFlags, count: Int = 1) throws {
        guard let aim, !buttons.contains(where: { $0.right == right }) else { throw Issue("Button already held or no target") }
        try post(.mouse(right ? .rightMouseDown : .leftMouseDown, point, right, count), aim, flags.union(modifiers))
        buttons.append((right, modifiers, count)); last = point
        pointer?.press()
    }
    func up(_ right: Bool) throws {
        guard let aim, let i = buttons.firstIndex(where: { $0.right == right }) else { throw Issue("Button is not held") }
        try post(.mouse(right ? .rightMouseUp : .leftMouseUp, last, right, buttons[i].count), aim, flags.union(buttons[i].flags))
        buttons.remove(at: i)
        if !dragging { pointer?.release() }
        finish()
    }
    func path(_ points: [CGPoint]) async throws {
        guard let aim, let button = buttons.last else { throw Issue("Hold a button first") }
        let token = epoch
        for end in points {
            try await CursorDrag(from: last, to: end).run { raw in
                try self.check(token)
                let at = raw.whole
                try self.post(.mouse(button.right ? .rightMouseDragged : .leftMouseDragged, at, button.right, 1), aim, self.flags.union(button.flags))
                self.last = at
                self.pointer?.drag(to: at)
            }
        }
    }
    private func finish() {
        if keys.isEmpty && !dragging { timer?.cancel(); timer = nil; aim = nil }
    }
    func releaseAll(_ message: String = "") {
        epoch += 1
        reason = message
        while let button = buttons.last {
            do { try up(button.right) } catch { buttons.removeLast(); pointer?.release(); reason = "Button release failed" }
        }
        while let held = keys.last {
            do { try key(held.name, down: false) } catch { keys.removeLast(); reason = "Key release failed" }
        }
        finish()
    }
}

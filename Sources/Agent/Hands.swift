import AppKit
import ApplicationServices

struct KeyCombo: Equatable {
    let code: CGKeyCode
    let flags: CGEventFlags

    private static let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand, "meta": .maskCommand, "super": .maskCommand, "⌘": .maskCommand,
        "shift": .maskShift, "⇧": .maskShift, "alt": .maskAlternate, "option": .maskAlternate, "opt": .maskAlternate, "⌥": .maskAlternate,
        "ctrl": .maskControl, "control": .maskControl, "⌃": .maskControl, "fn": .maskSecondaryFn
    ]
    // US ANSI virtual key codes.
    private static let keys: [String: CGKeyCode] = {
        var map: [String: CGKeyCode] = [
            "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "forwarddelete": 117,
            "escape": 53, "esc": 53, "up": 126, "down": 125, "left": 123, "right": 124,
            "pageup": 116, "pagedown": 121, "home": 115, "end": 119, "plus": 24, "minus": 27,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111
        ]
        let layout: [(String, CGKeyCode)] = [
            ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9), ("b", 11), ("q", 12),
            ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23),
            ("=", 24), ("9", 25), ("7", 26), ("-", 27), ("8", 28), ("0", 29), ("]", 30), ("o", 31), ("u", 32), ("[", 33), ("i", 34),
            ("p", 35), ("l", 37), ("j", 38), ("'", 39), ("k", 40), (";", 41), ("\\", 42), (",", 43), ("/", 44), ("n", 45), ("m", 46),
            (".", 47), ("`", 50)
        ]
        for (name, code) in layout { map[name] = code }
        return map
    }()

    init?(_ text: String) {
        let spec = text.lowercased().replacingOccurrences(of: " ", with: "")
        var parts = spec.split(separator: "+").map(String.init)
        if spec.hasSuffix("+") { parts.append("plus") }
        guard let last = parts.popLast(), let code = Self.keys[last] else { return nil }
        var flags = CGEventFlags()
        for part in parts {
            guard let flag = Self.modifiers[part] else { return nil }
            flags.insert(flag)
        }
        self.code = code; self.flags = flags
    }
}

/// One window of one app: where the agent's own cursor sends its input.
struct Aim: Equatable {
    let pid: pid_t
    let window: Int64
    let bounds: CGRect
}

/// Delivers input straight to an app, so the hardware cursor is never moved and focus is never taken.
@MainActor package enum Reach {
    // Not in the public headers. Without the window-local position another app's controls ignore a posted click.
    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setWindowLocation: SetWindowLocation? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation").map { unsafeBitCast($0, to: SetWindowLocation.self) }
    private static let system: AXUIElement = {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        return system
    }()

    static func element(at point: CGPoint) -> AXUIElement? {
        var found: AXUIElement?
        return AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success ? found : nil
    }
    package static func owner(at point: CGPoint) -> pid_t? {
        element(at: point).map(owner)
    }
    static func owner(_ element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }
    static func text(_ element: AXUIElement, _ name: String) -> String {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value as? String ?? ""
    }
    static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        return names as? [String] ?? []
    }

    /// The window that owns whatever is visibly at `point`.
    static func aim(at point: CGPoint, element: AXUIElement?) -> Aim? {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let me = getpid()
        let wanted = element.map(owner).flatMap { $0 > 0 && $0 != me ? $0 : nil }
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != me, let id = row[kCGWindowNumber as String] as? Int64,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: raw), bounds.contains(point),
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            if let wanted { if pid == wanted { return Aim(pid: pid, window: id, bounds: bounds) } }
            else if (row[kCGWindowLayer as String] as? Int ?? 0) == 0 { return Aim(pid: pid, window: id, bounds: bounds) }
        }
        return nil
    }

    static func mouse(_ type: CGEventType, _ point: CGPoint, to aim: Aim, right: Bool = false, clicks: Int = 1) -> Bool {
        guard let setWindowLocation, let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: right ? .right : .left) else { return false }
        event.flags = []
        if type != .mouseMoved {
            event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
            event.setDoubleValueField(.mouseEventPressure, value: type == .leftMouseUp || type == .rightMouseUp ? 0 : 1)
        }
        address(event, aim, point, setWindowLocation)
        return true
    }
    static func wheel(_ point: CGPoint, to aim: Aim, dx: Int32, dy: Int32) -> Bool {
        guard let setWindowLocation, let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return false }
        event.location = point
        event.flags = []
        address(event, aim, point, setWindowLocation)
        return true
    }
    static func key(_ code: CGKeyCode, _ flags: CGEventFlags, text: String? = nil, to pid: pid_t) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
            event.flags = flags
            if let text { event.keyboardSetUnicodeString(stringLength: text.utf16.count, unicodeString: Array(text.utf16)) }
            event.setIntegerValueField(.eventSourceUserData, value: VisualDesktop.eventTag)
            WindowInput.post(event, to: pid)
        }
    }
    private static func address(_ event: CGEvent, _ aim: Aim, _ point: CGPoint, _ setWindowLocation: SetWindowLocation) {
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(aim.pid))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: aim.window)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: aim.window)
        // Undocumented window-addressing fields; AppKit and Chromium both need them to route the event to the right view.
        if let field = CGEventField(rawValue: 51) { event.setIntegerValueField(field, value: aim.window) }
        if let field = CGEventField(rawValue: 58) { event.setIntegerValueField(field, value: 1) }
        setWindowLocation(event, CGPoint(x: point.x - aim.bounds.minX, y: point.y - aim.bounds.minY))
        event.setIntegerValueField(.eventSourceUserData, value: VisualDesktop.eventTag)
        WindowInput.post(event, to: aim.pid)
    }

    /// Menus, the Dock and other system chrome answer an accessibility press, not a posted click.
    static func press(_ element: AXUIElement, action: String) -> Bool {
        var current = element
        for _ in 0..<5 {
            if actions(current).contains(action) { return AXUIElementPerformAction(current, action as CFString) == .success }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, "AXParent" as CFString, &parent) == .success, let parent,
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            current = parent as! AXUIElement
        }
        return false
    }
}

/// Carries out one move with the agent's own cursor: input goes straight to the app under the point, the hardware cursor is never touched.
/// It never decides whether a move is allowed. When a move cannot be delivered this way it fails; it does not fall back to the real cursor.
@MainActor package final class Hands: Acting {
    private let pointer = AgentPointer()
    /// The app the agent last worked in; typing and keys go there.
    package private(set) var target: pid_t?
    package init() {}
    /// Keeps a hover alive: pages hide what the cursor revealed when it stops moving.
    private var resting: Task<Void, Never>?
    package func rest() { resting?.cancel(); resting = nil; pointer.hide() }

    private var keyboard: pid_t? {
        if let target, NSRunningApplication(processIdentifier: target)?.isTerminated == false { return target }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return front == getpid() ? nil : front
    }
    private func name(_ pid: pid_t) -> String { NSRunningApplication(processIdentifier: pid)?.localizedName ?? "the app" }
    /// What was under the point, in the app's own words, so the model knows what has already been clicked and does not repeat it.
    private func what(_ element: AXUIElement?) -> String {
        guard let element else { return "" }
        let label = ["AXTitle", "AXDescription", "AXPlaceholderValue"].lazy.map { Reach.text(element, $0) }.first { !$0.isEmpty } ?? ""
        let kind = Reach.text(element, "AXRoleDescription")
        let quoted = label.isEmpty ? "" : "“\(label.prefix(40))” "
        return quoted.isEmpty && kind.isEmpty ? "" : " on " + (quoted + kind).trimmingCharacters(in: .whitespaces)
    }

    private func find(_ point: CGPoint) throws -> (aim: Aim?, element: AXUIElement?) {
        let element = Reach.element(at: point)
        let aim = Reach.aim(at: point, element: element)
        guard aim != nil || element != nil else { throw Issue("nothing is there to act on") }
        pointer.show(at: point)
        return (aim, element)
    }
    /// System chrome and menus take an accessibility press; ordinary app content takes posted events.
    private func pressable(_ element: AXUIElement?, aim: Aim?) -> Bool {
        guard let element else { return false }
        let role = Reach.text(element, "AXRole")
        if role.hasPrefix("AXMenu") || role.hasPrefix("AXDock") { return true }
        guard let aim else { return true }
        return NSRunningApplication(processIdentifier: aim.pid)?.activationPolicy != .regular
    }

    package func perform(_ move: Move) async throws -> String {
        try Task.checkCancellation()
        if case .wait = move {} else { resting?.cancel(); resting = nil }
        switch move {
        case .hover(let raw):
            let point = raw.whole
            let (found, element) = try find(point)
            guard let aim = found else { throw Issue("its own cursor cannot hover there") }
            // Arrive with a little movement: pages react to the cursor moving, not to where it sits.
            for offset in [6, 3, 1, 0] {
                guard Reach.mouse(.mouseMoved, CGPoint(x: point.x - CGFloat(offset), y: point.y), to: aim) else { throw Issue("its own cursor is unavailable on this macOS") }
                try await Task.sleep(for: .milliseconds(12))
            }
            target = aim.pid
            resting = Task { [weak self] in
                var nudge: CGFloat = 1
                for _ in 0..<30 {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled, let self else { return }
                    _ = Reach.mouse(.mouseMoved, CGPoint(x: point.x + nudge, y: point.y), to: aim)
                    self.pointer.show(at: point)
                    nudge = -nudge
                }
            }
            return "hovering\(what(element)) in \(name(aim.pid))"
        case .click(let raw, let right, let count):
            let point = raw.whole
            let (aim, element) = try find(point)
            if pressable(element, aim: aim), let element, Reach.press(element, action: right ? "AXShowMenu" : "AXPress") {
                target = Reach.owner(element)
                return "pressed\(what(element)) in \(name(Reach.owner(element)))"
            }
            guard let aim else { throw Issue("its own cursor cannot reach that, so nothing was clicked") }
            let down: CGEventType = right ? .rightMouseDown : .leftMouseDown, up: CGEventType = right ? .rightMouseUp : .leftMouseUp
            guard Reach.mouse(.mouseMoved, point, to: aim) else { throw Issue("its own cursor is unavailable on this macOS, so nothing was clicked") }
            try await Task.sleep(for: .milliseconds(20))
            for click in 1...count {
                _ = Reach.mouse(down, point, to: aim, right: right, clicks: click)
                try await Task.sleep(for: .milliseconds(30))
                _ = Reach.mouse(up, point, to: aim, right: right, clicks: click)
                if click < count { try await Task.sleep(for: .milliseconds(70)) }
            }
            target = aim.pid
            return "clicked\(what(element)) in \(name(aim.pid))"
        case .drag(let start, let finish):
            let from = start.whole, to = finish.whole
            guard let aim = try find(from).aim, Reach.mouse(.leftMouseDown, from, to: aim) else { throw Issue("its own cursor cannot drag that") }
            for i in 1...20 {
                try await Task.sleep(for: .milliseconds(14))
                let f = CGFloat(i) / 20
                let at = CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f).whole
                _ = Reach.mouse(.leftMouseDragged, at, to: aim)
                pointer.show(at: at)
            }
            try await Task.sleep(for: .milliseconds(30))
            _ = Reach.mouse(.leftMouseUp, to, to: aim)
            target = aim.pid
            return "dragged in \(name(aim.pid))"
        case .type(let text):
            guard let pid = keyboard else { throw Issue("no app to type into") }
            for character in text {
                try Task.checkCancellation()
                if character == "\n" { Reach.key(36, [], to: pid) }
                else if character == "\t" { Reach.key(48, [], to: pid) }
                else { Reach.key(0, [], text: String(character), to: pid) }
                try await Task.sleep(for: .milliseconds(2))
            }
            target = pid
            return "typed into \(name(pid))"
        case .key(let keys):
            guard let combo = KeyCombo(keys) else { throw Issue("unknown key “\(keys)”") }
            guard let pid = keyboard else { throw Issue("no app to send the key to") }
            Reach.key(combo.code, combo.flags, to: pid)
            target = pid
            return "sent to \(name(pid))"
        case .scroll(let raw, let dx, let dy):
            let point = raw.whole
            guard let aim = try find(point).aim else { throw Issue("its own cursor cannot scroll that") }
            for _ in 0..<max(min(max(abs(dx), abs(dy)), 30), 1) {
                guard Reach.wheel(point, to: aim, dx: Int32(-dx.signum() * 120), dy: Int32(-dy.signum() * 120)) else { throw Issue("its own cursor is unavailable on this macOS") }
                try await Task.sleep(for: .milliseconds(8))
            }
            target = aim.pid
            return "scrolled in \(name(aim.pid))"
        case .openURL(let url):
            guard NSWorkspace.shared.open(url) else { throw Issue("could not open \(url.absoluteString.prefix(80))") }
            target = nil
            return "opened"
        case .openApp(let name):
            let apps = InstalledApp.catalog
            target = nil
            if let exact = apps.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                try await Self.open(exact.url)
                return "opened \(exact.name)"
            }
            if await Self.launch(name) { return "opened" }
            // A short spoken name such as “Chrome” for “Google Chrome”.
            guard let close = apps.filter({ $0.name.localizedCaseInsensitiveContains(name) }).min(by: { $0.name.count < $1.name.count }) else {
                throw Issue("no app named “\(name)”. Installed: " + apps.map(\.name).prefix(150).joined(separator: ", "))
            }
            try await Self.open(close.url)
            return "opened \(close.name)"
        case .wait(let seconds):
            try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            return "waited"
        case .confirm, .done: return "done"
        }
    }

    private static func launch(_ name: String) async -> Bool {
        await withCheckedContinuation { done in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { done.resume(returning: $0.terminationStatus == 0) }
            do { try process.run() } catch { done.resume(returning: false) }
        }
    }

    private nonisolated static func open(_ app: URL) async throws {
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

private extension CGPoint {
    var whole: CGPoint { CGPoint(x: x.rounded(), y: y.rounded()) }
}

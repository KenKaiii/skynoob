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

    static let keyNames = keys.keys.sorted()
    private static let common = [
        "select_all": "cmd+a", "cut": "cmd+x", "copy": "cmd+c", "paste": "cmd+v", "paste_and_match_style": "cmd+shift+alt+v",
        "undo": "cmd+z", "redo": "cmd+shift+z", "find": "cmd+f", "find_next": "cmd+g", "find_previous": "cmd+shift+g",
        "back": "cmd+[", "forward": "cmd+]", "refresh": "cmd+r", "homepage": "cmd+shift+h",
        "close_tab": "cmd+w", "reopen_tab": "cmd+shift+t", "minimize": "cmd+m", "fullscreen": "ctrl+cmd+f",
        "zoom_in": "cmd+=", "zoom_out": "cmd+-", "zoom_reset": "cmd+0", "shift_tab": "shift+tab", "top": "cmd+up", "bottom": "cmd+down",
        "play_pause": "space", "seek_back": "left", "seek_forward": "right",
        "save": "cmd+s", "close_window": "cmd+w", "new_window": "cmd+n", "new_tab": "cmd+t", "next_tab": "ctrl+tab", "previous_tab": "ctrl+shift+tab"
    ]
    // Only app-directed bindings: never send a system-wide keyboard event to the active session.
    private static let focus = ["focus_application_window": (27, "cmd+`"), "focus_toolbar": (10, "ctrl+f5"), "focus_floating_window": (11, "ctrl+f6")]
    static let names = (Array(common.keys) + Array(focus.keys)).sorted().joined(separator: ", ")

    init?(_ text: String) {
        let name = text.lowercased().replacingOccurrences(of: " ", with: "_")
        if let (id, standard) = Self.focus[name] {
            let settings = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
            self.init(binding: settings?[String(id)] as? [String: Any], standard: standard)
            return
        }
        let spec = Self.common[name] ?? text.lowercased().replacingOccurrences(of: " ", with: "")
        var parts = spec.split(separator: "+").map(String.init)
        if spec.hasSuffix("+") { parts.append("plus") }
        guard let last = parts.popLast(), let code = Self.keys[last] else { return nil }
        var flags = CGEventFlags()
        for part in parts {
            guard let flag = Self.modifiers[part] else { return nil }
            flags.insert(flag)
        }
        self.init(code: code, flags: flags)
    }

    init?(held name: String) {
        let codes: [UInt64: CGKeyCode] = [CGEventFlags.maskCommand.rawValue: 55, CGEventFlags.maskShift.rawValue: 56,
                                         CGEventFlags.maskAlternate.rawValue: 58, CGEventFlags.maskControl.rawValue: 59, CGEventFlags.maskSecondaryFn.rawValue: 63]
        if let flag = Self.modifiers[name.lowercased()], let code = codes[flag.rawValue] { self.init(code: code, flags: flag) }
        else if let code = Self.keys[name.lowercased()] { self.init(code: code, flags: []) }
        else { return nil }
    }
    static func flags(_ names: String) throws -> CGEventFlags {
        var result = CGEventFlags()
        for name in names.lowercased().split(separator: "+") {
            guard let flag = modifiers[String(name)] else { throw Issue("Unknown modifier") }
            result.insert(flag)
        }
        return result
    }
    init?(binding: [String: Any]?, standard: String) {
        guard let binding else { self.init(standard); return }
        guard binding["enabled"] as? Bool == true else { return nil }
        guard let value = binding["value"] as? [String: Any] else { self.init(standard); return }
        guard let parts = value["parameters"] as? [Int], parts.count == 3, (0...127).contains(parts[1]), parts[2] >= 0 else { return nil }
        self.init(code: CGKeyCode(parts[1]), flags: CGEventFlags(rawValue: UInt64(parts[2])))
    }
    private init(code: CGKeyCode, flags: CGEventFlags) { self.code = code; self.flags = flags }
}

extension AXUIElement {
    static func checkedAttribute<T>(_ value: CFTypeRef, as type: T.Type) -> T? {
        // Swift casts alone don't distinguish Core Foundation objects returned by other apps.
        if type == AXUIElement.self, CFGetTypeID(value) != AXUIElementGetTypeID() { return nil }
        if type == AXValue.self, CFGetTypeID(value) != AXValueGetTypeID() { return nil }
        return value as? T
    }
    package func attr<T>(_ key: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success, let value else { return nil }
        return Self.checkedAttribute(value, as: T.self)
    }
    package var bounds: CGRect? {
        guard let position: AXValue = attr(kAXPositionAttribute), let size: AXValue = attr(kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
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
    /// Marks an event as the agent's own, so it is never taken for the owner's.
    package nonisolated static let eventTag: Int64 = 0x534B59
    // Not in the public headers. Without the window-local position another app's controls ignore a posted click.
    @TaskLocal static var deliver: @MainActor @Sendable (CGEvent, pid_t) -> Bool = { event, pid in
        guard pid > 0, pid != getpid() else { return false }
        WindowInput.post(event, to: pid)
        return true
    }
    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setWindowLocation: SetWindowLocation? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation").map { unsafeBitCast($0, to: SetWindowLocation.self) }
    private static let system: AXUIElement = {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        return system
    }()

    package static func element(at point: CGPoint) -> AXUIElement? {
        var found: AXUIElement?
        return AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success ? found : nil
    }
    package static func owner(at point: CGPoint) -> pid_t? {
        element(at: point).map { HostedControl($0)?.pid ?? owner($0) }
    }
    package static func owner(_ element: AXUIElement) -> pid_t {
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
        // A floating window can have no AX hit. Never click through it to a normal window behind it.
        let hit = wanted == nil ? WindowKey.hit(at: point) : nil
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != me, let id = row[kCGWindowNumber as String] as? Int64,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: raw), bounds.contains(point),
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            if let wanted { if pid == wanted { return Aim(pid: pid, window: id, bounds: bounds) } }
            else if let hit, Int64(hit) == id { return Aim(pid: pid, window: id, bounds: bounds) }
        }
        return nil
    }

    static func mouse(_ type: CGEventType, _ point: CGPoint, to aim: Aim, right: Bool = false, clicks: Int = 1, flags: CGEventFlags = []) -> Bool {
        let middle = type == .otherMouseDown || type == .otherMouseUp
        guard let setWindowLocation, let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                                        mouseCursorPosition: point, mouseButton: middle ? .center : right ? .right : .left) else { return false }
        event.flags = flags
        if type != .mouseMoved {
            event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
            event.setDoubleValueField(.mouseEventPressure, value: type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp ? 0 : 1)
        }
        return address(event, aim, point, setWindowLocation)
    }
    static func wheel(_ point: CGPoint, to aim: Aim, dx: Int32, dy: Int32, flags: CGEventFlags = []) -> Bool {
        guard let setWindowLocation, let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return false }
        event.location = point
        event.flags = flags
        return address(event, aim, point, setWindowLocation)
    }
    static func key(_ code: CGKeyCode, _ flags: CGEventFlags, text: String? = nil, to pid: pid_t, down: Bool? = nil, modifier: Bool = false, window: Int64? = nil) throws {
        for direction in down.map({ [$0] }) ?? [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: direction) else { throw Issue("could not create the key event") }
            if modifier { event.type = .flagsChanged }
            if let window, let field = CGEventField(rawValue: 51) { event.setIntegerValueField(field, value: window) }
            event.flags = flags
            if let text { event.keyboardSetUnicodeString(stringLength: text.utf16.count, unicodeString: Array(text.utf16)) }
            event.setIntegerValueField(.eventSourceUserData, value: Reach.eventTag)
            guard deliver(event, pid) else { throw Issue("Key delivery failed") }
        }
    }
    private static func address(_ event: CGEvent, _ aim: Aim, _ point: CGPoint, _ setWindowLocation: SetWindowLocation) -> Bool {
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(aim.pid))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: aim.window)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: aim.window)
        // Undocumented window-addressing fields; AppKit and Chromium both need them to route the event to the right view.
        if let field = CGEventField(rawValue: 51) { event.setIntegerValueField(field, value: aim.window) }
        if let field = CGEventField(rawValue: 58) { event.setIntegerValueField(field, value: 1) }
        setWindowLocation(event, CGPoint(x: point.x - aim.bounds.minX, y: point.y - aim.bounds.minY))
        event.setIntegerValueField(.eventSourceUserData, value: Reach.eventTag)
        return deliver(event, aim.pid)
    }

    /// What takes an accessibility press at a point: menus, the Dock and other system chrome answer that, not a posted click.
    static func taker(of action: String, at point: CGPoint, from element: AXUIElement) -> AXUIElement? {
        var current = element
        for _ in 0..<5 {
            if actions(current).contains(action) { return current }
            guard let parent: AXUIElement = current.attr(kAXParentAttribute) else { break }
            current = parent
        }
        return control(at: point, near: element, action: action)
    }
    /// Whether a switch is on; nil for anything that is not one.
    static func isOn(_ element: AXUIElement) -> Bool? {
        guard [kAXCheckBoxRole, kAXRadioButtonRole, "AXSwitch"].contains(text(element, kAXRoleAttribute)) else { return nil }
        return element.attr(kAXValueAttribute)
    }
    /// What a click can choose at a point: a switch, a tab or a row of a list, and whether it is chosen now. Nil for anything else.
    static func choice(_ element: AXUIElement?) -> (part: AXUIElement, on: Bool, row: Bool)? {
        var part = element
        for _ in 0..<5 {
            guard let current = part else { return nil }
            AXUIElementSetMessagingTimeout(current, 0.1)
            if let on = isOn(current) { return (current, on, false) }
            if text(current, kAXRoleAttribute) == kAXRowRole { return (current.attr(kAXSelectedAttribute) as Bool?).map { (current, $0, true) } }
            part = current.attr(kAXParentAttribute)
        }
        return nil
    }
    /// What pressing a switch did to it. One that joins or starts something can read off for a while, and a second press would call that off.
    nonisolated static func change(from before: Bool?, to after: Bool?, row: Bool = false) -> String {
        guard let before, let after else { return "" }
        if row { return after ? before ? "; it was selected already" : "; it is now selected" : before ? "; it is no longer selected" : "; it does not read as selected" }
        let was = before ? "on" : "off", now = after ? "on" : "off"
        return before != after ? "; it was \(was) and now reads \(now)"
            : "; it was \(was) and still reads \(now): it may need a few seconds, and pressing it again may undo this press"
    }

    /// The smallest control of the same window that takes `action` and has the point inside it. System panels often answer a hit
    /// with the words or the picture on a row, which are beside its button and not within it.
    static func control(at point: CGPoint, near element: AXUIElement, action: String) -> AXUIElement? {
        var top = element
        for _ in 0..<20 {
            guard text(top, kAXRoleAttribute) != kAXWindowRole, let parent: AXUIElement = top.attr(kAXParentAttribute),
                  text(parent, kAXRoleAttribute) != kAXApplicationRole else { break }
            top = parent
        }
        var queue = [top], next = 0, best: (element: AXUIElement, area: CGFloat)?
        let end = Marks.now + 0.25
        while next < queue.count, next < 400, Marks.now < end {
            let current = queue[next]
            next += 1
            queue += current.attr(kAXChildrenAttribute) ?? []
            guard let box = current.bounds, box.contains(point), box.width * box.height < best?.area ?? .infinity, actions(current).contains(action) else { continue }
            best = (current, box.width * box.height)
        }
        return best?.element
    }
}

package enum OwnerInput: Equatable {
    case stop, takeover(pid_t), movement(pid_t)

    @MainActor package static func read(_ event: NSEvent, local: Bool = false, owner: @MainActor (CGPoint) -> pid_t? = Reach.owner(at:)) -> Self? {
        let raw = event.cgEvent
        guard raw?.getIntegerValueField(.eventSourceUserData) != Reach.eventTag else { return nil }
        if event.type == .keyDown, event.keyCode == 53 { return .stop }
        guard !local else { return nil }
        let destination = raw.flatMap { pid_t(exactly: $0.getIntegerValueField(.eventTargetUnixProcessID)) }.flatMap { $0 > 0 ? $0 : nil }
        switch event.type {
        case .keyDown:
            // A key held across an app switch isn't a new press in that app.
            guard !event.isARepeat, let pid = destination ?? NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
            return .takeover(pid)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .mouseMoved:
            guard let point = raw?.location, let pid = owner(point) ?? destination ?? Reach.aim(at: point, element: nil)?.pid else { return nil }
            return event.type == .mouseMoved ? .movement(pid) : .takeover(pid)
        default: return nil
        }
    }
}

/// Carries out one move with the agent's own cursor: input goes straight to the app under the point, the hardware cursor is never touched.
/// It never decides whether a move is allowed. When a move cannot be delivered this way it fails; it does not fall back to the real cursor.
@MainActor package final class Hands: Acting {
    private let pointer = AgentPointer()
    private lazy var input = HeldInput(pointer)
    private var lastAim: Aim?
    package var heldState: String { input.status }
    package func releaseInputs() { input.releaseAll() }
    /// The app the agent last worked in; typing and keys go there.
    private var destinationPID: pid_t?
    private var opening: ((NSRunningApplication) -> Bool)?
    package private(set) var target: pid_t? {
        get { destinationPID ?? opening.flatMap { NSWorkspace.shared.runningApplications.first(where: $0)?.processIdentifier } }
        set { destinationPID = newValue; opening = nil }
    }
    func changeTask(to pid: pid_t?) {
        rest()
        target = pid; lastAim = nil
    }
    /// Experiment, off unless asked for: see `Snap`.
    private let snap: Bool
    private let cursor: Bool
    private var previewing = false
    private let pause: Pause
    /// Whether typing is read back, and where the last of it began.
    private let proofs: Bool
    private var proof: Proof?
    var prove: @MainActor (pid_t, CGPoint?) -> Proof? = { Proof(in: $0, clicked: $1) }
    /// Where the last click went, and in which app: the field typed into, when the app does not say which one that is.
    private var clicked: (pid: pid_t, point: CGPoint)?
    /// The wait after each typed character, in seconds.
    private let stroke: Double
    /// Whether long text goes in a few letters at a time, and the apps where that came out wrong.
    private let bunch: Bool
    private var single = Set<pid_t>(), bunched: pid_t?
    /// When the last shortcut or scroll will have been taken in, and more input may follow it.
    private var clear = 0.0
    /// Input is going out: what was read off the screen before it no longer counts.
    package var acted: ((_ next: Bool) -> Void)?
    package init(snap: Bool = false, cursor: Bool = true, brisk: Bool = true, keys: Double = 0.5, proofs: Bool = false, bunch: Bool = false) {
        self.bunch = bunch; self.snap = snap; self.cursor = cursor; self.proofs = proofs; pause = Pause(exact: brisk); stroke = keys / 1000
    }
    private func gap(_ seconds: Double) async throws {
        if pause.exact { clear = Marks.now + seconds } else { try await pause(seconds) }
    }
    private func cleared() async throws { try await pause(clear - Marks.now) }
    /// Keeps a hover alive: pages hide what the cursor revealed when it stops moving.
    private var resting: Task<Void, Never>?
    package func rest() {
        opening = nil
        releaseInputs(); resting?.cancel(); resting = nil; previewing = false; pointer.hide()
    }

    package func preview(_ point: CGPoint?) {
        guard cursor, !input.dragging else { return }
        if let point { pointer.show(at: point.whole) }
        else if previewing { pointer.hide() }
        previewing = point != nil
    }

    private var keyboard: pid_t? {
        if let aim = input.aim { return aim.pid }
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

    private func find(_ point: CGPoint) throws -> (aim: Aim?, element: AXUIElement?, hosted: HostedControl?) {
        let element = Reach.element(at: point)
        let hosted = element.flatMap(HostedControl.init)
        let aim = Reach.aim(at: point, element: hosted?.window ?? element)
        guard aim != nil || element != nil else { throw Issue("nothing is there to act on") }
        if let aim { lastAim = aim }
        target = hosted?.pid ?? aim?.pid ?? element.map(Reach.owner)
        if !previewing || pointer.position != point { pointer.show(at: point) }
        previewing = false
        return (aim, element, hosted)
    }
    /// System chrome and menus take an accessibility press; ordinary app content takes posted events.
    private func pressable(_ element: AXUIElement?, aim: Aim?) -> Bool {
        guard let element else { return false }
        let role = Reach.text(element, "AXRole")
        if role.hasPrefix("AXMenu") || role.hasPrefix("AXDock") { return true }
        guard let aim else { return true }
        return NSRunningApplication(processIdentifier: aim.pid)?.activationPolicy != .regular
    }

    /// One character at a time, with spaces joined to a neighbour: macOS can take a space sent alone for the second of two and type a full stop.
    nonisolated static func pieces(_ text: String) -> [String] {
        var pieces = [String](), spaces = ""
        func settle() {
            if !spaces.isEmpty {
                if let last = pieces.last, last != "\n", last != "\t" { pieces[pieces.count - 1] += spaces } else { pieces.append(spaces) }
            }
            spaces = ""
        }
        for character in text {
            if character == " " { spaces.append(character); continue }
            if character == "\n" || character == "\t" { settle(); pieces.append(String(character)); continue }
            pieces.append(spaces + String(character)); spaces = ""
        }
        settle()
        return pieces
    }

    /// From the 41st letter on, a few at a time: a web page works on every keystroke, so a long message took seconds to land.
    nonisolated static func bunches(_ pieces: [String], typed: Int) -> [String] {
        var bunches = [String](), count = typed
        for piece in pieces {
            let lone = piece == "\n" || piece == "\t"
            if !lone, count >= 40, let last = bunches.last, last != "\n", last != "\t", last.utf16.count + piece.utf16.count <= 16 {
                bunches[bunches.count - 1] += piece
            } else { bunches.append(piece) }
            count += piece.count
        }
        return bunches
    }

    package func typist() throws -> TypeText {
        guard let pid = keyboard, let app = NSRunningApplication(processIdentifier: pid) else { throw Issue("no app to type into") }
        resting?.cancel(); resting = nil
        target = pid
        let receipt = "typed into \(name(pid))"
        let editor = input.aim == nil ? HostedControl.editor(in: pid) : nil
        let input = self.input, token = input.epoch, pause = self.pause, stroke = self.stroke
        var begun = false, count = 0
        proof = nil; bunched = nil
        return { [weak self] text in
            try input.check(token)
            try await self?.cleared()
            // Only now has a shortcut before it, such as select all, moved the caret.
            if !begun, let self, proofs { proof = prove(pid, clicked?.pid == pid ? clicked?.point : nil) }
            begun = true
            self?.acted?(true)
            defer { self?.acted?(false) }
            guard !app.isTerminated else { throw Issue("the app being typed into closed") }
            if let editor {
                guard editor.attr(kAXFocusedAttribute) == true,
                      AXUIElementSetAttributeValue(editor, kAXSelectedTextAttribute as CFString, text as CFString) == .success else {
                    throw Issue("the focused field did not take the text")
                }
                return receipt
            }
            var pieces = Self.pieces(text)
            // Only where it can be read back, so that an app which takes one letter of each few is found out.
            if let self, bunch, proof != nil, !single.contains(pid) {
                let whole = pieces.count
                pieces = Self.bunches(pieces, typed: count)
                if pieces.count < whole { bunched = pid }
            }
            count += text.count
            for piece in pieces {
                try input.check(token)
                if piece == "\n" { try Reach.key(36, input.flags, to: pid, window: input.aim?.window) }
                else if piece == "\t" { try Reach.key(48, input.flags, to: pid, window: input.aim?.window) }
                else { try Reach.key(0, input.flags, text: piece, to: pid, window: input.aim?.window) }
                try await pause(stroke)
            }
            return receipt
        }
    }

    package func misread(_ text: String) async -> String? {
        defer { proof = nil; bunched = nil }
        guard let reads = await proof?.differs(from: text) else { return nil }
        if let bunched { single.insert(bunched) }
        return reads
    }

    package func perform(_ move: Move) async throws -> String {
        try Task.checkCancellation()
        let token = input.epoch
        if case .wait = move {} else {
            try await cleared()
            acted?(true)
        }
        defer { acted?(false) }
        do { return try await deliver(move) }
        catch { if token == input.epoch { releaseInputs() }; throw error }
    }
    private func deliver(_ move: Move) async throws -> String {
        if case .wait = move {} else { resting?.cancel(); resting = nil }
        if let aim = input.aim {
            target = aim.pid
            try input.begin(aim)
            switch move {
            case .hover(let point) where input.dragging: try await input.path([point]); return "dragged"
            case .click(let at, let right, let count): return try await gesture([at.whole], right: right, count: count)
            case .scroll(let at, let dx, let dy): return try scroll(at.whole, dx: dx, dy: dy, modifiers: [])
            case .openURL, .openApp: releaseInputs()
            case .hover(let at) where !aim.bounds.contains(at), .glide(let at, _, _) where !aim.bounds.contains(at): throw Issue("Outside held window")
            default: break
            }
        }
        let token = input.epoch
        switch move {
        case .hover(let raw):
            let point = raw.whole
            let (found, element, _) = try find(point)
            guard let aim = found else { throw Issue("its own cursor cannot hover there") }
            if input.aim != nil { try input.begin(aim) }
            // Arrive with a little movement: pages react to the cursor moving, not to where it sits.
            for offset in [6, 3, 1, 0] {
                guard Reach.mouse(.mouseMoved, CGPoint(x: point.x - CGFloat(offset), y: point.y), to: aim, flags: input.flags) else {
                    throw Issue("its own cursor is unavailable on this macOS")
                }
                try await pause(0.012)
                try input.check(token)
            }
            if input.aim != nil { return "hovering" }
            resting = Task { [weak self] in
                var nudge: CGFloat = 1
                for _ in 0..<30 {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled, let self else { return }
                    _ = Reach.mouse(.mouseMoved, CGPoint(x: point.x + nudge, y: point.y), to: aim)
                    if !self.previewing { self.pointer.show(at: point) }
                    nudge = -nudge
                }
            }
            return "hovering\(what(element)) in \(name(aim.pid))"
        case .click(let raw, let right, let count):
            var point = raw.whole, shifted = ""
            if snap, let better = Snap.nearby(point) {
                shifted = " (the point given, \(Int(point.x)),\(Int(point.y)), was on nothing; moved \(Int(hypot(better.x - point.x, better.y - point.y))) points onto the one control beside it)"
                point = better
            }
            let (aim, element, hosted) = try find(point)
            if let hosted {
                let destination = "\(what(element)) in \(name(hosted.pid))"
                if let delivery = try hosted.click(right: right, count: count) {
                    pointer.press(); pointer.release()
                    target = hosted.pid
                    let gesture = right ? "right-click" : count == 2 ? "double-click" : "click"
                    let check = delivery == .unconfirmed ? "; no reply from the control, check the next picture" : ""
                    return "sent a \(gesture)" + destination + shifted + check
                }
            }
            if pressable(element, aim: aim), let element {
                let action = right ? "AXShowMenu" : "AXPress"
                if let taker = Reach.taker(of: action, at: point, from: element) {
                    let before = right ? nil : Reach.isOn(taker), result = AXUIElementPerformAction(taker, action as CFString)
                    // A lost reply does not mean nothing happened. A click sent after it could undo the press.
                    if [.success, .cannotComplete, .attributeUnsupported].contains(result) {
                        pointer.press(); pointer.release()
                        target = Reach.owner(taker)
                        var after = before == nil ? nil : Reach.isOn(taker)
                        for _ in 0..<4 where before != nil && after == before {
                            try await pause(0.04)
                            after = Reach.isOn(taker)
                        }
                        return "pressed\(what(taker)) in \(name(Reach.owner(taker)))" + shifted + Reach.change(from: before, to: after)
                            + (result == .success ? "" : "; no reply from the control, check the next picture")
                    }
                }
            }
            guard let aim else { throw Issue("its own cursor cannot reach that, so nothing was clicked") }
            let place = what(element), before = proofs && !right && count == 1 ? Reach.choice(element) : nil
            _ = try await gesture([point], right: right, count: count, target: aim)
            clicked = (aim.pid, point)
            guard let before else { return "clicked\(place) in \(name(aim.pid))" + shifted }
            // The app takes the click in its own time. A page that is replaced by it has nothing left to read.
            var after = before.row ? before.part.attr(kAXSelectedAttribute) as Bool? : Reach.isOn(before.part)
            for _ in 0..<5 where after == before.on && !(before.row && before.on) {
                try await pause(0.03)
                after = before.row ? before.part.attr(kAXSelectedAttribute) as Bool? : Reach.isOn(before.part)
            }
            return "clicked\(place) in \(name(aim.pid))" + shifted + Reach.change(from: before.on, to: after, row: before.row)
        case .drag(let start, let finish): return try await gesture([start.whole, finish.whole])
        case .type(let text): return try await typist()(text)
        case .key(let keys):
            guard let combo = KeyCombo(keys) else { throw Issue("unknown key “\(keys)”") }
            guard let pid = keyboard else { throw Issue("no app to send the key to") }
            target = pid
            if input.aim == nil, combo == KeyCombo("select_all"), let editor = HostedControl.editor(in: pid) {
                try HostedControl.selectAll(in: editor)
                return "selected the text in \(name(pid))"
            }
            let background = !combo.flags.isEmpty && NSWorkspace.shared.frontmostApplication?.processIdentifier != pid
            try Reach.key(combo.code, combo.flags.union(input.flags), to: pid, window: input.aim?.window)
            // A shortcut needs a moment to be taken in: a character typed in the same instant can be lost or read as part of it.
            if !combo.flags.isEmpty { try await gap(0.04) }
            return "sent to \(name(pid))" + (background ? " in the background; check the next picture because the app may ignore shortcuts there" : "")
        case .scroll(let raw, let dx, let dy):
            let point = raw.whole
            let (found, _, hosted) = try find(point)
            guard let aim = found else { throw Issue("its own cursor cannot scroll that") }
            let x = Int32(-dx.signum() * Move.pointsPerNotch), y = Int32(-dy.signum() * Move.pointsPerNotch)
            let ticks = max(min(max(abs(dx), abs(dy)), 30), 1)
            if try hosted?.scroll(dx: -Int(x) * ticks, dy: -Int(y) * ticks) == true {
                target = aim.pid
                return "scrolled in \(name(aim.pid))"
            }
            for tick in 1...ticks {
                guard Reach.wheel(point, to: aim, dx: x, dy: y) else { throw Issue("its own cursor is unavailable on this macOS") }
                if tick < ticks { try await pause(0.008) } else { try await gap(0.008) }
                try input.check(token)
            }
            return "scrolled in \(name(aim.pid))"
        case .glide(let raw, let dx, let dy):
            let point = raw.whole
            let (found, _, hosted) = try find(point)
            guard let aim = found else { throw Issue("its own cursor cannot scroll that") }
            if input.aim != nil { try input.begin(aim) }
            if input.aim == nil, try hosted?.scroll(dx: dx, dy: dy) == true {
                target = aim.pid
                return "scrolled in \(name(aim.pid))"
            }
            // The whole distance in small moves, the way a trackpad sends it, so the app scrolls exactly that far.
            let moves = max(1, min(60, max(abs(dx), abs(dy)) / 48))
            for index in 1...moves {
                let x = dx * index / moves - dx * (index - 1) / moves, y = dy * index / moves - dy * (index - 1) / moves
                guard Reach.wheel(point, to: aim, dx: Int32(-x), dy: Int32(-y), flags: input.flags) else { throw Issue("its own cursor is unavailable on this macOS") }
                if index < moves { try await pause(0.006) } else { try await gap(0.006) }
                try input.check(token)
            }
            return "scrolled in \(name(aim.pid))"
        case .openURL(let url):
            target = nil
            if let app = NSWorkspace.shared.urlForApplication(toOpen: url) { opening = { $0.bundleURL == app } }
            defer { if token == input.epoch { opening = nil } }
            guard let taker = try? await Self.open(address: url) else { throw Issue("could not open “\(url.absoluteString.prefix(80))”") }
            try input.check(token)
            target = taker
            return "opened"
        case .openApp(let name):
            let apps = InstalledApp.catalog
            target = nil
            func launch(_ app: InstalledApp) async throws -> String {
                opening = { $0.bundleURL == app.url }
                let pid = try await Self.open(app.url)
                try input.check(token)
                target = pid
                return "opened \(app.name)"
            }
            defer { if token == input.epoch { opening = nil } }
            if let exact = apps.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return try await launch(exact) }
            opening = { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }
            let launched = await Self.launch(name)
            try input.check(token)
            if launched { destinationPID = target; return "opened" }
            // A short spoken name such as “Chrome” for “Google Chrome”.
            guard let close = apps.filter({ $0.name.localizedCaseInsensitiveContains(name) }).min(by: { $0.name.count < $1.name.count }) else {
                throw Issue("no app named “\(name)”. Installed: “" + apps.map(\.name).prefix(150).joined(separator: ", ") + "”")
            }
            return try await launch(close)
        case .wait(let seconds):
            try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            return "waited"
        case .seek, .read: throw Issue("reading the screen while scrolling is not available; scroll and note what you see yourself")
        case .tool(let call):
            if call.name == .inspect { return try inspect(call.arguments.string("op")) }
            return try await advanced(call)
        case .ink: throw Issue("Annotations belong to the screen overlay")
        case .note: return "noted"
        case .remember, .recall, .resume: throw Issue("Memory belongs to the current session")
        case .unread: throw Issue("that is not a whole command")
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

    private nonisolated static func open(_ app: URL) async throws -> pid_t {
        try await NSWorkspace.shared.openApplication(at: app, configuration: .init()).processIdentifier
    }
    private nonisolated static func open(address: URL) async throws -> pid_t {
        try await NSWorkspace.shared.open(address, configuration: .init()).processIdentifier
    }
}

extension CGPoint {
    var whole: CGPoint { CGPoint(x: x.rounded(), y: y.rounded()) }
}

extension Hands {
    private func destination(_ point: CGPoint) throws -> Aim {
        if let held = input.aim {
            guard held.bounds.contains(point) else { throw Issue("Outside the held window") }
            pointer.show(at: point)
            return held
        }
        guard let aim = try find(point).aim else { throw Issue("No window at that point") }
        return aim
    }
    private func inspect(_ op: String) throws -> String {
        guard let pid = keyboard, target == nil || target == pid else { throw Issue("Keyboard target unavailable") }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let field: AXUIElement = app.attr(kAXFocusedUIElementAttribute) else { throw Issue("No accessible focused control") }
        if op == "selection" {
            guard let text: String = field.attr(kAXSelectedTextAttribute) else { throw Issue("Selection unavailable") }
            return text.isEmpty ? "No selection" : text
        }
        guard op == "focus" else { throw Issue("Use selection or focus") }
        var details = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXValueAttribute].compactMap { key -> String? in
            let text = Reach.text(field, key)
            return text.isEmpty ? nil : key + ": " + text.clipped(512)
        }
        if let enabled: Bool = field.attr(kAXEnabledAttribute) { details.append(enabled ? "enabled" : "disabled") }
        if let bounds = field.bounds { details.append("Mac points: " + NSStringFromRect(bounds)) }
        guard !details.isEmpty else { throw Issue("Focused control details unavailable") }
        return details.joined(separator: "; ")
    }
    private func advanced(_ call: ToolCall) async throws -> String {
        let args = call.arguments, op = try args.string("op")
        let modifiers = try KeyCombo.flags(args["modifiers"] == nil ? "" : args.string("modifiers"))
        let button = try args["button"] == nil ? "left" : args.string("button")
        if op == "click", button == "middle" {
            let point = try call.point(args["at"]).whole
            let aim = try destination(point)
            target = aim.pid
            let flags = input.flags.union(modifiers)
            guard Reach.mouse(.otherMouseDown, point, to: aim, flags: flags) else { throw Issue("Middle button down failed") }
            pointer.press(); pointer.release()
            guard Reach.mouse(.otherMouseUp, point, to: aim, flags: flags) else { throw Issue("Middle button up failed") }
            return "middle-clicked in " + name(aim.pid)
        }
        guard button == "left" || button == "right" else { throw Issue("Unknown button") }
        let right = button == "right"
        switch op {
        case "volume": return try OutputVolume.apply(args.string("change"))
        case "release": releaseInputs(); guard input.reason.isEmpty else { throw Issue(input.reason) }
        case "keydown", "keyup":
            guard let pid = keyboard, let aim = input.aim ?? (lastAim?.pid == pid ? lastAim : nil) ?? Aim.window(pid) else { throw Issue("No keyboard target window") }
            target = pid
            try input.begin(aim)
            try input.key(args.string("key"), down: op == "keydown")
        case "up": try input.up(right)
        case "move", "drag":
            guard let raw = args["path"] as? [Any], (1...1024).contains(raw.count) else { throw Issue("Expected a path of 1–1024 points") }
            let path = try raw.map { try call.point($0).whole }
            if op == "move" { try await input.path(path) }
            else {
                guard path.count > 1 else { throw Issue("Drag needs at least two points") }
                return try await gesture(path, right: right, modifiers: modifiers)
            }
        case "click", "long", "down", "scroll":
            let point = try call.point(args["at"]).whole
            if op == "scroll" { return try scroll(point, dx: args.integer("dx", default: 0), dy: args.integer("dy", default: 0), modifiers: modifiers) }
            let ms = op == "long" ? try args.integer("ms") : 30
            guard (1...15_000).contains(ms) else { throw Issue("Use 1–15000 milliseconds") }
            return try await gesture([point], right: right, modifiers: modifiers, duration: op == "down" ? nil : ms)
        default: throw Issue("Unknown input operation")
        }
        return input.status.isEmpty ? "released" : input.status
    }
    private func gesture(_ path: [CGPoint], right: Bool = false, count: Int = 1, modifiers: CGEventFlags = [],
                         duration: Int? = 30, target existing: Aim? = nil) async throws -> String {
        let point = path[0], token = input.epoch, aim = try existing ?? destination(point)
        target = aim.pid
        guard Reach.mouse(.mouseMoved, point, to: aim, flags: input.flags.union(modifiers)) else { throw Issue("Could not reach the window") }
        try await pause(path.count > 1 ? pointer.arrival : 0.02)
        for click in 1...count {
            try input.check(token)
            try input.begin(aim)
            try input.down(point, right: right, modifiers: modifiers, count: click)
            guard let duration else { return input.status }
            if path.count > 1 { try await input.path(Array(path.dropFirst())) }
            try await pause(Double(duration) / 1000)
            try input.check(token)
            try input.up(right)
            if click < count { try await pause(0.07) }
        }
        return "sent gesture to " + name(aim.pid)
    }
    private func scroll(_ point: CGPoint, dx: Int, dy: Int, modifiers: CGEventFlags) throws -> String {
        guard (-30...30).contains(dx), (-30...30).contains(dy) else { throw Issue("Scroll up to 30 notches") }
        let aim = try destination(point)
        target = aim.pid
        try input.post(.wheel(point, Int32(-dx * Move.pointsPerNotch), Int32(-dy * Move.pointsPerNotch)), aim, input.flags.union(modifiers))
        return "scrolled in " + name(aim.pid)
    }
}

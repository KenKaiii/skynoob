import Foundation

// The action vocabulary is shared. Models differ only in how they locate things on screen.
struct DecisionActions {
    static let early = [
        "click": "Left-click one visible thing", "hover": "Rest the pointer on a visible thing to reveal controls or a preview",
        "scroll_up": "Scroll up", "scroll_down": "Scroll down", "scroll_left": "Scroll left", "scroll_right": "Scroll right",
        "think": "Hand over for judgment, comparison, calculation, uncertainty, writing, missing context, confirmation, files, skills, memory, tools or an unlisted action"
    ]
    static let shortcuts: [String: String] = [
        "back": "Go back in history", "forward": "Go forward in history", "refresh": "Reload the current view", "homepage": "Open the home page",
        "new_tab": "New tab", "close_tab": "Close current tab", "reopen_tab": "Reopen last closed tab", "next_tab": "Next tab", "previous_tab": "Previous tab",
        "new_window": "New window", "close_window": "Close window", "minimize": "Minimize window", "fullscreen": "Toggle full screen",
        "select_all": "Select all", "copy": "Copy selection", "cut": "Cut selection", "paste": "Paste", "paste_and_match_style": "Paste matching style",
        "undo": "Undo", "redo": "Redo", "save": "Save", "find": "Open Find", "find_next": "Next match", "find_previous": "Previous match",
        "zoom_in": "Zoom in", "zoom_out": "Zoom out", "zoom_reset": "Reset zoom",
        "return": "Press Return", "escape": "Press Escape", "tab": "Press Tab", "shift_tab": "Reverse Tab", "space": "Press Space",
        "delete": "Backspace or Delete", "forwarddelete": "Forward Delete", "up": "Up arrow", "down": "Down arrow", "left": "Left arrow", "right": "Right arrow",
        "pageup": "Page up", "pagedown": "Page down", "home": "Home key", "end": "End key", "top": "Jump to top", "bottom": "Jump to bottom",
        "play_pause": "Toggle playback in a focused player with Space", "seek_back": "Seek backward with the left arrow", "seek_forward": "Seek forward with the right arrow"
    ]
    static let pointer = [
        "double_click": "Double-click", "right_click": "Right-click", "middle_click": "Middle-click", "modifier_click": "Click with a keyboard modifier",
        "drag": "Drag from source to destination", "long_press": "Long press then release", "mouse_down": "Hold left mouse button at target",
        "right_down": "Hold right mouse button at target", "mouse_up": "Release left button", "right_up": "Release right button",
        "release": "Release all held input", "key_down": "Hold a key or modifier", "key_up": "Release a held key or modifier",
        "key": "Press another key or keyboard combination, not typing text", "copy_region": "Copy a visible region as an image to the clipboard",
        "volume_up": "Raise Mac output volume a step", "volume_down": "Lower Mac output volume a step", "mute": "Mute Mac output", "unmute": "Unmute Mac output",
        "wait": "Wait for a short duration, not a scheduled check"
    ]
    static let keys: [String: String] = {
        let keys = KeyCombo.keyNames + ["cmd", "ctrl", "alt", "shift", "fn"]
        var result = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ("k\($0.offset)", $0.element) })
        result["none"] = "Not a key operation or key not listed"
        return result
    }()
    static let modifiers: [String: String] = {
        var result = ["none": "No modifiers"]
        let names = ["cmd", "shift", "alt", "ctrl", "fn"]
        for mask in 1..<(1 << names.count) {
            let parts = names.indices.filter { mask & (1 << $0) != 0 }.map { names[$0] }
            result[parts.joined(separator: "_")] = parts.joined(separator: "+")
        }
        return result
    }()
    static let distances = Dictionary(uniqueKeysWithValues: (1...30).map { ("n\($0)", "\($0) notches") })
    static let durations = [100, 250, 500, 750, 1000, 1500, 2000, 2500, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10000]
    static let supplemental: [String: [String: any Sendable]] = {
        func question(_ prompt: String, _ choices: [String: String]) -> [String: any Sendable] {
            ["type": "choice", "instructions": "For the single next operation in userRequest: " + prompt, "criteria": choices]
        }
        var times = Dictionary(uniqueKeysWithValues: durations.map { ("ms\($0)", "\($0) milliseconds") })
        times["none"] = "Unspecified or not listed"
        return ["key": question("Which single key goes down, comes up or is pressed? For shortcuts exclude modifiers. Otherwise none.", keys),
                "modifiers": question("Which modifiers accompany the key or click? Otherwise none.", modifiers),
                "duration": question("Duration of a wait or long press? Otherwise none.", times)]
    }()

    let addresses: [String: URL]
    let operations: [String: String]
    init(_ turn: Turn, hasApps: Bool, during: Bool = false, told: Bool = true) {
        var actions = Self.early
        if hasApps { actions["open_app"] = "Open or switch to a named app" }
        if turn.speaking, !during { operations = actions; addresses = [:]; return }
        actions.merge(Self.shortcuts) { _, value in value }
        actions.merge(Self.pointer) { _, value in value }
        if turn.speaking {
            actions["listen"] = "Do nothing yet: every step they have said in full so far is already done, or the words still to come could change what the next one acts on"
        }
        if !turn.speaking && !turn.done.isEmpty && !turn.newGoal && turn.since == nil { actions["done"] = told ? "Everything requested is already finished and nothing is left to tell them. Never for a question or anything they want to know: that is think" : "Everything requested is already finished" }
        addresses = Self.links(in: turn.goal)
        if !addresses.isEmpty { actions["open_url"] = "Open a literal address from userRequest" }
        operations = actions
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static func links(in request: String) -> [String: URL] {
        guard let detector else { return [:] }
        var addresses = [String: URL]()
        for match in detector.matches(in: request, range: NSRange(request.startIndex..., in: request)) {
            guard let range = Range(match.range, in: request), let url = Reply.address(String(request[range])), url.host != nil else { continue }
            addresses["url\(addresses.count)"] = url
            if addresses.count == 254 { break }
        }
        return addresses
    }

    func addParameters(to questions: inout [String: Any]) {
        var distance = Self.distances
        distance["none"] = "Not scrolling, or no distance specified (default five)"
        questions["distance"] = ["type": "choice", "instructions": "How many notches should the next scroll in userRequest move?", "criteria": distance]
        if operations["key"] != nil {
            for (name, question) in Self.supplemental { questions[name] = question }
        }
        if !addresses.isEmpty {
            var options = addresses.mapValues(\.absoluteString)
            options["none"] = "Not opening an address or unclear"
            questions["url"] = ["type": "choice", "instructions": "Choose the exact address the user wants to open now, otherwise none.", "criteria": options]
        }
    }
}

extension DecisionActions {
    static func resolve(_ action: String, in shot: Shot, point: (String) -> CGPoint?, region: () -> CGRect?,
                        distance: String?, parameter: (String) -> String?) -> Step? {
        func input(_ op: String, _ args: [String: Any] = [:]) -> Step {
            var arguments = args
            arguments["op"] = op
            return Step(.tool(ToolCall("input", arguments, shot: shot)), note: action.replacingOccurrences(of: "_", with: " "))
        }
        func timing(default ms: Int) -> Int? {
            guard let choice = parameter("duration") else { return nil }
            if choice == "none" { return ms }
            return durations.first { choice == "ms\($0)" }
        }
        if shortcuts[action] != nil { return Step(.key(action)) }
        switch action {
        case "click", "right_click", "double_click":
            guard let at = point("source") else { return nil }
            return Step(.click(at, right: action == "right_click", count: action == "double_click" ? 2 : 1), note: "Clicking")
        case "hover":
            guard let at = point("source") else { return nil }
            return Step(.hover(at), note: "Hovering")
        case "drag":
            guard let from = point("source"), let to = point("drop") else { return nil }
            return Step(.drag(from, to), note: "Dragging")
        case "scroll_down", "scroll_up", "scroll_left", "scroll_right":
            guard let at = point("source"), let distance else { return nil }
            let amount = distance == "none" ? 5 : Int(distance.dropFirst())
            guard let amount, distance == "none" || distances[distance] != nil else { return nil }
            let dx = action == "scroll_right" ? amount : action == "scroll_left" ? -amount : 0
            let dy = action == "scroll_down" ? amount : action == "scroll_up" ? -amount : 0
            return Step(.scroll(at, dx: dx, dy: dy), note: "Scrolling")
        case "key", "key_down", "key_up":
            guard let id = parameter("key"), id != "none", let key = keys[id] else { return nil }
            if action != "key" { return input(action == "key_down" ? "keydown" : "keyup", ["key": key]) }
            guard let flags = parameter("modifiers"), let prefix = modifiers[flags] else { return nil }
            let combo = flags == "none" ? key : prefix + "+" + key
            guard KeyCombo(combo) != nil else { return nil }
            return Step(.key(combo))
        case "mouse_up", "right_up": return input("up", ["button": action == "right_up" ? "right" : "left"])
        case "release": return input("release")
        case "volume_up", "volume_down", "mute", "unmute": return input("volume", ["change": action])
        case "middle_click", "modifier_click", "mouse_down", "right_down", "long_press":
            guard let at = point("source"), let pair = shot.pixels(at) else { return nil }
            if action == "middle_click" { return input("click", ["at": pair, "button": "middle"]) }
            if action == "modifier_click" {
                guard let flags = parameter("modifiers"), flags != "none", let value = modifiers[flags] else { return nil }
                return input("click", ["at": pair, "modifiers": value])
            }
            if action == "long_press" {
                guard let ms = timing(default: 750) else { return nil }
                return input("long", ["at": pair, "ms": ms])
            }
            return input("down", ["at": pair, "button": action == "right_down" ? "right" : "left"])
        case "copy_region":
            guard let area = region()?.intersection(shot.bounds), area.width >= 10, area.height >= 10,
                  let a = shot.pixels(area.origin), let b = shot.pixels(CGPoint(x: area.maxX, y: area.maxY)) else { return nil }
            return Step(.tool(ToolCall("copy_region", ["region": [a, b]], shot: shot)))
        case "wait":
            guard let ms = timing(default: 500) else { return nil }
            return Step.delay(ms: Double(ms))
        default: return nil
        }
    }
}

private extension Shot {
    // ToolCall.point adds half a pixel to the coordinate when returning to Mac points.
    func pixels(_ point: CGPoint) -> [Double]? {
        guard !bounds.isEmpty, width > 0, height > 0 else { return nil }
        return [(point.x - bounds.minX) * Double(width) / bounds.width - 0.5, (point.y - bounds.minY) * Double(height) / bounds.height - 0.5]
    }
}

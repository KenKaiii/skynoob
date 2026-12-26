import AppKit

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

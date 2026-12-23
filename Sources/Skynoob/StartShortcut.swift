import AppKit
import Carbon.HIToolbox

/// The keys that start listening from any app, and stop whatever is going on, like the button on the orb.
enum StartShortcut: String, CaseIterable {
    case controlShiftSpace = "control-shift-space", controlSpace = "control-space", optionSpace = "option-space", off
    var title: String {
        switch self {
        case .controlShiftSpace: "Control-Shift-Space"
        case .controlSpace: "Control-Space"
        case .optionSpace: "Option-Space"
        case .off: "Off"
        }
    }
    /// Short enough for the end of a menu row.
    var keys: String {
        switch self {
        case .controlShiftSpace: "⌃⇧Space"
        case .controlSpace: "⌃Space"
        case .optionSpace: "⌥Space"
        case .off: "Off"
        }
    }
    /// One keycap each, or none when it is off.
    var caps: [String] {
        guard self != .off else { return [] }
        let signs = keys.prefix { !$0.isLetter }
        return signs.map { String($0) } + [String(keys.dropFirst(signs.count))]
    }
    var modifiers: Int {
        switch self {
        case .controlShiftSpace: controlKey | shiftKey
        case .controlSpace: controlKey
        case .optionSpace: optionKey
        case .off: 0
        }
    }
    static func chosen(_ defaults: UserDefaults) -> Self { defaults.string(forKey: "startShortcut").flatMap(Self.init) ?? .controlShiftSpace }
}

/// Holds one system-wide shortcut. It needs no permission, and the keys never reach the app in front.
@MainActor final class HotKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let pressed: () -> Void
    init(pressed: @escaping () -> Void) { self.pressed = pressed }

    /// False when macOS would not give the shortcut.
    @discardableResult func use(_ shortcut: StartShortcut) -> Bool {
        if let key { UnregisterEventHotKey(key) }
        key = nil
        guard shortcut != .off else { return true }
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, owner in
                guard let owner else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated { Unmanaged<HotKey>.fromOpaque(owner).takeUnretainedValue().pressed() }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return false }
        }
        let id = EventHotKeyID(signature: 0x534B_594E, id: 1)
        return RegisterEventHotKey(UInt32(kVK_Space), UInt32(shortcut.modifiers), id, GetApplicationEventTarget(), 0, &key) == noErr
    }
}

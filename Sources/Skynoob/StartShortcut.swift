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

/// Holds one system-wide shortcut. It needs no permission, and the keys never reach the app in front. Each one needs a number of its own.
@MainActor final class HotKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let number: UInt32
    private let pressed: () -> Void
    init(_ number: UInt32, pressed: @escaping () -> Void) { self.number = number; self.pressed = pressed }

    /// False when macOS would not give the shortcut.
    @discardableResult func use(_ shortcut: StartShortcut) -> Bool {
        release()
        return shortcut == .off || hold(kVK_Space, modifiers: shortcut.modifiers)
    }
    func release() {
        if let key { UnregisterEventHotKey(key) }
        key = nil
    }
    @discardableResult func hold(_ code: Int, modifiers: Int = 0) -> Bool {
        guard key == nil else { return true }
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, owner in
                var id = EventHotKeyID()
                guard let owner, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                                   MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
                let number = id.id
                return MainActor.assumeIsolated {
                    let shortcut = Unmanaged<HotKey>.fromOpaque(owner).takeUnretainedValue()
                    // Every shortcut hears every press, so one that belongs to another is passed on.
                    guard shortcut.number == number else { return OSStatus(eventNotHandledErr) }
                    shortcut.pressed()
                    return noErr
                }
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return false }
        }
        let id = EventHotKeyID(signature: 0x534B_594E, id: number)
        return RegisterEventHotKey(UInt32(code), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &key) == noErr
    }
}

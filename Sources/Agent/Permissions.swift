import ApplicationServices
import AVFoundation

package enum Permissions {
    // Never enqueue another macOS authorization dialog behind an existing Settings grant.
    package static func canControl(_ check: (CFDictionary?) -> Bool = AXIsProcessTrustedWithOptions) -> Bool {
        check(["AXTrustedCheckOptionPrompt": false] as CFDictionary)
    }

    package static func canPost() -> Bool { CGPreflightPostEventAccess() }
    /// The Mac's own request to let this app control it, shown once by the setup; after that the owner changes it in Settings.
    package static func askControl() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    package static func screen(request: Bool = false, check: () -> Bool = CGPreflightScreenCaptureAccess,
                               prompt: () -> Bool = CGRequestScreenCaptureAccess) -> Bool {
        if check() { return true }
        return request && prompt() && check()
    }

    static func microphone(_ status: AVAuthorizationStatus, request: () async -> Bool) async -> Bool {
        switch status {
        case .authorized: true
        case .notDetermined: await request()
        default: false
        }
    }
}

/// The two permissions it can do nothing without. Both are lists in System Settings that an app can be dropped on.
package enum Need: String, CaseIterable, Sendable {
    case screen, control
    package var allowed: Bool { self == .screen ? Permissions.screen() : Permissions.canPost() }
    package var pane: String { self == .screen ? Doors.screen : Doors.control }
    package init?(pane: String) {
        guard let need = Self.allCases.first(where: { $0.pane == pane }) else { return nil }
        self = need
    }
    /// What `--allowed` prints, and how it is read back.
    package static func report(_ allowed: (Self) -> Bool = \.allowed) -> String { allCases.filter(allowed).map(\.rawValue).joined(separator: " ") }
    package static func read(_ report: String) -> Set<Self> { Set(report.split(whereSeparator: \.isWhitespace).compactMap { Self(rawValue: String($0)) }) }
}

/// Where the icon to drag waits: right under the list in the Settings window, or over that window's foot when there is no room below it.
package enum DropPlace {
    private static let sidebar: CGFloat = 232, gap: CGFloat = 12
    package static func under(_ window: CGRect, size: CGSize, in screen: CGRect) -> CGRect {
        let middle = (window.minX + (window.width > sidebar * 2 ? sidebar : 0) + window.maxX) / 2
        return CGRect(x: max(screen.minX + gap, min(middle - size.width / 2, screen.maxX - gap - size.width)).rounded(),
                      y: max(screen.minY + gap, window.minY - gap - size.height).rounded(), width: size.width, height: size.height)
    }
}

// Persist only the user's preference and whether we already asked. macOS owns the live grant.
package struct ScreenAccess {
    private let defaults: UserDefaults
    private let disabled = "screenCaptureDisabled"
    private let requested = "screenCaptureRequested"
    package init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    package func enabled(check: () -> Bool = CGPreflightScreenCaptureAccess) -> Bool {
        !defaults.bool(forKey: disabled) && check()
    }
    package func disable() { defaults.set(true, forKey: disabled) }
    package func enable() { defaults.set(false, forKey: disabled) }
    package func enable(allowRequest: Bool, check: () -> Bool = CGPreflightScreenCaptureAccess, prompt: () -> Bool = CGRequestScreenCaptureAccess) {
        guard allowRequest else { return }
        enable()
        guard !check(), !defaults.bool(forKey: requested) else { return }
        defaults.set(true, forKey: requested)
        _ = Permissions.screen(request: true, check: check, prompt: prompt)
    }
}

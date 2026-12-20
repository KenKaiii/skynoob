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
    package func enable(allowRequest: Bool, check: () -> Bool = CGPreflightScreenCaptureAccess, prompt: () -> Bool = CGRequestScreenCaptureAccess) {
        guard allowRequest else { return }
        defaults.set(false, forKey: disabled)
        guard !check(), !defaults.bool(forKey: requested) else { return }
        defaults.set(true, forKey: requested)
        _ = Permissions.screen(request: true, check: check, prompt: prompt)
    }
}

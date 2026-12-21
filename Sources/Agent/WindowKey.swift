import AppKit

struct WindowKey: Sendable, Equatable {
    let pid: pid_t
    let id: CGWindowID
    let bounds: CGRect
    var level: CGWindowLevel = 0

    static func visible() -> [WindowKey] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return visible(info)
    }
    static func visible(_ info: [[String: Any]]) -> [WindowKey] {
        // WindowServer's cursor sprite follows the pointer but never owns the target.
        let cursor = CGWindowLevelForKey(.cursorWindow)
        return info.compactMap { row in
            guard row[kCGWindowLayer as String] as? CGWindowLevel != cursor, let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw), !bounds.isEmpty,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return WindowKey(pid: pid, id: id, bounds: bounds, level: row[kCGWindowLayer as String] as? CGWindowLevel ?? 0)
        }
    }
    @MainActor static func hit(at point: CGPoint) -> CGWindowID? {
        let cocoa = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
        return CGWindowID(exactly: NSWindow.windowNumber(at: cocoa, belowWindowWithWindowNumber: 0))
    }
    static func desktop() -> [WindowKey] {
        visible().filter { $0.pid != getpid() }
    }
    func exposed(_ rect: CGRect, in windows: [WindowKey]) -> Bool {
        guard bounds.contains(rect), let i = windows.firstIndex(of: self) else { return false }
        return !windows[..<i].contains { $0.bounds.intersects(rect) }
    }
}

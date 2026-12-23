import AppKit
import QuartzCore

@MainActor protocol CursorSurface: Sendable {
    var position: CGPoint? { get }
    func show(at point: CGPoint)
    func visible(at point: CGPoint) -> Bool
}

/// The agent's own cursor: a small click-through window that follows the drawn cursor, so the hardware cursor stays where the owner left it.
@MainActor package final class AgentPointer: CursorSurface {
    private static let side: CGFloat = 240
    /// Above menus and what drops down from the menu bar, as a cursor is; the status bar's own level is below them.
    static let level = NSWindow.Level.screenSaver
    private var panel: NSPanel?
    private var cursor: CursorView?
    private var expiry: Task<Void, Never>?
    private(set) var position: CGPoint?
    private var stopped = false
    package init() {}

    private func overlay() -> (NSPanel, CursorView) {
        if let panel, let cursor { return (panel, cursor) }
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: Self.side, height: Self.side), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        panel.level = Self.level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        let cursor = CursorView(frame: CGRect(origin: .zero, size: panel.frame.size))
        cursor.place = { [weak panel] spot in
            // Whole points for the window, the remainder for the layer, so a slow glide stays smooth.
            let half = Self.side / 2, x = spot.x - half, y = CGDisplayBounds(CGMainDisplayID()).height - spot.y - half
            let origin = CGPoint(x: x.rounded(.down), y: y.rounded(.down))
            if let panel, panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            return CGPoint(x: half + x - origin.x, y: half + y - origin.y)
        }
        panel.contentView = cursor
        self.panel = panel
        self.cursor = cursor
        return (panel, cursor)
    }
    private var showing: Bool { panel?.isVisible == true }
    private func linger() {
        expiry?.cancel()
        // Long enough to still be there, and glide on, when the next step comes.
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            self?.hide()
        }
    }

    /// Glides to a point; the first time, or after hiding, it appears there.
    func show(at point: CGPoint) {
        guard !stopped, !Task.isCancelled else { return }
        let (window, cursor) = overlay()
        if !window.isVisible {
            cursor.restart(at: point)
            window.orderFrontRegardless()
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { cursor.reveal() }
        } else if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            cursor.restart(at: point)
        } else {
            let from = cursor.motion.location(at: CACurrentMediaTime()) ?? point
            cursor.feed(.move, at: point, duration: CursorMotion.travel(hypot(point.x - from.x, point.y - from.y)))
        }
        position = point
        linger()
    }
    /// Seconds until the cursor reaches where it was last sent.
    package var arrival: TimeInterval { showing ? max((cursor?.motion.arrival ?? 0) - CACurrentMediaTime(), 0) : 0 }
    /// The button going down where the cursor is.
    package func press() {
        guard showing, let position else { return }
        cursor?.feed(.down, at: position)
        linger()
    }
    /// The button coming up; a press and release in one place leaves a ring.
    package func release() {
        guard showing, let position else { return }
        cursor?.feed(.up, at: position)
        linger()
    }
    /// Carries what is held to a point.
    package func drag(to point: CGPoint) {
        guard showing, !stopped else { return }
        cursor?.feed(.drag, at: point)
        position = point
        linger()
    }
    func visible(at point: CGPoint) -> Bool {
        guard let panel, panel.isVisible, panel.ignoresMouseEvents else { return false }
        return position == point
    }
    package func hide() {
        expiry?.cancel()
        cursor?.halt()
        panel?.orderOut(nil)
        position = nil
    }
    package func stop() { stopped = true; hide() }
}

enum WindowInput {
    static var userBusy: Bool {
        !CGEventSource.flagsState(.hidSystemState).isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]) ||
            [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.hidSystemState, button: $0) }
    }

    static func mouse(_ type: CGEventType, point: CGPoint, window: WindowKey) -> CGEvent? {
        guard window.bounds.contains(point), let kind = NSEvent.EventType(rawValue: UInt(type.rawValue)) else { return nil }
        // For another process AppKit cannot resolve the NSWindow. Supply its top-left offset in the flipped event space.
        let local = CGPoint(x: point.x - window.bounds.minX, y: point.y - window.bounds.minY)
        let location = CGPoint(x: local.x, y: CGDisplayBounds(CGMainDisplayID()).height - local.y)
        guard let event = NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(window.id), context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)?.cgEvent,
              abs(event.location.x-local.x) < 0.0001, abs(event.location.y-local.y) < 0.0001 else { return nil }
        // Undo roundoff from AppKit's screen-height subtraction for fractional drag samples.
        event.location = local
        guard event.location == local else { return nil }
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.id))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.id))
        return event
    }

    static func post(_ event: CGEvent, to pid: pid_t) {
        guard pid > 0, pid != getpid() else { return }
        event.postToPid(pid)
    }
}

import AppKit

@MainActor protocol CursorSurface: Sendable {
    var position: CGPoint? { get }
    func show(at point: CGPoint)
    func visible(at point: CGPoint) -> Bool
}

@MainActor package final class AgentPointer: CursorSurface {
    private var panel: NSPanel?
    private var expiry: Task<Void, Never>?
    private(set) var position: CGPoint?
    private var stopped = false
    package init() {}

    private func overlay() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 36, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.contentView = Arrow(frame: CGRect(origin: .zero, size: panel.frame.size))
        self.panel = panel
        return panel
    }

    func show(at point: CGPoint) {
        guard !stopped, !Task.isCancelled else { return }
        let window = overlay()
        let origin = CGPoint(x: point.x - 3, y: CGDisplayBounds(CGMainDisplayID()).height - point.y - 37)
        window.setFrameOrigin(origin)
        if !window.isVisible { window.orderFrontRegardless() }
        position = point
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1300)) } catch { return }
            self?.hide()
        }
    }
    func visible(at point: CGPoint) -> Bool {
        guard let panel, panel.isVisible, panel.ignoresMouseEvents, position == point else { return false }
        return abs(panel.frame.minX + 3 - point.x) <= 1 && abs(CGDisplayBounds(CGMainDisplayID()).height - panel.frame.maxY + 3 - point.y) <= 1
    }
    package func hide() {
        expiry?.cancel()
        panel?.orderOut(nil)
        position = nil
    }
    package func stop() { stopped = true; hide() }

    private final class Arrow: NSView {
        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath()
            path.move(to: CGPoint(x: 3, y: 37))
            for (x,y) in [(5,10),(12,17),(19,4),(25,7),(18,20),(29,21)] {
                path.line(to: NSPoint(x: x, y: y))
            }
            path.close()
            path.lineJoinStyle = .round
            NSColor.white.setStroke(); path.lineWidth = 4; path.stroke()
            NSColor(srgbRed: 0.22, green: 0.92, blue: 0.76, alpha: 1).setFill(); path.fill()
            NSColor(srgbRed: 0.03, green: 0.15, blue: 0.18, alpha: 1).setStroke(); path.lineWidth = 1.8; path.stroke()
        }
    }
}

enum WindowInput {
    static var userBusy: Bool {
        !CGEventSource.flagsState(.hidSystemState).intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty ||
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

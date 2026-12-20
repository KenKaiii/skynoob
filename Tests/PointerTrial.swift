import AppKit
import Synchronization

// Non-activating child: no HID posts, no real application as a target, no screen capture.
@MainActor private final class Board: NSView {
    private var dragging = false
    private var pressed = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let at = event.locationInWindow
        pressed = hypot(at.x - 85, at.y - 105) < 25
        dragging = hypot(at.x - 210, at.y - 105) < 25
    }
    override func mouseDragged(with event: NSEvent) {
        if dragging { print("drag"); fflush(stdout) }
    }
    override func mouseUp(with event: NSEvent) {
        let x = event.locationInWindow.x
        if pressed && abs(x-85)<25 { print("click") }
        if dragging { print(abs(x-375)<15 ? "drop" : "cancel") }
        pressed = false
        dragging = false
        fflush(stdout)
    }
    override func draw(_ dirty: NSRect) {
        NSColor(srgbRed: 0.06, green: 0.1, blue: 0.14, alpha: 1).setFill()
        bounds.fill()
        ("Skynoob · Pointer trial" as NSString).draw(at: NSPoint(x: 24, y: 164), withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.boldSystemFont(ofSize: 16)])
        for (x, title) in [(85, "Click"), (210, "Drag"), (375, "Drop")] {
            let path = NSBezierPath(ovalIn: CGRect(x: x-24, y: 81, width: 48, height: 48))
            NSColor.systemTeal.setStroke(); path.lineWidth = 2; path.stroke()
            (title as NSString).draw(at: NSPoint(x: x-16, y: 38), withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 14)])
        }
    }
}

@MainActor @main struct PointerTrial {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await run(); exit(0) } catch { print("Trial stopped:", error.localizedDescription); exit(1) }
        }
        app.run()
    }
    static func run() async throws {
        if CommandLine.arguments.contains("--child") {
            guard let area = NSScreen.main?.visibleFrame else { throw Issue("No main display") }
            let left = NSEvent.mouseLocation.x > area.midX
            let panel = NSPanel(contentRect: CGRect(x: left ? area.minX+20 : area.maxX-490, y: area.minY+40, width: 460, height: 210),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "Skynoob Pointer Trial"
            panel.setAccessibilityLabel(panel.title)
            panel.contentView = Board(frame: CGRect(origin: .zero, size: panel.frame.size))
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true
            panel.orderFrontRegardless()
            print(panel.windowNumber); fflush(stdout)
            try await Task.sleep(for: .seconds(18))
            panel.orderOut(nil)
            return
        }
        guard CommandLine.arguments.contains("--fixture"), Permissions.canPost(), !WindowInput.userBusy,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.UserNotificationCenter" else { throw Issue("Not available") }
        guard [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel].allSatisfy({
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) > 8
        }) else { throw Issue("User is busy") }
        let pipe = Pipe(), child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--child"]
        child.standardOutput = pipe
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let value = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
        try await Task.sleep(for: .milliseconds(350))
        guard let id = UInt32(value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let window = WindowKey.visible().first(where: { $0.id == id && $0.pid == child.processIdentifier }) else { throw Issue("Window missing") }
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pointer = AgentPointer()
        defer { pointer.stop() }
        let initial = NSEvent.mouseLocation
        var positions = Set<String>()
        var intersected = false
        let conflict = Mutex(false)
        let drags = Mutex(0)
        guard let ctx = CGContext(data: nil, width: 460, height: 210, bitsPerComponent: 8, bytesPerRow: 460, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let image = ctx.makeImage() else { throw Issue("Could not render pointer fixture") }
        let driver = VisualDesktop(io: .init(read: {
            Sight(key: window, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [1], image: image, windows: [window])
        }, matches: { _, _, _ in true }, safe: { _, point in
            guard !conflict.withLock({ $0 }), !WindowInput.userBusy, NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground,
                  WindowKey.visible().contains(window) else { return false }
            return await WindowKey.hit(at: point) == window.id
        }, post: { event, pid in
            precondition(pid == window.pid && event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag)
            WindowInput.post(event, to: pid)
            if event.type == .leftMouseDragged { drags.withLock { $0 += 1 } }
        }, pointer: pointer))
        let sample = Task {
            while !Task.isCancelled {
                let location = NSEvent.mouseLocation
                positions.insert(NSStringFromPoint(location))
                let hardware = CGPoint(x: location.x, y: CGDisplayBounds(CGMainDisplayID()).height-location.y)
                if let p = pointer.position, hypot(p.x-hardware.x, p.y-hardware.y)<3 { intersected = true }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        defer { sample.cancel() }
        func at(_ x: CGFloat) -> CGPoint { CGPoint(x: window.bounds.minX+x, y: window.bounds.midY) }
        for (input, x) in [(VisualStep.Input.hover, 85.0), (.click, 85.0), (.drag(at(375)), 210.0), (.drag(at(375)), 210.0)] {
            let point = at(x)
            let screen = try await driver.observe()
            let step = VisualStep(input: input, point: point, label: "trial", expected: .cursor, finishes: true)
            let cancelling = drags.withLock { $0 >= 20 }
            let stop = Task {
                if !cancelling { return }
                while !Task.isCancelled && drags.withLock({ $0 < 22 }) { try? await Task.sleep(for: .milliseconds(4)) }
                if !Task.isCancelled { conflict.withLock { $0 = true } }
            }
            defer { stop.cancel() }
            do {
                try await driver.perform(.interact(step), on: screen)
                guard !cancelling else { throw Issue("Missed conflict") }
                if input == .hover {
                    guard case .achieved = try await driver.assess(after: screen, action: .interact(step)), pointer.visible(at: point) else { throw Issue("Pointer not visible") }
                    print("Visible, non-key, click-through", id); fflush(stdout)
                    if CommandLine.arguments.contains("--view") {
                        for _ in 0..<12 {
                            pointer.show(at: point)
                            try await Task.sleep(for: .milliseconds(850))
                        }
                    }
                } else { _ = try await driver.assess(after: screen, action: .interact(step)) }
            } catch {
                guard cancelling && conflict.withLock({ $0 }) else { throw error }
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        let stayed = NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
        child.terminate()
        let receipts = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
        let effects = receipts.filter { $0 != "drag" }
        print("receipts", effects, "drag events", receipts.count-effects.count, "hardware positions", positions.count,
              "same endpoint", initial == NSEvent.mouseLocation, "agent crossed", intersected, "focus stable", stayed)
        guard effects == ["click", "drop", "cancel"], receipts.count >= 25, stayed, !intersected else { throw Issue("Unexpected effect or focus") }
    }
}

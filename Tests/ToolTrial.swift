import AppKit
import WebKit

@MainActor private final class Surface: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private func received(_ text: String) { print(text); fflush(stdout) }

@MainActor private final class Board: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.shift) { received("modified") }
        if event.locationInWindow.x > 160 { received("down") }
    }
    override func mouseDragged(with event: NSEvent) {
        if event.locationInWindow.y > 130 { received("bend") }
    }
    override func mouseUp(with event: NSEvent) {
        if event.locationInWindow.x > 300 { received("dropped") }
    }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) && event.scrollingDeltaY != 0 { received("wheel") }
    }
}

@MainActor private final class Page: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let signal = message.body as? String { received("web-" + signal) }
    }
}

@MainActor @main struct ToolTrial {
    static func main() {
        let app = NSApplication.shared
        // Even an accessory process can take focus while the disposable child launches.
        app.setActivationPolicy(.prohibited)
        Task {
            do {
                if CommandLine.arguments.contains("--child") { try await fixture() }
                else { try await run() }
                exit(0)
            } catch { print("Trial stopped:", error.localizedDescription); exit(1) }
        }
        app.run()
    }
    private static func fixture() async throws {
        guard let area = NSScreen.main?.visibleFrame else { throw Issue("No display") }
        let rect = CGRect(x: NSEvent.mouseLocation.x > area.midX ? area.minX + 24 : area.maxX - 444, y: area.minY + 48, width: 420, height: 360)
        let panel = Surface(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let board = Board(frame: CGRect(origin: .zero, size: rect.size))
        panel.contentView = board; panel.title = "Skynoob disposable input trial"; panel.level = .floating; panel.hidesOnDeactivate = false
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(Page(), name: "receipt")
        let web = WKWebView(frame: CGRect(x: 0, y: 180, width: 420, height: 180), configuration: config)
        board.addSubview(web)
        web.loadHTMLString("""
        <body style="height:900px">Disposable browser receipt
        <script>
        const report = text => window.webkit.messageHandlers.receipt.postMessage(text);
        addEventListener('mousedown',e=>{if(e.shiftKey) report('modified')});
        addEventListener('wheel',e=>{if(e.altKey && e.deltaY) report('wheel')});
        addEventListener('load',()=>report('ready'));
        </script>
        """, baseURL: nil)
        panel.orderFrontRegardless()
        received("window-\(panel.windowNumber)")
        try await Task.sleep(for: .seconds(25))
        panel.orderOut(nil)
    }
    private static func run() async throws {
        guard CommandLine.arguments.contains("--fixture"), Permissions.canPost(), !WindowInput.userBusy else { throw Issue("Not available") }
        let initial = NSEvent.mouseLocation, focus = NSWorkspace.shared.frontmostApplication?.processIdentifier
        print("Parent in focus at setup:", focus == getpid())
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: CommandLine.arguments[0]); process.arguments = ["--child"]; process.standardOutput = pipe
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) >= 0 else { throw Issue("Missing receipt pipe") }
        var data = Data()
        func collect(_ required: Set<String>) async throws -> Set<String> {
            var rows = Set<String>()
            let deadline = ContinuousClock.now + .seconds(6)
            repeat {
                var block = [UInt8](repeating: 0, count: 4096)
                let count = Darwin.read(fd, &block, block.count)
                if count > 0 {
                    data.append(contentsOf: block.prefix(count))
                    rows = Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
                    if rows.isSuperset(of: required) { return rows }
                }
                try await Task.sleep(for: .milliseconds(20))
            } while process.isRunning && ContinuousClock.now < deadline
            throw Issue("Missing independent receipts: " + required.subtracting(rows).sorted().joined(separator: ", "))
        }
        let ready = try await collect(["web-ready"])
        let pid = process.processIdentifier
        guard let raw = ready.first(where: { $0.hasPrefix("window-") }), let id = UInt32(raw.dropFirst(7)),
              let window = WindowKey.desktop().first(where: { $0.id == id && $0.pid == pid }) else { throw Issue("Missing disposable window") }
        let active = NSWorkspace.shared.frontmostApplication?.processIdentifier
        print("Fixture ready, focus unchanged:", active == focus, "parent:", active == getpid(), "child:", active == pid)
        let hands = Hands()
        let shot = Shot(jpeg: Data(), width: 420, height: 360, bounds: window.bounds)
        var moved = false
        let sample = Task {
            while !Task.isCancelled {
                if NSEvent.mouseLocation != initial || NSWorkspace.shared.frontmostApplication?.processIdentifier != focus { moved = true }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        defer { sample.cancel() }
        let post: @MainActor @Sendable (CGEvent, pid_t) -> Bool = { event, target in
            guard target == pid, process.isRunning else { print("Not the child PID"); return false }
            guard let field = CGEventField(rawValue: 51), event.getIntegerValueField(field) == Int64(id) else { print("Wrong window ID"); return false }
            guard event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag else { print("Missing agent tag"); return false }
            guard WindowKey.desktop().contains(window) else { print("Window moved"); return false }
            guard !WindowInput.userBusy, NSEvent.mouseLocation == initial else { print("Hardware in use"); return false }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard front == focus else { print("Focus changed. Parent:", front == getpid(), "child:", front == pid); return false }
            WindowInput.post(event, to: pid)
            return true
        }
        try await Reach.$deliver.withValue(post) {
            defer { hands.rest() }
            for line in [#"input {"op":"click","at":[70,240],"modifiers":"shift"}"#,
                         #"input {"op":"scroll","at":[75,240],"modifiers":"alt","dy":1}"#,
                         #"input {"op":"drag","path":[[180,300],[245,210],[340,300]]}"#,
                         #"input {"op":"click","at":[70,60],"modifiers":"shift"}"#,
                         #"input {"op":"scroll","at":[75,60],"modifiers":"alt","dy":1}"#] {
                try Task.checkCancellation()
                print("Testing", line)
                _ = try await hands.perform(.tool(.parse(line, shot: shot)))
                try await Task.sleep(for: .milliseconds(100))
            }
            _ = try await collect(["modified", "wheel", "down", "bend", "dropped", "web-modified", "web-wheel"])
        }
        guard !moved, NSEvent.mouseLocation == initial, NSWorkspace.shared.frontmostApplication?.processIdentifier == focus else { throw Issue("Focus or hardware cursor changed") }
        print("AppKit and WebKit receipts verified; focus and hardware cursor unchanged. Active monitors: \(ScreenLayout.current().monitors.count)")
    }
}

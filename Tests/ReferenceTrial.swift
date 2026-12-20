import AppKit
import WebKit

// Only the disposable child accepts input. Its receipt is not part of the screen observation.
@MainActor private final class Surface: NSObject, WKScriptMessageHandler {
    let window = NSWindow(contentRect: CGRect(x: 320, y: 230, width: 985, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
    func show() throws {
        window.title = "Reference trial"
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "receipt")
        let web = WKWebView(frame: CGRect(x: 25, y: 32, width: 925, height: 385), configuration: config)
        window.contentView?.addSubview(web)
        let names = ["Lagoon", "Rivers", "Valley", "Marsh", "Canyon", "Dunes"].shuffled()
        let cells = names.enumerated().map { i, name in
            "<section role='group' aria-label='Panel'><div>▷</div><h3><button aria-label='\(name) video 4 minutes' onclick='hit(\(i+1),this)'>\(name)</button></h3></section>"
        }.joined()
        web.loadHTMLString("""
        <style>main{display:grid;grid-template-columns:repeat(3,1fr);gap:15px}section{background:#ddd;padding:8px}h3{margin:2px}
        div{text-align:center;background:teal;color:white;font-size:44px;height:70px}button{font:18px system-ui;width:100%;padding:6px}aside{font:23px system-ui}</style>
        <main>\(cells)</main><aside></aside><script>function hit(i,el){document.querySelector('aside').innerText=el.ariaLabel;
        window.webkit.messageHandlers.receipt.postMessage('web '+i);}</script>
        """, baseURL: nil)
        let slots = Array(0..<4).shuffled()
        for (i, name) in ["Notifications", "Library", "Messages", "Tools"].enumerated() {
            let symbol = ["bell", "books.vertical", "message", "wrench"][i]
            guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: name),
                  let image = icon.withSymbolConfiguration(.init(pointSize: 30, weight: .regular)) else { throw Issue("Missing trial image") }
            let button = NSButton(image: image, target: self, action: #selector(hit(_:)))
            button.setAccessibilityLabel(name)
            button.setAccessibilityTitle(name)
            button.identifier = NSUserInterfaceItemIdentifier(name)
            button.bezelStyle = .regularSquare
            button.frame = CGRect(x: 80 + slots[i]*210, y: 520, width: 132, height: 77)
            window.contentView?.addSubview(button)
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func hit(_ sender: NSButton) {
        guard let name = sender.identifier?.rawValue else { print("Missing button identifier"); exit(1) }
        print(name); fflush(stdout)
        let field = NSTextField(labelWithString: name)
        field.font = .systemFont(ofSize: 32)
        field.sizeToFit()
        field.setFrameOrigin(CGPoint(x: 200, y: 443))
        window.contentView?.addSubview(field)
    }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if let receipt = message.body as? String { print(receipt); fflush(stdout) }
    }
}

@main @MainActor struct ReferenceTrial {
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--child") {
            app.setActivationPolicy(.regular)
            let surface = Surface()
            do { try surface.show() }
            catch { print("Trial stopped:", error.localizedDescription); exit(1) }
            Task { try? await Task.sleep(for: .seconds(60)); NSApp.terminate(nil) }
            withExtendedLifetime(surface) { app.run() }
        } else {
            app.setActivationPolicy(.accessory)
            Task {
                do { try await run(); exit(0) } catch { print("Trial stopped:", error.localizedDescription); exit(1) }
            }
            app.run()
        }
    }
    static func run() async throws {
        guard CommandLine.arguments.contains("--fixture"), Permissions.canControl(), Permissions.screen(), Permissions.canPost() else {
            throw Issue("Requires --fixture and existing grants")
        }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.UserNotificationCenter" else { throw Issue("System alert in front") }
        // ScreenFeed excludes its own app, which must have a window in the shareable content list.
        let panel = NSPanel(contentRect: CGRect(x: 12, y: 30, width: 22, height: 22), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let begin = now
        let model = Planner()
        try await model.prepare()
        let feed = ScreenFeed()
        feed.start()
        defer { feed.stop() }
        var interrupted = false
        var current: Loop?
        let events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                             .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        guard let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != VisualDesktop.eventTag else { return }
            MainActor.assumeIsolated { interrupted = true; current?.cancel() }
        }) else { throw Issue("No interrupt monitor") }
        defer { NSEvent.removeMonitor(monitor) }
        for round in 1...3 {
            let child = Process(), pipe = Pipe()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = ["--child"]
            child.standardOutput = pipe
            try child.run()
            defer { if child.isRunning { child.terminate() } }
            let pid = child.processIdentifier
            let driver = VisualDesktop(feed: feed, planner: model)
            let wait = now
            var ready = false
            while now - wait < 35 {
                guard !interrupted else { throw CancellationError() }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                   let view = try feed.latest(), view.key.pid == pid, view.blocks.count >= 5, !view.obstructed { ready = true; break }
                try await Task.sleep(for: .milliseconds(80))
            }
            guard ready else { throw Issue("No unobstructed fixture") }
            print("round", round, "ready ms", Int((now - (round == 1 ? begin : wait))*1000))
            var expected = [String]()
            for (phrase, receipt) in [("Click my notifications", "Notifications"), ("Click the first video", "web 1")] {
                guard !interrupted, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw Issue("Lost focus") }
                let pinned = Pinned(driver, pid: pid, mode: .reference)
                var done = false
                let loop = Loop(driver: pinned, planner: model, stability: .milliseconds(160), allowsReview: false, continuous: true) { if $0 == .verified { done = true } }
                current = loop
                defer { loop.cancel() }
                loop.start()
                let start = try await LiveTrial.speak(phrase, to: loop)
                while !done && !interrupted && now - start < 10 { try await Task.sleep(for: .milliseconds(25)) }
                guard !interrupted else { throw CancellationError() }
                print(phrase, "start ms", Int(start*1000), loop.stageTimings ?? "no speech")
                fflush(stdout)
                guard done, await pinned.events == 1 else { throw Issue("Unverified") }
                expected.append(receipt)
            }
            child.terminate()
            let actual = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
            print("oracle", actual)
            guard actual == expected else { throw Issue("Wrong receipt") }
        }
    }
}

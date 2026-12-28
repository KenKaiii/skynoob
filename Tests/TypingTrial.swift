import AppKit
import Network
import WebKit

/// Types a long message into a slow web message box in a disposable window, presses its Send button at once, and checks what was sent.
/// `.build/TypingTrial --fixture [--slow MS] [--quiet] [--single] [--rich] [--streamed] [--text WORDS] [--front | --brave]`. Nothing is posted to any process but the child.
/// `--front` puts the window in front as an ordinary app: only there does macOS look for two spaces in a row, and mix up letters if they are sent badly.
/// `--brave` starts a second Brave with an empty profile of its own in the background; `--rich` types into an editable page instead of a text box.
@MainActor private final class Box: NSPanel {
    // The window only believes it has the keyboard: macOS is never asked for it, so the owner's own typing stays where it is.
    nonisolated static let front = CommandLine.arguments.contains("--front")
    override var canBecomeKey: Bool { Self.front }
    override var canBecomeMain: Bool { Self.front }
    override var isKeyWindow: Bool { Self.front ? super.isKeyWindow : true }
    override var isMainWindow: Bool { Self.front ? super.isMainWindow : true }
}

@MainActor private final class ChildApp: NSApplication {
    weak var box: Box?
    override var keyWindow: NSWindow? { Box.front ? super.keyWindow : box }
    override var mainWindow: NSWindow? { Box.front ? super.mainWindow : box }
    override var isActive: Bool { Box.front ? super.isActive : true }
    // An app in the background may not say what has its focus: `--quiet` is that case.
    nonisolated override var accessibilityFocusedUIElement: Any? {
        if Box.front { return super.accessibilityFocusedUIElement }
        guard !CommandLine.arguments.contains("--quiet") else { return nil }
        nonisolated(unsafe) var found: Any?
        MainActor.assumeIsolated { found = box?.contentView?.accessibilityFocusedUIElement }
        return found
    }
    override func sendEvent(_ event: NSEvent) {
        if !Box.front, [.keyDown, .keyUp, .flagsChanged].contains(event.type), let box { box.sendEvent(event) } else { super.sendEvent(event) }
    }
}

private func received(_ text: String) { print(text); fflush(stdout) }

@MainActor private final class Page: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let signal = message.body as? String { received("web-" + signal) }
    }
}

/// The disposable window and what its page reports.
@MainActor private final class Surface {
    private(set) var pid: pid_t = 0
    private var rows = [String](), listener: NWListener?, process: Process?, folder: URL?
    var running: Bool { kill(pid, 0) == 0 }
    func count(_ start: String) -> Int { rows.count { $0.hasPrefix(start) } }

    func row(_ start: String, of seconds: Int = 14) async throws -> String {
        let deadline = ContinuousClock.now + .seconds(seconds)
        repeat {
            if let found = rows.first(where: { $0.hasPrefix(start) }) { return String(found.dropFirst(start.count)) }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        throw Issue("Missing receipt: " + start)
    }
    func close() {
        if pid > 0, running { kill(pid, SIGTERM) }
        listener?.cancel()
        guard let folder else { return }
        for _ in 0..<50 where running { usleep(100_000) }
        try? FileManager.default.removeItem(at: folder)
    }

    static func child(_ arguments: [String]) throws -> Surface {
        let surface = Surface(), process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: CommandLine.arguments[0])
        process.arguments = ["--child"] + arguments
        process.standardOutput = pipe
        try process.run()
        surface.process = process; surface.pid = process.processIdentifier
        Task { do { for try await line in pipe.fileHandleForReading.bytes.lines { surface.rows.append(line) } } catch { print("Lost the receipts:", error.localizedDescription) } }
        return surface
    }

    /// Its page comes from this process, so nothing of it leaves the Mac.
    static func brave(page: String) async throws -> Surface {
        let surface = Surface(), folder = URL.temporaryDirectory.appending(path: "skynoob-trial-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        surface.folder = folder
        try Data(#"{"brave":{"p3a":{"enabled":false,"notice_acknowledged":true},"stats":{"reporting_enabled":false}}}"#.utf8).write(to: folder.appending(path: "Local State"))
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .main)
            MainActor.assumeIsolated { surface.answer(connection, Data(), page) }
        }
        listener.start(queue: .main)
        surface.listener = listener
        for _ in 0..<100 where listener.port == nil || listener.port == 0 { try await Task.sleep(for: .milliseconds(20)) }
        guard let port = listener.port?.rawValue, port > 0 else { throw Issue("No local port") }
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        open.arguments = ["-g", "-n", "-a", "Brave Browser", "--args", "--user-data-dir=" + folder.path, "--no-first-run", "--no-default-browser-check", "--use-mock-keychain",
                          "--disable-background-networking", "--disable-component-update", "--disable-sync", "--window-size=460,340", "--app=http://127.0.0.1:\(port)/"]
            // The page says what is in it only once something has asked for that, as in a Brave that has been in use for a while.
            + (CommandLine.arguments.contains("--quiet") ? [] : ["--force-renderer-accessibility"])
        let known = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.brave.Browser").map(\.processIdentifier))
        try open.run()
        for _ in 0..<200 where surface.pid == 0 {
            try await Task.sleep(for: .milliseconds(50))
            surface.pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.brave.Browser").map(\.processIdentifier)
                .first { !known.contains($0) && arguments(of: $0).contains(folder.path) } ?? 0
        }
        guard surface.pid > 0 else { throw Issue("The second Brave did not start") }
        return surface
    }
    private static func arguments(of pid: pid_t) -> String {
        let list = Process(), pipe = Pipe()
        list.executableURL = URL(filePath: "/bin/ps")
        list.arguments = ["-ww", "-o", "command=", "-p", "\(pid)"]
        list.standardOutput = pipe
        guard (try? list.run()) != nil else { return "" }
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
    private func answer(_ connection: NWConnection, _ data: Data, _ page: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { more, _, ended, _ in
            MainActor.assumeIsolated {
                let data = data + (more ?? Data()), parts = data.split(separator: Data("\r\n\r\n".utf8), maxSplits: 1, omittingEmptySubsequences: false)
                let head = String(decoding: parts[0], as: UTF8.self), body = parts.count > 1 ? parts[1] : Data()
                let stated = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }?.dropFirst(15)
                let length = stated.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0
                guard parts.count > 1, body.count >= length else {
                    if ended || more == nil { connection.cancel() } else { self.answer(connection, data, page) }
                    return
                }
                let post = head.hasPrefix("POST /receipt")
                if post { self.rows.append("web-" + String(decoding: body, as: UTF8.self)) }
                let text = post || !head.hasPrefix("GET / ") ? "" : page
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n" + text
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}

@main @MainActor private enum TypingTrial {
    private static func value(_ name: String) -> String? {
        CommandLine.arguments.firstIndex(of: name).flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil }
    }
    static let message = value("--text") ?? "Please find a fix for a slow start of a report page, keep a copy of the filters people have already chosen, show plainly what is still loading, "
        + "and try again quietly when a request fails. The totals should never flash an old number, the export has to match what is on the screen, "
        + "and the notes under each row must survive a refresh. Write a test for every mistake you find, tell me which of them you could not reproduce, "
        + "and leave the release alone until I have read through all of it and said that it can go out."
    static var slow: Int { CommandLine.arguments.firstIndex(of: "--slow").flatMap { Int(CommandLine.arguments[$0 + 1]) } ?? 6 }

    static func main() {
        let child = CommandLine.arguments.contains("--child")
        let app = child ? ChildApp.shared : NSApplication.shared
        app.setActivationPolicy(child && Box.front ? .regular : .prohibited)
        Task {
            do {
                if child { try await fixture(app as? ChildApp) } else { try await run() }
                exit(0)
            } catch { print("Trial stopped:", (error as? Issue)?.message ?? error.localizedDescription); exit(1) }
        }
        app.run()
    }

    // Each letter costs the page some work, as in a chat app that draws itself again, and sending empties the box a little later.
    private static var page: String {
        let style = "position:absolute;left:10px;top:10px;width:390px;height:120px;overflow:auto"
        let rich = CommandLine.arguments.contains("--rich")
        return """
        <!doctype html><title>Skynoob disposable typing trial</title><body style="margin:0;font:13px system-ui">
        \(rich ? "<div contenteditable role=textbox aria-multiline=true style='\(style);border:1px solid'></div>" : "<textarea style='\(style)'></textarea>")
        <button style="position:absolute;left:300px;top:145px;width:100px;height:40px">Send</button>
        <label style="position:absolute;left:10px;top:150px"><input type=checkbox id=copy>Send me a copy</label>
        <script>
        const report = text => window.webkit?.messageHandlers ? window.webkit.messageHandlers.receipt.postMessage(text) : navigator.sendBeacon('/receipt', text);
        const box = document.querySelector('textarea,div'), key = box.value === undefined ? 'textContent' : 'value';
        const text = () => box[key].replaceAll('\\u00a0', ' ');
        box.addEventListener('input', () => { const end = performance.now() + \(slow); while (performance.now() < end); });
        document.querySelector('button').addEventListener('click', () => {
            report((document.querySelector('#copy').checked ? 'copy-' : 'plain-') + 'chosen');
            report('sent-' + text());
            setTimeout(() => { box[key] = ''; setTimeout(() => report('left-' + text()), 4500); }, 60);
        });
        addEventListener('load', () => report('ready'));
        </script>
        """
    }

    private static func fixture(_ app: ChildApp?) async throws {
        guard let app, let area = NSScreen.main?.visibleFrame else { throw Issue("No display") }
        let rect = CGRect(x: NSEvent.mouseLocation.x > area.midX ? area.minX + 24 : area.maxX - 444, y: area.minY + 48, width: 420, height: 200)
        let box = Box(contentRect: rect, styleMask: Box.front ? [.borderless] : [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        box.title = "Skynoob disposable typing trial"; box.level = .floating; box.hidesOnDeactivate = false
        app.box = box
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(Page(), name: "receipt")
        let web = WKWebView(frame: CGRect(origin: .zero, size: rect.size), configuration: config)
        box.contentView = web
        // Each letter costs the page some work, as in a chat app that draws itself again, and sending empties the box a little later.
        web.loadHTMLString(page, baseURL: nil)
        box.orderFrontRegardless()
        if Box.front { app.activate(ignoringOtherApps: true); box.makeKey() }
        box.makeFirstResponder(web)
        received("window-\(box.windowNumber)")
        try await Task.sleep(for: .seconds(20))
    }

    /// What the app says of its focus and of the field at a point: roles and lengths only.
    private static func look(_ pid: pid_t, _ point: CGPoint) {
        let app = AXUIElementCreateApplication(pid)
        func tell(_ name: String, _ part: AXUIElement?) {
            guard let part else { print(name, "nothing"); return }
            let range: AXValue? = part.attr(kAXSelectedTextRangeAttribute), value: String? = part.attr(kAXValueAttribute)
            var place = CFRange()
            if let range { AXValueGetValue(range, .cfRange, &place) }
            print(name, Reach.text(part, kAXRoleAttribute), "caret:", range == nil ? "none" : "\(place.location)", "letters:", value?.count ?? -1)
        }
        tell("focus:", app.attr(kAXFocusedUIElementAttribute))
        var found: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &found)
        tell("at the point (\(error.rawValue)):", found)
    }

    private static func run() async throws {
        guard CommandLine.arguments.contains("--fixture"), Permissions.canPost(), !WindowInput.userBusy else { throw Issue("Not available") }
        let owner = NSWorkspace.shared.frontmostApplication, focus = owner?.processIdentifier
        let brave = CommandLine.arguments.contains("--brave"), ahead = brave || Box.front
        let passed = CommandLine.arguments.filter { ["--quiet", "--rich", "--front"].contains($0) }
        let surface = try await brave ? Surface.brave(page: page) : Surface.child(["--slow", "\(slow)"] + passed)
        defer { surface.close() }
        _ = try await surface.row("web-ready")
        let pid = surface.pid
        var window: WindowKey?
        for _ in 0..<100 where window == nil {
            window = WindowKey.desktop().first { $0.pid == pid && $0.bounds.height > 150 }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let window else { throw Issue("Missing disposable window") }
        // A browser comes to the front as it starts and stays there for the test; the app that was there gets its place back at the end.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard front == (ahead ? pid : focus) else { throw Issue("Another app has the focus") }
        defer { if ahead, let home = owner?.bundleIdentifier { _ = try? Process.run(URL(filePath: "/usr/bin/open"), arguments: ["-b", home]) } }
        if Box.front { try await Task.sleep(for: .seconds(0.4)) }
        // A browser window has its own bar above the page.
        if brave { try await Task.sleep(for: .seconds(1.5)) }
        // Brave gives pages made-up window sizes, so the height of its title bar is written down here.
        let bar: CGFloat = brave ? 32 : 0
        if CommandLine.arguments.contains("--where") {
            print("window", window.bounds, "bar", bar, "windows", WindowKey.desktop().filter { $0.pid == pid }.map(\.bounds))
            let shot = try Process.run(URL(filePath: "/usr/sbin/screencapture"), arguments: ["-x", "-o", "-l\(window.id)", ".build/trial.png"])
            shot.waitUntilExit()
        }
        let hands = Hands(cursor: false, keys: value("--keys").flatMap(Double.init) ?? Tuning().keys, proofs: true, bunch: !CommandLine.arguments.contains("--single"))
        let post: @MainActor @Sendable (CGEvent, pid_t) -> Bool = { event, target in
            guard target == pid, surface.running, event.getIntegerValueField(.eventSourceUserData) == Reach.eventTag else { print("Not the disposable window"); return false }
            guard !WindowInput.userBusy else { print("The Mac is in use"); return false }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front else { print("The focus changed"); return false }
            WindowInput.post(event, to: pid)
            return true
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: window.bounds.minX + x, y: window.bounds.minY + bar + y) }
        try await Reach.$deliver.withValue(post) {
            defer { hands.rest() }
            _ = try await hands.perform(.click(at(200, 60), right: false, count: 1))
            _ = try await hands.perform(.key("cmd+a"))
            if CommandLine.arguments.contains("--where") { Self.look(pid, at(200, 60)) }
            let began = Marks.now
            if CommandLine.arguments.contains("--streamed") {
                // A word at a time, as a model writes it.
                let type = try hands.typist()
                var kept = ""
                for word in message.replacingOccurrences(of: " ", with: "\u{1} ").split(separator: "\u{1}") {
                    let part = Hands.ready(kept + word)
                    kept = part.later
                    _ = try await type(part.now)
                    try await Task.sleep(for: .milliseconds(Int.random(in: 0...6)))
                }
                _ = try await type(kept)
            } else { _ = try await hands.perform(.type(message)) }
            let typed = Marks.now
            let reads = await hands.misread(message)
            if CommandLine.arguments.contains("--where") { try await Task.sleep(for: .seconds(1)); Self.look(pid, at(200, 60)) }
            print("typed \(message.count) letters in \(Marks.ms(typed - began)) ms, read back in \(Marks.ms(Marks.now - typed)) ms:", reads ?? "nothing wrong")
            // Twice, so that it has to read both ways, and by its words, which are beside the box.
            for x in [17.0, 80, 17] { print(try await hands.perform(.click(at(x, 159), right: false, count: 1))) }
            _ = try await hands.perform(.click(at(350, 165), right: false, count: 1))
        }
        _ = try await surface.row("web-copy-chosen")
        let sent = try await surface.row("web-sent-"), left = try await surface.row("web-left-"), times = surface.count("web-sent-")
        print("sent \(sent.count) of \(message.count) letters, \(left.count) left in the box, \(message.count - sent.count - left.count) lost")
        guard sent == message, left.isEmpty, times == 1 else { throw Issue("The message was not sent once and whole (sent \(times) times)") }
        print("The whole message was sent, once.")
    }
}

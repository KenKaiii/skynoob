import AppKit
@preconcurrency import ScreenCaptureKit
import SwiftUI
import Synchronization
import WebKit

/// Input to an app that is not in front, in a disposable window: each thing takes one click and the app in front keeps the keys.
/// Run with `--fixture`, with nothing over the right edge of the screen that is meant to stay there.
@MainActor private final class Rows: NSObject, NSTableViewDataSource, NSTableViewDelegate, WKScriptMessageHandler {
    func numberOfRows(in tableView: NSTableView) -> Int { 3 }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        row == 2 ? NSButton(title: "rowbutton", target: self, action: #selector(pressed)) : NSTextField(labelWithString: row == 0 ? "row" : "refusing")
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { row != 1 }
    func tableViewSelectionDidChange(_ notification: Notification) { received("row") }
    @objc private func pressed() { received("rowbutton") }
    @objc func chosen(_ sender: NSPopUpButton) { received(sender.titleOfSelectedItem ?? "") }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let text = message.body as? String { received(text) }
    }
}

private struct Words: View {
    @State private var open = false
    var body: some View {
        HStack {
            Text("plain")
            Text("text").padding(8).onTapGesture { received("text") }
            Text("opener").padding(8).onTapGesture { open = true; received("opener") }
                .popover(isPresented: $open) { Text("inside").padding(20).onTapGesture { received("inside") } }
        }
    }
}

/// When the window last looked different.
private final class Changes: NSObject, SCStreamOutput, Sendable {
    let seen = Mutex<(mark: UInt64, times: [Double])>((0, []))
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let mark = sample.imageBuffer.map(Eyes.mark) else { return }
        seen.withLock { if $0.mark != mark { $0 = (mark, $0.times + [Marks.now]) } }
    }
}

private func received(_ text: String) { print(text); fflush(stdout) }

@MainActor @main struct BackgroundTrial {
    static func main() {
        let app = NSApplication.shared, child = CommandLine.arguments.contains("--child")
        app.setActivationPolicy(child ? .regular : .prohibited)
        Task {
            do {
                if child { try await fixture() } else { try await run() }
                exit(0)
            } catch { print("Trial stopped:", (error as? Issue)?.message ?? error.localizedDescription); exit(1) }
        }
        app.run()
    }

    private static func fixture() async throws {
        guard let area = NSScreen.main?.visibleFrame else { throw Issue("No display") }
        let place = CGRect(x: area.maxX - 264, y: area.minY + 48, width: 240, height: 330)
        let window = NSWindow(contentRect: place, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Disposable"
        let table = NSTableView(), rows = Rows(), scroll = NSScrollView(), config = WKWebViewConfiguration()
        table.addTableColumn(NSTableColumn(identifier: .init("only"))); table.headerView = nil; table.rowHeight = 30
        table.dataSource = rows; table.delegate = rows; scroll.documentView = table
        config.websiteDataStore = .nonPersistent(); config.userContentController.add(rows, name: "receipt")
        let web = WKWebView(frame: .zero, configuration: config), choices = NSPopUpButton()
        choices.addItems(withTitles: ["choices", "second"]); choices.target = rows; choices.action = #selector(Rows.chosen)
        let page = NSStackView(views: [scroll, NSHostingView(rootView: Words()), choices, web])
        web.loadHTMLString("""
        <body style="margin:0"><a href="#" onclick="say('link')">link</a><br><br><button onclick="menu.hidden=false">menu</button>
        <div id="menu" hidden onclick="say('item')">item</div><p onmouseenter="say('hovered')">hovered</p>
        <script>const say = text => webkit.messageHandlers.receipt.postMessage(text); onblur = () => { menu.hidden = true }</script>
        """, baseURL: nil)
        page.orientation = .vertical; page.distribution = .fill; window.contentView = page
        scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
        web.heightAnchor.constraint(equalToConstant: 130).isActive = true
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(20))
        withExtendedLifetime(rows) { window.orderOut(nil) }
    }

    private static func find(_ name: String, in app: AXUIElement) -> CGRect? {
        var queue = [app], next = 0
        while next < queue.count, next < 800 {
            let element = queue[next]
            next += 1
            if [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].contains(where: { Reach.text(element, $0) == name }) { return element.bounds }
            queue += element.attr(kAXChildrenAttribute) ?? []
        }
        return nil
    }

    private static func run() async throws {
        guard CommandLine.arguments.contains("--fixture"), Permissions.canPost(), Permissions.screen(), !WindowInput.userBusy else { throw Issue("Not available") }
        let owner = NSWorkspace.shared.frontmostApplication, process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: CommandLine.arguments[0])
        process.arguments = ["--child"]; process.standardOutput = pipe
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try await Task.sleep(for: .seconds(3))
        let pid = process.processIdentifier, hands = Hands(proofs: true)
        // A new app may come to the front as it opens.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { owner?.activate(); try await Task.sleep(for: .seconds(1)) }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard front != pid else { throw Issue("The disposable app stayed in front") }
        defer { hands.rest() }
        guard let window = try await SCShareableContent.current.windows.first(where: { $0.owningApplication?.processID == pid && $0.frame.width == 240 }) else {
            throw Issue("Missing disposable window")
        }
        let config = SCStreamConfiguration(), changes = Changes()
        config.width = 480; config.height = Int(window.frame.height) * 2; config.minimumFrameInterval = CMTime(value: 1, timescale: 60); config.showsCursor = false
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config, delegate: nil)
        try stream.addStreamOutput(changes, type: .screen, sampleHandlerQueue: DispatchQueue(label: "changes"))
        try await stream.startCapture()
        try await Task.sleep(for: .milliseconds(500))
        var said = [String: String](), judged = [Double](), presses = 0
        let post: @MainActor @Sendable (CGEvent, pid_t) -> Bool = { event, pid in
            if event.type == .leftMouseDown { presses += 1 }
            WindowInput.post(event, to: pid)
            return true
        }
        hands.acted = { next in if next { judged.append(Marks.now) } }
        for name in ["plain", "text", "row", "refusing", "rowbutton", "link", "menu", "over hovered", "item",
                     "choices", "over second", "second", "opener", "over inside", "inside"] {
            let over = name.hasPrefix("over "), wanted = over ? String(name.dropFirst(5)) : name
            guard let box = find(wanted, in: AXUIElementCreateApplication(pid)) else { throw Issue("Missing \(name)") }
            let point = CGPoint(x: min(box.midX, box.minX + 12), y: box.midY)
            guard Reach.owner(at: point) == pid else { throw Issue("Something covers the disposable window") }
            presses = 0
            said[name] = try await Reach.$deliver.withValue(post) { try await hands.perform(over ? .hover(point) : .click(point, right: false, count: 1)) }
            // One more to wake the window the first time. A menu item is chosen without the mouse.
            guard presses == (over || name == "second" ? 0 : name == "plain" ? 2 : 1) else { throw Issue("\(name) took \(presses) presses") }
            try await Task.sleep(for: .milliseconds(400))
            if name == "plain" {
                // Nothing takes this click, so only the window waking may show, and that must be over before what the click did is judged.
                let times = changes.seen.withLock { $0.times }
                guard let first = judged.first, let last = judged.last, times.contains(where: { $0 > first }) else { throw Issue("The window was not seen waking") }
                guard !times.contains(where: { $0 > last }) else { throw Issue("Waking the window passed for something the click did") }
                try await stream.stopCapture()
            }
            hands.releaseInputs(); hands.finish()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front else { throw Issue("The app in front changed at \(name), to the disposable one: \(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)") }
        }
        process.terminate()
        let receipts = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
        guard receipts.filter({ $0 != "hovered" }) == ["text", "row", "rowbutton", "link", "item", "second", "opener", "inside"] else { throw Issue("The window received \(receipts)") }
        guard said["row"]?.hasSuffix("it is now selected") == true, said["refusing"]?.hasSuffix("does not read as selected") == true,
              said["rowbutton"]?.contains("selected") == false,
              receipts.contains("hovered") || said["over hovered"]?.contains("may show nothing") == true else { throw Issue("Told \(said)") }
        print("Everything in a window behind took its one click, menus stayed open under a hover, and the app in front kept the keys.")
    }
}

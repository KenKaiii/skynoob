import AppKit
import WebKit

@MainActor private final class Surface: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private func received(_ text: String) { print(text); fflush(stdout) }

@MainActor private final class Board: NSView {
    var changed = false
    private let interruptions = CommandLine.arguments.contains("--interruptions")
    override func draw(_ dirtyRect: NSRect) {
        (changed ? NSColor.black : NSColor.white).setFill()
        bounds.fill()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if interruptions { received("native-down"); return }
        if event.modifierFlags.contains(.shift) { received("modified") }
        if event.locationInWindow.x > 160 { received("down") }
    }
    override func mouseDragged(with event: NSEvent) {
        if event.locationInWindow.y > 130 { received("bend") }
    }
    override func mouseUp(with event: NSEvent) {
        if interruptions {
            changed = true; needsDisplay = true
            received("native-up"); return
        }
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

@MainActor private final class PostGate {
    var stopped = false, late = false, rejected = false
}

private actor InterruptionScript: Brain {
    private(set) var looks = 0
    private var began = Marks.now
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        looks += 1
        func input(_ line: String) -> Step { Step(.tool(.parse("input " + line, shot: shot))) }
        func check(_ y: CGFloat, black: Bool) throws {
            let area = CGRect(x: shot.bounds.minX + 278, y: shot.bounds.minY + y, width: 70, height: 50)
            guard let pixels = shot.crop(area).flatMap(Eyes.patch), pixels.allSatisfy({ black ? $0 < 35 : $0 > 220 }) else {
                throw Issue("Missing surface change on interruption look \(looks)")
            }
        }
        try check(240, black: looks >= 2)
        try check(70, black: looks == 3)
        let stale = input(#"{"op":"click","at":[322,90]}"#)
        switch looks {
        case 1:
            began = Marks.now
            return [input(#"{"op":"long","at":[90,280],"ms":12000}"#), stale]
        case 2:
            guard Marks.now - began >= 0.5, turn.recovering, turn.done.last?.contains("partial effects") == true else { throw Issue("Missing native recovery") }
            return [input(#"{"op":"long","at":[194,90],"ms":12000}"#), stale]
        case 3:
            guard turn.request.hasSuffix("choose the left target"), turn.recovering, turn.done.count == 2,
                  turn.done.last?.contains("partial effects") == true else { throw Issue("Missing correction or WebKit recovery") }
            return [input(#"{"op":"click","at":[68,90]}"#), Step(.wait(0.9)), stale]
        default: throw Issue("Extra interruption look")
        }
    }
}

private actor MonitorScript: Brain {
    private(set) var looks = 0
    private var start = Marks.now
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        looks += 1
        for y in [70, 250] {
            let area = CGRect(x: shot.bounds.minX + 120, y: shot.bounds.minY + CGFloat(y), width: 140, height: 60)
            guard let pixels = shot.crop(area).flatMap(Eyes.patch), pixels.allSatisfy({ looks == 1 ? $0 > 220 : $0 < 35 }) else {
                throw Issue("Expected a clear change on both surfaces")
            }
        }
        if looks == 1 {
            start = Marks.now
            let watch = ToolCall.parse(#"watch {"until":"change","region":[[120,70],[260,310]],"ms":45000,"intervalMs":500}"#, shot: shot)
            return [Step(.tool(watch)), Step(.done("stale"))]
        }
        guard looks == 2, Marks.now - start > 30, turn.done.last?.contains("Observed change") == true else { throw Issue("Unexpected check") }
        let click = ToolCall.parse(#"input {"op":"click","at":[70,60],"modifiers":"shift"}"#, shot: shot)
        var wait = Step(.wait(0))
        wait.checkAt = Date.now.addingTimeInterval(2)
        return [Step(.tool(click)), wait, Step(.tool(click))]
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
        let receipts = CommandLine.arguments.contains("--interruptions") ? """
        for (const type of ['mousedown','mouseup','click']) addEventListener(type, e => {
            const target = e.clientX < 130 ? 'corrected' : e.clientX < 260 ? 'hold' : 'stale';
            report(target + '-' + type);
            if (target === 'hold' && type === 'mousedown') {
                document.body.style.background = 'black';
                requestAnimationFrame(() => requestAnimationFrame(() => report('changed')));
            }
            if (target === 'corrected' && type === 'click') setTimeout(() => report('after-stop'), 1600);
        });
        """ : ""
        web.loadHTMLString("""
        <body style="height:900px">Disposable browser receipt
        <script>
        const report = text => window.webkit.messageHandlers.receipt.postMessage(text);
        addEventListener('mousedown',e=>{if(e.shiftKey) report('modified')});
        addEventListener('wheel',e=>{if(e.altKey && e.deltaY) report('wheel')});
        \(receipts)
        addEventListener('load',()=>report('ready'));
        </script>
        """, baseURL: nil)
        panel.orderFrontRegardless()
        received("window-\(panel.windowNumber)")
        if CommandLine.arguments.contains("--monitor") {
            try await Task.sleep(for: .seconds(33))
            board.changed = true; board.needsDisplay = true
            received("native-changed")
            _ = try await web.evaluateJavaScript("document.body.style.background = 'black'; report('changed'); true")
            try await Task.sleep(for: .seconds(5))
            received("after-stop")
        }
        try await Task.sleep(for: .seconds(25))
        panel.orderOut(nil)
    }
    /// What the child says it received, read as it comes.
    @MainActor private final class Receipts {
        let process: Process, fd: Int32
        var data = Data()
        init(from process: Process, _ pipe: Pipe) throws {
            self.process = process
            fd = pipe.fileHandleForReading.fileDescriptor
            guard fcntl(fd, F_SETFL, O_NONBLOCK) >= 0 else { throw Issue("Missing receipt pipe") }
        }
        var rows: [Substring] { String(decoding: data, as: UTF8.self).split(separator: "\n") }
        func collect(_ required: Set<String>) async throws -> Set<String> {
            var rows = Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
            if rows.isSuperset(of: required) { return rows }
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
    }

    private static func run() async throws {
        guard CommandLine.arguments.contains("--fixture"), Permissions.canPost(), !WindowInput.userBusy else { throw Issue("Not available") }
        let initial = NSEvent.mouseLocation, focus = NSWorkspace.shared.frontmostApplication?.processIdentifier
        print("Parent in focus at setup:", focus == getpid())
        let monitoring = CommandLine.arguments.contains("--monitor")
        let interruptions = CommandLine.arguments.contains("--interruptions")
        guard !monitoring || !interruptions else { throw Issue("Choose one fixture scenario") }
        if monitoring || interruptions, !Permissions.screen() { throw Issue("Screen recording unavailable") }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: CommandLine.arguments[0])
        process.arguments = ["--child"] + (monitoring ? ["--monitor"] : interruptions ? ["--interruptions"] : [])
        process.standardOutput = pipe
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let receipts = try Receipts(from: process, pipe)
        let ready = try await receipts.collect(["web-ready"])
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
        let gate = PostGate()
        let post: @MainActor @Sendable (CGEvent, pid_t) -> Bool = { event, target in
            guard !gate.stopped else { gate.late = true; return false }
            var sent = false
            defer { if !sent { gate.rejected = true } }
            guard target == pid, process.isRunning else { print("Not the child PID"); return false }
            guard let field = CGEventField(rawValue: 51), event.getIntegerValueField(field) == Int64(id) else { print("Wrong window ID"); return false }
            guard event.getIntegerValueField(.eventSourceUserData) == Reach.eventTag else { print("Missing agent tag"); return false }
            guard WindowKey.desktop().contains(window) else { print("Window moved"); return false }
            guard !WindowInput.userBusy, NSEvent.mouseLocation == initial else { print("Hardware in use"); return false }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard front == focus else { print("Focus changed. Parent:", front == getpid(), "child:", front == pid); return false }
            WindowInput.post(event, to: pid)
            sent = true
            return true
        }
        try await Reach.$deliver.withValue(post) {
            defer { hands.rest() }
            if monitoring || interruptions {
                let eyes = Eyes(live: false)
                let look: @Sendable () async throws -> Shot = {
                    guard WindowKey.desktop().contains(window), let (picture, area) = await eyes.picture(of: window.bounds, limit: 420), area == window.bounds,
                          let bytes = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else { throw Issue("Missing disposable picture") }
                    var frame = Shot(jpeg: bytes, width: 420, height: 360, bounds: area)
                    frame.layout = .current(); frame.windows = [window]
                    return frame
                }
                if interruptions { try await interrupt(hands, look: look, on: shot, pid: pid, gate, receipts) }
                else { try await monitor(hands, eyes, look: look, gate, receipts) }
                return
            }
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
            _ = try await receipts.collect(["modified", "wheel", "down", "bend", "dropped", "web-modified", "web-wheel"])
        }
        guard !moved, NSEvent.mouseLocation == initial, NSWorkspace.shared.frontmostApplication?.processIdentifier == focus else { throw Issue("Focus or hardware cursor changed") }
        print("AppKit and WebKit receipts verified; focus and hardware cursor unchanged. Active monitors: \(ScreenLayout.current().monitors.count)")
    }

    private static func interrupt(_ hands: Hands, look: @escaping @Sendable () async throws -> Shot, on shot: Shot, pid: pid_t,
                                  _ gate: PostGate, _ receipts: Receipts) async throws {
        let script = InterruptionScript()
        let agent = DirectAgent(brain: script, hands: hands, eyes: look, calm: { _, _ in }, rounds: 3, status: { state in
            received("Interruptions: \(state)")
        })
        agent.recoveryEyes = look
        agent.submit("Work on the disposable surfaces")
        defer { agent.cancel() }
        let task = agent.currentID
        _ = try await receipts.collect(["native-down"])
        let point = shot.point(90, 280)
        guard let raw = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
              let motion = NSEvent(cgEvent: raw), case .movement(let owner) = OwnerInput.read(motion), owner == pid,
              agent.movementTarget == pid else { throw Issue("Movement did not resolve to the disposable child") }
        agent.moved(in: owner)
        _ = try await receipts.collect(["native-up", "web-hold-mousedown", "web-changed"])
        guard agent.currentID == task, !hands.heldState.isEmpty else { throw Issue("Expected an active WebKit hold") }
        agent.submit("choose the left target")
        _ = try await receipts.collect(["web-hold-mouseup", "web-corrected-click"])
        guard agent.currentID == task, agent.busy else { throw Issue("Lost the active task") }
        agent.cancel(); gate.stopped = true
        _ = try await receipts.collect(["web-after-stop"])
        let rows = receipts.rows
        let events = rows.filter { $0.hasPrefix("native-") || $0.contains("-mouse") || $0 == "web-corrected-click" }
        guard events == ["native-down", "native-up", "web-hold-mousedown", "web-hold-mouseup",
                         "web-corrected-mousedown", "web-corrected-mouseup", "web-corrected-click"],
              !rows.contains(where: { $0.hasPrefix("web-stale") }), !gate.late, !gate.rejected,
              hands.heldState.isEmpty, !agent.busy, await script.looks == 3 else { throw Issue("Unbalanced, duplicate or stale input: \(rows)") }
        print("Scripted interruptions: three pictures, native and WebKit holds released, one corrected click, no stale or post-stop input.")
    }

    private static func monitor(_ hands: Hands, _ eyes: Eyes, look: @escaping @Sendable () async throws -> Shot, _ gate: PostGate, _ receipts: Receipts) async throws {
        let script = MonitorScript()
        let agent = DirectAgent(brain: script, hands: hands, eyes: look, calm: { _, _ in }, rounds: 3, status: { state in
            received("Monitor: \(state)")
        })
        agent.vision = eyes; agent.recoveryEyes = look
        agent.submit("Monitor disposable surfaces")
        defer { agent.cancel() }
        let start = Marks.now
        while agent.busy, Marks.now - start < 47, agent.work.checks.values.first?.step.checkAt == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        let elapsed = Marks.now - start
        guard agent.busy, elapsed > 30, elapsed < 47, await script.looks == 2 else { throw Issue("Monitor did not reach the stop check") }
        agent.cancel(); gate.stopped = true
        _ = try await receipts.collect(["native-changed", "web-changed", "web-modified"])
        _ = try await receipts.collect(["after-stop"])
        let rows = receipts.rows
        guard rows.count(where: { $0 == "web-modified" }) == 1, !gate.late, await script.looks == 2, !agent.busy else { throw Issue("Duplicate or late action") }
        print("Observed both changes after \(elapsed)s, two scripted looks, one WebKit click receipt and no input after stop.")
    }
}

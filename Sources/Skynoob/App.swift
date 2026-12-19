import Agent
import AppKit
import AVFoundation

@main @MainActor final class App: NSObject, NSApplicationDelegate {
    private var target: Target?
    private var mic: MicPanel?
    private var agent: DirectAgent?
    private var hands: Hands?
    private var takeover: Any?
    private var speech: SpeechInput?
    private var session: Task<Void, Never>?
    private var monitor: Any?
    private var localMonitor: Any?
    private var lastTiming: String?
    private var brainLabel = ""
    private var scripted = false
    private var logging = false
    private var showControlSettings = false
    private var screenAccess = ScreenAccess()
    private var visionEnabled: Bool { screenAccess.enabled() }
    private var openRouterKey: String?
    private let defaults = UserDefaults.standard
    private var diagnostics: Bool { CommandLine.arguments.contains("--diagnostics") }
    private var wantsJev: Bool { defaults.string(forKey: "brain") == "jev" && openRouterKey != nil }

    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--target") {
            target = Target()
            target?.show()
        } else if CommandLine.arguments.contains("--benchmark") {
            Task {
                let alert = NSAlert()
                alert.messageText = "Skynoob benchmark"
                do { alert.informativeText = try await runBenchmark() }
                catch { alert.informativeText = error.localizedDescription }
                print(alert.informativeText)
                fflush(stdout)
                if CommandLine.arguments.contains("--console") { NSApp.terminate(nil); return }
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
                NSApp.terminate(nil)
            }
        } else {
            mic = MicPanel(owner: self)
            mic?.orderFrontRegardless()
            if diagnostics {
                print("Input posting: \(Permissions.canPost()), mic: \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), screen: \(CGPreflightScreenCaptureAccess()), key: \(mic?.isKeyWindow == true)")
                fflush(stdout)
                return
            }
            if CommandLine.arguments.contains("--hear") {
                // Prints what the recogniser hears and nothing else: no model, no actions. For checking the microphone path, with `--raw-mic` to compare.
                let source = SpeechInput(echoCancel: !CommandLine.arguments.contains("--raw-mic"))
                speech = source
                session = Task {
                    func stamp() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
                    do {
                        try await source.start(ready: { print("hear [\(stamp())]: listening, echo cancel \(source.cancelsEcho.withLock { $0 } ? "ON" : "OFF")"); fflush(stdout) },
                                               receive: { revision in
                            print("hear [\(stamp())]: \(revision.settled ? "final" : "partial") “\(revision.heard)”"); fflush(stdout)
                        })
                    } catch { print("hear: could not start · \((error as? Issue)?.errorDescription ?? "speech unavailable")"); fflush(stdout) }
                }
                return
            }
            if CommandLine.arguments.contains("--stats") {
                // Median and tail speed of recorded runs; live speech is listed apart from typed and simulated.
                print(RunLog.summary()); fflush(stdout)
                NSApp.terminate(nil); return
            }
            openRouterKey = OpenRouterKey.load()
            // `--say "open Notes"` runs one typed request and quits; used to check the whole path without a microphone.
            let typed = CommandLine.arguments.firstIndex(of: "--say").map { $0 + 1 }.flatMap { CommandLine.arguments.indices.contains($0) ? CommandLine.arguments[$0] : nil }
            if let request = typed ?? (CommandLine.arguments.contains("--do") ? "replay" : nil) {
                scripted = true; logging = true
                guard start(listening: false) else { print("skynoob: not ready"); fflush(stdout); NSApp.terminate(nil); return }
                agent?.submit(request)
            } else if let flag = CommandLine.arguments.firstIndex(of: "--speak"), CommandLine.arguments.indices.contains(flag + 1) {
                // Simulated speech: the words arrive one by one at talking speed, then turn final, so acting-while-talking can be checked without a microphone.
                scripted = true; logging = true
                guard start(listening: false) else { print("skynoob: not ready"); fflush(stdout); NSApp.terminate(nil); return }
                let spoken = CommandLine.arguments[flag + 1].split(separator: " ").map(String.init)
                Task { [weak self] in
                    let began = ProcessInfo.processInfo.systemUptime, pace = 0.33
                    for count in 1...max(spoken.count, 1) {
                        try? await Task.sleep(for: .milliseconds(Int(pace * 1000)))
                        self?.agent?.hear(spoken.prefix(count).joined(separator: " "), from: began, to: began + pace * Double(count), final: false)
                    }
                    // The recogniser usually needs a moment after the last word before it calls the transcript final.
                    try? await Task.sleep(for: .milliseconds(600))
                    self?.agent?.hear(spoken.joined(separator: " "), from: began, to: began + pace * Double(spoken.count), final: true)
                }
            } else if CommandLine.arguments.contains("--listen") {
                // Start listening at launch and log each status with a wall-clock millisecond stamp.
                logging = true
                start(listening: true)
            }
        }
    }

    @objc func toggleListening() {
        if agent != nil { stop(); return }
        start(listening: true)
    }

    private func makeBrain() -> (any Brain, String)? {
        // `--do '{"actions":[…]}'` replays fixed actions (screen points) with no model, to check input delivery.
        if let flag = CommandLine.arguments.firstIndex(of: "--do"), CommandLine.arguments.indices.contains(flag + 1) {
            return (ReplayBrain(CommandLine.arguments[flag + 1]), "Replay")
        }
        let gpt: GPTBrain? = GGLogin.signedIn ? GPTBrain() : nil
        if let key = openRouterKey, wantsJev || gpt == nil, let jev = JevBrain(key: key, fallback: gpt) { return (jev, "Jev") }
        return gpt.map { ($0, "GPT") }
    }

    @discardableResult private func start(listening: Bool) -> Bool {
        showControlSettings = !Permissions.canPost()
        guard !showControlSettings else {
            mic?.render(active: false, message: "Device Control is off. Right-click for Settings.", attention: true)
            return false
        }
        guard visionEnabled else {
            mic?.render(active: false, message: "Right-click to enable Screen Recording.", attention: true)
            return false
        }
        guard let (brain, label) = makeBrain() else {
            mic?.render(active: false, message: "Sign in to ChatGPT in GG Coder, or right-click to set an OpenRouter key.", attention: true)
            return false
        }
        brainLabel = label
        let hands = Hands()
        let eyes = Eyes()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { try await eyes.capture() }) { [weak self] state in self?.receive(state) }
        agent.useVoice(VoiceReply())
        agent.record = { run in
            var run = run
            run.brain = label
            RunLog.append(run)
        }
        self.agent = agent
        self.hands = hands
        guard installMonitors() else { stop(message: "Escape monitor unavailable."); return false }
        guard listening else { receive(.listening); return true }
        let source = SpeechInput(echoCancel: !CommandLine.arguments.contains("--raw-mic"))
        // With the Mac's own sound cancelled out of the mic, the agent keeps listening while it talks, so you can talk over it.
        agent.mute = { [weak source] muted in
            guard let source, !source.cancelsEcho.withLock({ $0 }) else { return }
            source.mute(muted)
        }
        speech = source
        mic?.render(active: true, message: label + " · Preparing…")
        session = Task { [weak self] in
            guard let self else { return }
            do {
                try await source.start(ready: { [weak self] in
                    guard let self, self.agent === agent else { return }
                    self.receive(.listening)
                }, receive: { revision in agent.ingest(revision) })
                if self.agent === agent { stop(message: "Microphone stopped.") }
            } catch {
                if self.agent === agent { stop(message: (error as? Issue)?.errorDescription ?? "On-device speech could not start. Check the mic and speech assets.") }
            }
        }
        return true
    }

    private func installMonitors() -> Bool {
        // Escape stops everything. Using the Mac elsewhere never cancels a request; reaching into the app the agent is working in takes over.
        takeover = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != VisualDesktop.eventTag, !(event.type == .keyDown && event.keyCode == 53) else { return }
            let key = event.type == .keyDown
            MainActor.assumeIsolated {
                guard let self, let agent = self.agent, agent.busy, let target = self.hands?.target else { return }
                let cursor = CGEvent(source: nil)?.location ?? .zero
                let touched = key ? NSWorkspace.shared.frontmostApplication?.processIdentifier : Reach.owner(at: cursor)
                if touched == target { agent.yield() }
            }
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != VisualDesktop.eventTag else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { self?.stop() }
            return nil
        }
        return monitor != nil && localMonitor != nil
    }

    private func receive(_ state: DirectAgent.Status) {
        var attention = false, ended = false
        let message: String
        switch state {
        case .listening: message = speech == nil ? "Ready" : "Listening"
        case .heard(let text): message = "“" + text.suffix(60) + "”"
        case .working(let note): message = note
        case .asking(let question): message = question; attention = true
        case .yielded: message = "You took over · listening"; hands?.rest()
        case .finished(let say): message = say.isEmpty ? "Done" : say; ended = true
        case .failed(let reason): message = reason; attention = true; ended = true
        case .stopped: stop(message: "Stopped."); return
        }
        mic?.render(active: true, message: brainLabel + " · " + String(message.prefix(110)), attention: attention)
        guard logging else { return }
        print("skynoob [\(Int(Date().timeIntervalSince1970 * 1000))]:", message)
        if ended, let timings = agent?.timings { print(timings) }
        fflush(stdout)
        if ended, scripted { Task { try? await Task.sleep(for: .seconds(1)); NSApp.terminate(nil) } }
    }

    private func stop(message: String? = nil) {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let takeover { NSEvent.removeMonitor(takeover); self.takeover = nil }
        hands?.rest(); hands = nil
        lastTiming = agent?.timings ?? lastTiming
        agent?.cancel()
        agent = nil
        session?.cancel()
        session = nil
        if let speech { Task { await speech.stop() } }
        speech = nil
        mic?.render(active: false, message: message, attention: message != nil)
    }
    func applicationWillTerminate(_ notification: Notification) { stop() }

    // Settings apply at once: an active session restarts with the new choice.
    private func restart() {
        guard agent != nil else { return }
        let listening = speech != nil
        stop()
        start(listening: listening)
    }
    private func ask(_ title: String, detail: String, placeholder: String, secret: Bool) -> String? {
        let previous = NSWorkspace.shared.frontmostApplication
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = detail
        let field: NSTextField = secret ? NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 26)) : NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 26))
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        dialog.accessoryView = field
        dialog.addButton(withTitle: "OK")
        dialog.addButton(withTitle: "Cancel")
        dialog.window.initialFirstResponder = field
        if secret { dialog.window.sharingType = .none }
        NSApp.activate(ignoringOtherApps: true)
        let result = dialog.runModal()
        dialog.window.orderOut(nil)
        previous?.activate()
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return result == .alertFirstButtonReturn && !text.isEmpty ? text : nil
    }
    @objc private func typeRequest() {
        guard let text = ask("What should Skynoob do?", detail: "Type it the way you would say it.", placeholder: "Request", secret: false) else { return }
        guard agent != nil || start(listening: false) else { return }
        // Give the app you were using a moment to come back to the front before the first look.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            self?.agent?.submit(text)
        }
    }
    @objc private func setKey() {
        guard let text = ask("OpenRouter key", detail: "Saved in your Keychain, so you only enter it once.", placeholder: "sk-or-v1-…", secret: true) else { return }
        guard OpenRouterKey.save(text) else {
            mic?.render(active: agent != nil, message: "That is not a valid OpenRouter key.", attention: true)
            return
        }
        openRouterKey = text
        restart()
    }
    // The Mac's own sound is cancelled automatically; other voices in the room need the system's Voice Isolation, which only the user can switch on.
    @objc private func micMode() { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }
    @objc private func useGPT() { defaults.set("gpt", forKey: "brain"); restart() }
    @objc private func useJev() { defaults.set("jev", forKey: "brain"); restart() }
    @objc private func openControlSettings() {
        guard agent == nil, !diagnostics else { return }
        if Permissions.canPost() {
            showControlSettings = false
            mic?.render(active: false)
            return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func toggleScreen() {
        guard agent == nil else { return }
        if visionEnabled { screenAccess.disable(); mic?.render(active: false); return }
        screenAccess.enable(allowRequest: !diagnostics)
        mic?.render(active: false, message: visionEnabled ? "Screen enabled while listening" : "Allow Screen Recording in Settings", attention: !visionEnabled)
    }
    @objc private func quit() { stop(); NSApp.terminate(nil) }
    func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ label: String, _ action: Selector?, on: Bool = false) {
            let item = menu.addItem(withTitle: label, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
        }
        add(agent == nil ? "Start listening" : "Stop", #selector(toggleListening))
        add("Type a request…", #selector(typeRequest))
        menu.addItem(.separator())
        add("Brain: GPT-6.1 Terra · ChatGPT sign-in", GGLogin.signedIn ? #selector(useGPT) : nil, on: !wantsJev && GGLogin.signedIn)
        add("Brain: Jev 1.16 racing GPT · fastest clicks, less exact", openRouterKey != nil ? #selector(useJev) : nil, on: wantsJev || (openRouterKey != nil && !GGLogin.signedIn))
        add(openRouterKey == nil ? "Set OpenRouter key…" : "Change OpenRouter key…", #selector(setKey))
        add("Microphone mode… · Voice Isolation ignores other voices", #selector(micMode))
        if showControlSettings && !diagnostics { add("Open Device Control Settings…", #selector(openControlSettings)) }
        if agent == nil { add(visionEnabled ? "Disable screen capture" : "Enable Screen Recording…", #selector(toggleScreen)) }
        if let timing = agent?.timings ?? lastTiming {
            menu.addItem(.separator())
            for line in timing.components(separatedBy: "\n") where !line.hasPrefix("  –") {
                // One stage per row so the milliseconds stay readable.
                for part in line.components(separatedBy: " · ") { add(String(part.prefix(110)), nil) }
            }
        }
        menu.addItem(.separator())
        add("Quit Skynoob", #selector(quit))
        return menu
    }
}

@MainActor private final class MicButton: NSButton {
    weak var owner: App?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    override func menu(for event: NSEvent) -> NSMenu? { owner?.menu() }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = owner?.menu() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        let start = NSEvent.mouseLocation
        let origin = window.frame.origin
        var dragged = false
        highlight(true)
        defer { highlight(false) }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                if !dragged { owner?.toggleListening() }
                break
            }
            let dx = NSEvent.mouseLocation.x - start.x, dy = NSEvent.mouseLocation.y - start.y
            if !dragged && hypot(dx, dy) < 4 { continue }
            dragged = true
            window.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
        }
    }
}

@MainActor private final class MicPanel: NSPanel {
    private enum Ink {
        static let surface = NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 1)
        static let idle = NSColor(srgbRed: 0.45, green: 0.95, blue: 0.81, alpha: 1)
        static let live = NSColor(srgbRed: 1, green: 0.46, blue: 0.42, alpha: 1)
        static let warning = NSColor(srgbRed: 1, green: 0.82, blue: 0.38, alpha: 1)
    }
    private let mic = MicButton()
    private let caption = NSTextField(wrappingLabelWithString: "")
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init(owner: App) {
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let rect = NSRect(x: screen.maxX - 82, y: screen.minY + 34, width: 56, height: 56)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Skynoob"
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        let root = NSView(frame: NSRect(origin: .zero, size: rect.size))
        root.wantsLayer = true
        root.layer?.backgroundColor = Ink.surface.cgColor
        root.layer?.cornerRadius = 28
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        contentView = root
        mic.owner = owner
        mic.title = ""
        mic.isBordered = false
        mic.imagePosition = .imageOnly
        mic.target = owner
        mic.action = #selector(App.toggleListening)
        mic.setButtonType(.momentaryChange)
        mic.focusRingType = .none
        caption.font = .systemFont(ofSize: 13, weight: .medium)
        caption.textColor = .white
        root.addSubview(caption)
        root.addSubview(mic)
        render(active: false)
    }

    func render(active: Bool, message: String? = nil, attention: Bool = false) {
        let name = active ? "Stop listening" : "Start listening"
        let symbol = active ? "stop.fill" : "mic.fill"
        mic.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(.init(pointSize: 23, weight: .medium))
        mic.contentTintColor = active ? Ink.live : attention ? Ink.warning : Ink.idle
        mic.setAccessibilityLabel(name)
        mic.toolTip = (message ?? name) + " · Drag to move · Right-click for options"
        caption.stringValue = message ?? ""
        caption.preferredMaxLayoutWidth = 258
        caption.textColor = attention ? Ink.warning : .white
        let width = message == nil ? 0 : min(280, ceil(caption.intrinsicContentSize.width) + 22)
        let size = NSSize(width: width + 56, height: 56)
        let bounds = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
        let x = max(bounds.minX, min(frame.maxX, bounds.maxX) - size.width)
        setFrame(NSRect(origin: NSPoint(x: x, y: max(bounds.minY, min(bounds.maxY - 56, frame.minY))), size: size), display: true)
        caption.isHidden = message == nil
        let h = min(48, ceil(caption.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: max(1, width - 18), height: 100)).height ?? 20))
        caption.frame = NSRect(x: 20, y: floor((56 - h) / 2), width: max(0, width - 18), height: h)
        mic.frame = NSRect(x: width, y: 0, width: 56, height: 56)
        invalidateShadow()
    }
}

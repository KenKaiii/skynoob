import Agent
import AppKit
import AVFoundation

@main @MainActor final class App: NSObject, NSApplicationDelegate {
    private var target: Target?
    private var mic: MicPanel?
    private lazy var ink = ScreenInk(avoiding: mic)
    private var agent: DirectAgent?
    private var library: DesktopTools?
    private var tokenServer: MCPServer?
    private var tools: DesktopTools {
        if let library { return library }
        let library = DesktopTools(defaults: isolated ? nil : defaults, temporary: memory.temporary)
        library.onAdded = { [weak self] name, server in
            let status = server ? "\(name) added · off" : "Skill added · \(name)"
            self?.mic?.notice(status, warning: false, fix: server ? .servers : .skills)
        }
        self.library = library
        return library
    }
    private var testingServer: Task<Void, Never>?
    private var saved: SessionMemory?
    private var temporary: SessionMemory?
    private var isolated: Bool {
        diagnostics || CommandLine.arguments.contains("--temporary") || CommandLine.arguments.contains("--do") ||
        CommandLine.arguments.contains("--speak") || (scripted && !CommandLine.arguments.contains("--saved-session"))
    }
    private var memory: SessionMemory {
        if let temporary { return temporary }
        if !isolated, !defaults.bool(forKey: "temporarySession") {
            if let saved { return saved }
            do {
                let value = try SessionMemory.local()
                value.warning = { [weak self] text in self?.mic?.notice(text) }
                saved = value
                return value
            } catch { mic?.notice("Saved sessions unavailable. Using a temporary session.") }
        }
        let value = SessionMemory()
        temporary = value
        return value
    }
    private var hands: Hands?
    private var eyes: Eyes?
    private var preparing: Task<Void, Never>?
    private var warming: Task<Void, Never>?
    private let tuning = Tuning(CommandLine.value("--tune") ?? "")
    private var takeover: Any?
    private var talkKeys = [Any]()
    private var hearing: Hearing?
    private var talkKey: Bool { tuning.talk || defaults.bool(forKey: "talkKey") }
    private var speech: SpeechInput?
    private var session: Task<Void, Never>?
    private var monitor: Any?
    private var localMonitor: Any?
    private var lastTiming: String?
    private var scripted = false
    private var followUps = CommandLine.values("--then")
    private var logging = false
    private var showControlSettings = false
    private var screenAccess = ScreenAccess()
    private var visionEnabled: Bool { screenAccess.enabled() }
    private var openRouterKey: String?
    private let defaults = UserDefaults.standard
    private var diagnostics: Bool { CommandLine.arguments.contains("--diagnostics") }
    // `gpt`, a Decisions picker, or `model:` and the name of a model the owner added.
    private var pick: String { CommandLine.value("--brain") ?? defaults.string(forKey: "brain") ?? "gpt" }
    private var chosen: ModelChoice? { pick.hasPrefix("model:") ? ModelStore.load().first { $0.name == pick.dropFirst(6) } : nil }
    private func decisionModel(signedIn: Bool) -> DecisionModel? {
        DecisionModel.selected(pick, hasKey: openRouterKey != nil, signedIn: signedIn)
    }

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
                if CommandLine.arguments.contains("--tools-menu") {
                    Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.tools) }
                }
                print("Input posting: \(Permissions.canPost()), mic: \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), screen: \(CGPreflightScreenCaptureAccess()), key: \(mic?.isKeyWindow == true)")
                fflush(stdout)
                return
            }
            if CommandLine.arguments.contains("--hear") {
                // Prints what the recogniser hears and nothing else: no model, no actions. For checking the microphone path, with `--raw-mic` to compare.
                let hearing = Hearing()
                let source = speechSource(hearing)
                speech = source
                func stamp() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
                // Alongside the words: when sound starts, and when the silence that would end a request early is noticed.
                let pause = Double(max(tuning.endpoint, 80)) / 1000
                Task {
                    var began = 0.0, hushed = true
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(10))
                        let now = ProcessInfo.processInfo.systemUptime
                        guard let sound = hearing.sound(now: now) else { continue }
                        if sound.start != began { began = sound.start; hushed = false; print("hear [\(stamp() - Int((now - sound.at) * 1000))]: sound"); fflush(stdout) }
                        if !hushed, now - sound.at >= pause { hushed = true; print("hear [\(stamp())]: hush · \(Int((now - sound.at) * 1000)) ms after the sound was last heard"); fflush(stdout) }
                    }
                }
                // `--asks` adds the agent's own listening rules with a stand-in for the model that answers "nothing" after about a model's wait and never acts:
                // it prints the moment each question would be put, and whether as a finished request, so endpoints can be timed with no model and no actions.
                var listener: DirectAgent?
                if CommandLine.arguments.contains("--asks") {
                    let agent = DirectAgent(brain: AskLog(), hands: NoHands(), eyes: { Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero) },
                                            lull: .milliseconds(tuning.lull), sure: tuning.endpoint > 0 ? .milliseconds(tuning.lull) : nil,
                                            pause: tuning.endpoint > 0 ? .milliseconds(tuning.endpoint) : nil, steady: .milliseconds(tuning.steady),
                                            status: { _ in })
                    agent.hearing = hearing
                    agent.overlap = tuning.overlap
                    agent.record = { run in
                        print("request [\(stamp())]: \(run.outcome) · taken as finished \(run.endpointMs.map(String.init) ?? "?") ms after the last word (\(run.endedBy ?? "?")) · carried on after a silence \(run.withdrawn ?? 0) time(s) · \(run.looks) questions, \(run.dropped) dropped")
                        fflush(stdout)
                    }
                    listener = agent
                    self.agent = agent
                }
                session = Task {
                    do {
                        var preview = TranscriptPreview()
                        let raw = CommandLine.arguments.contains("--words")
                        try await source.start(notice: { print("hear: \($0)"); fflush(stdout) }, ready: {
                            print("hear [\(stamp())]: listening, echo cancel \(source.cancelsEcho.withLock { $0 } ? "ON" : "OFF")"); fflush(stdout)
                        }, receive: { revision in
                            listener?.ingest(revision)
                            guard let text = raw ? revision.heard : preview.update(revision) else { return }
                            print("hear [\(stamp())]: \(revision.settled ? "final" : "partial") “\(text)”\(raw ? " · " + revision.timing : "")"); fflush(stdout)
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
            // Measuring modes: they look and ask, and never click or type.
            if let mode = CommandLine.value("--probe") {
                Task {
                    switch mode {
                    case "eyes": print(await Probe.eyes(prewarm: tuning.prewarm))
                    case "first": print(await Probe.first())
                    case "stopping": print(await Probe.stopping())
                    case "cache": print(await Probe.cache())
                    case "context":
                        if DecisionModel(rawValue: pick) != nil || !GGLogin.signedIn { openRouterKey = OpenRouterKey.load() }
                        if let (brain, _, _) = makeBrain(), let profile = brain.contextPlan?.profile {
                            await brain.warm()
                            func describe(_ profile: ModelContext) -> String { "\(profile.window) tokens · \(profile.advertised ? "advertised" : "estimate")" }
                            if let decision = brain as? DecisionBrain, decision.picker.profile !== profile { print("Picker: " + describe(decision.picker.profile)) }
                            print("Context: " + describe(profile))
                        } else { print("No model available") }
                    case "panes": print(Probe.panes(pages: tuning.pages))
                    case "snap": print(Probe.snap())
                    case "words": print(await Probe.words())
                    default: print(await Probe.point())
                    }
                    fflush(stdout); NSApp.terminate(nil)
                }
                return
            }
            if let spec = CommandLine.value("--add-model") {
                Task { print(await Probe.add(spec)); fflush(stdout); NSApp.terminate(nil) }
                return
            }
            openRouterKey = OpenRouterKey.load()
            // `--say "open Notes"` runs one typed request and quits; used to check the whole path without a microphone.
            let typed = CommandLine.arguments.firstIndex(of: "--say").map { $0 + 1 }.flatMap { CommandLine.arguments.indices.contains($0) ? CommandLine.arguments[$0] : nil }
            if let request = typed ?? (CommandLine.arguments.contains("--do") ? "replay" : nil) {
                scripted = true; logging = true
                guard start(listening: false) else { print("skynoob: not ready"); fflush(stdout); NSApp.terminate(nil); return }
                Task { [weak self] in await self?.prepare(); self?.agent?.submit(request) }
            } else if let flag = CommandLine.arguments.firstIndex(of: "--speak"), CommandLine.arguments.indices.contains(flag + 1) {
                // Simulated speech with the rhythm measured from the real recognisers: words are spoken at talking speed, but the transcript
                // updates every 0.3 s (first after 0.85 s, final 1.5 s after the last) on the dictation engine, and about once a second on the other.
                scripted = true; logging = true
                guard start(listening: false) else { print("skynoob: not ready"); fflush(stdout); NSApp.terminate(nil); return }
                let spoken = CommandLine.arguments[flag + 1].split(separator: " ").map(String.init)
                Task { [weak self] in
                    await self?.prepare()
                    let began = ProcessInfo.processInfo.systemUptime, pace = 0.33, fast = self?.tuning.speech ?? true
                    if let hearing = self?.hearing {
                        hearing.begin(at: 0)
                        let over = began + pace * Double(spoken.count)
                        Task {
                            hearing.feed(level: 0.0005, audioEnd: began - 0.05, length: 0.02, now: began - 0.05)
                            while !Task.isCancelled, ProcessInfo.processInfo.systemUptime < over + 6 {
                                let now = ProcessInfo.processInfo.systemUptime, into = now - began
                                let voiced = now < over && into.truncatingRemainder(dividingBy: pace) >= 0.04
                                hearing.feed(level: voiced ? 0.1 : 0.0005, audioEnd: now, length: 0.02, now: now)
                                try? await Task.sleep(for: .milliseconds(20))
                            }
                        }
                    }
                    let first = fast ? 0.85 : 1.3, tick = fast ? 0.3 : 0.96
                    var shown = 0, update = first
                    while shown < spoken.count {
                        try? await Task.sleep(for: .seconds(max(0, began + update - ProcessInfo.processInfo.systemUptime)))
                        let count = min(spoken.count, Int(update / pace))
                        if count > shown {
                            shown = count
                            self?.agent?.hear(spoken.prefix(count).joined(separator: " "), from: began, to: began + pace * Double(count), final: false)
                        }
                        update += tick
                    }
                    try? await Task.sleep(for: .seconds(fast ? 1.5 : 1))
                    self?.agent?.hear(spoken.joined(separator: " "), from: began, to: began + pace * Double(spoken.count), final: true)
                }
            } else if CommandLine.arguments.contains("--listen") {
                // Start listening at launch and log each status with a wall-clock millisecond stamp.
                logging = true
                start(listening: true)
            }
        }
    }

    private func speechSource(_ hearing: Hearing?) -> SpeechInput {
        SpeechInput(echoCancel: !CommandLine.arguments.contains("--raw-mic"), fast: tuning.speech,
                    processing: !CommandLine.arguments.contains("--open-mic"), hearing: hearing,
                    settings: tuning.accurate ? DictationSettings(defaults: defaults) : nil)
    }

    @objc func toggleListening() {
        if speech != nil || agent?.busy == true { stop(); return }
        listen()
    }

    func listen() {
        guard speech == nil else { return }
        if let agent { startVoice(for: agent) }
        else if !start(listening: true) { return }
        HaloSound.play(true)
    }

    /// In real use the app is already running when a request comes, with the screen stream up and the connection open; a scripted run waits for the same state.
    private func prepare() async {
        await preparing?.value
    }

    private func makeBrain() -> (brain: any Brain, label: String, side: Int)? {
        // `--do '{"actions":[…]}'` replays fixed actions (screen points) with no model, to check input delivery.
        if let flag = CommandLine.arguments.firstIndex(of: "--do"), CommandLine.arguments.indices.contains(flag + 1) {
            return (ReplayBrain(CommandLine.arguments[flag + 1]), "Replay", tuning.side)
        }
        func hedged(_ brain: any Brain) -> any Brain { tuning.hedge ? HedgedBrain(brain) : brain }
        if let choice = chosen, let brain = ChatBrain(choice, key: ModelStore.key(for: choice), tuning: tuning) { return (hedged(brain), choice.name, choice.side ?? tuning.side) }
        let gpt: GPTBrain? = GGLogin.signedIn ? GPTBrain(tuning) : nil
        if let key = openRouterKey, let model = decisionModel(signedIn: gpt != nil), let brain = DecisionBrain(model, key: key, fallback: gpt, tuning: tuning) {
            return (brain, model.label, tuning.side)
        }
        return gpt.map { (hedged($0), "GPT", tuning.side) }
    }

    @discardableResult private func start(listening: Bool) -> Bool {
        showControlSettings = !Permissions.canPost()
        guard !showControlSettings else {
            mic?.notice("Device Control is off.", fix: .settings)
            return false
        }
        guard visionEnabled else {
            mic?.notice("Screen Recording is off.", fix: .settings)
            return false
        }
        guard let (brain, label, side) = makeBrain() else {
            mic?.notice("Sign in to ChatGPT in GG Coder or add a model.", fix: .models)
            return false
        }
        // A run made with switches off is recorded apart from normal runs.
        let recorded = label + (CommandLine.value("--tune").map { " [\($0)]" } ?? "")
        let hands = Hands(snap: tuning.snap, cursor: tuning.cursor)
        let eyes = Eyes(live: tuning.live, side: side, prewarm: tuning.prewarm)
        let loaded = tuning.loaded
        let calm: (@Sendable (Double, Bool) async -> Void)? = tuning.settle ? { @Sendable since, slow in
            await eyes.settle(since: since, slow: slow)
            if slow, loaded, await Pages.wait() { await eyes.still(for: 0.3, most: 1.2) }
        } : nil
        // With the earlier endpoint on, a request is asked about after a short real silence but believed only once the usual lull has passed.
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { try await eyes.capture(target: hands.target) }, calm: calm, lull: .milliseconds(tuning.lull),
                                sure: tuning.endpoint > 0 ? .milliseconds(tuning.lull) : tuning.lull < 450 ? .seconds(1) : nil,
                                pause: tuning.endpoint > 0 ? .milliseconds(tuning.endpoint) : nil, steady: .milliseconds(tuning.steady),
                                status: { [weak self] state in self?.receive(state) })
        agent.vision = eyes
        agent.useTools(tools)
        agent.recoveryEyes = { try await eyes.capture(target: hands.target, uncached: true) }
        agent.memory = memory
        let hearing = Hearing()
        agent.hearing = hearing
        agent.overlap = tuning.overlap
        self.hearing = hearing
        agent.settlesByLastStep = tuning.tail
        agent.creditsQueuedWait = tuning.deadline
        agent.wakeOnCommand = tuning.wake
        if logging, CommandLine.arguments.contains("--steps") {
            let whole = CommandLine.arguments.contains("--whole")
            agent.trace = { print("skynoob step: " + (whole ? $0 : String($0.prefix(1500)))); fflush(stdout) }
        }
        if tuning.seek || tuning.read {
            let seeker = LocalSeek(pane: { Panes.pane(at: $0) }, read: { await eyes.words(in: $0) }, look: { eyes.patch($0) },
                                     changed: { before, rect in await eyes.changed(from: before, in: rect, within: 0.25) }, rest: { await eyes.still(in: $0, for: 0.1, most: 0.6) })
            seeker.owner = { Reach.owner(at: $0) }
            agent.seeker = seeker
        }
        if tuning.scroll {
            agent.shortcuts = LocalScroll(pages: tuning.pages, look: { eyes.patch($0) }, changed: { before, rect in await eyes.changed(from: before, in: rect) })
        }
        agent.useScreen(ink)
        agent.record = { run in
            var run = run
            run.brain = recorded
            RunLog.append(run)
        }
        self.agent = agent
        self.hands = hands
        self.eyes = eyes
        // The screen stream and the connection to the model stay open while the app is on, like a call, so a request never pays to set them up.
        preparing = Task { [tuning] in
            async let screen: Void = eyes.open()
            if tuning.warm { await brain.warm() }
            await screen
        }
        warming = Task { [tuning, preparing] in
            await preparing?.value
            while tuning.warm, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(40))
                if !Task.isCancelled { await brain.warm() }
            }
        }
        guard installMonitors() else { stop(message: "Escape monitor unavailable."); return false }
        if listening { startVoice(for: agent) } else { receive(.listening) }
        return true
    }

    private func startVoice(for agent: DirectAgent) {
        // `--open-mic` is for measuring only: voice processing off, so a test voice played from the Mac's own speaker is heard.
        let source = speechSource(hearing)
        speech = source
        mic?.render(.starting, hearing: hearing)
        session = Task { [weak self] in
            guard let self else { return }
            do {
                try await source.start(notice: { [weak self] message in
                    guard let self, self.speech === source else { return }
                    self.mic?.notice(message)
                }, ready: { [weak self] in
                    guard let self, self.speech === source else { return }
                    self.receive(.listening)
                }, receive: { [weak self] revision in
                    if self?.speech === source { agent.ingest(revision) }
                })
                if self.speech === source { stop(message: "Microphone stopped.") }
            } catch {
                if self.speech === source { stop(message: (error as? Issue)?.errorDescription ?? "On-device speech could not start. Check the mic and speech assets.") }
            }
        }
    }

    private func installMonitors() -> Bool {
        // Escape stops everything. Using the Mac elsewhere never cancels a request; reaching into the app the agent is working in takes over.
        takeover = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != VisualDesktop.eventTag, !(event.type == .keyDown && event.keyCode == 53) else { return }
            let key = event.type == .keyDown
            MainActor.assumeIsolated {
                guard let self, let agent = self.agent, agent.busy, let hands = self.hands, let target = hands.target,
                      !hands.heldState.isEmpty || ProcessInfo.processInfo.systemUptime - hands.opened > 1 else { return }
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
            MainActor.assumeIsolated { self?.mic?.dismissMenu(); self?.stop() }
            return nil
        }
        // Optional talk key: hold the right Option key while speaking; letting go ends the request at once.
        if talkKey {
            let handle: (NSEvent) -> Void = { [weak self] event in
                guard event.keyCode == 61, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != VisualDesktop.eventTag else { return }
                let down = event.modifierFlags.contains(.option)
                MainActor.assumeIsolated { self?.agent?.talk(down) }
            }
            if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handle) { talkKeys.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { handle($0); return $0 }) { talkKeys.append(local) }
        }
        return monitor != nil && localMonitor != nil
    }
    @objc private func toggleTalkKey() {
        defaults.set(!defaults.bool(forKey: "talkKey"), forKey: "talkKey")
        restart()
    }

    private func receive(_ state: DirectAgent.Status) {
        var mode: MicMode = speech == nil ? .idle : .listening
        var ended = false
        let message: String
        switch state {
        case .listening: message = speech == nil ? "Ready" : "Listening"
        case .heard(let text): message = "“" + text.suffix(60) + "”"
        case .working(let note): message = note; mode = speech == nil ? .typedWork : .working
        case .asking(let question): message = question; if speech == nil { mode = .reply }
        case .yielded: message = "You took over · listening"; hands?.rest(); ended = scripted
        case .finished(let say): message = say.isEmpty ? "Done" : say; ended = true
        case .failed(let reason): message = reason; mic?.notice(reason); ended = true
        case .stopped: stop(); return
        }
        mic?.render(mode, hearing: hearing)
        guard logging else { return }
        print("skynoob [\(Int(Date().timeIntervalSince1970 * 1000))]:", message)
        if ended, let timings = agent?.timings { print(timings) }
        fflush(stdout)
        guard ended, scripted else { return }
        // `--then "…"` after `--say`: the next request in the same session, so a follow-up can be checked with what came before still remembered.
        if !followUps.isEmpty {
            let next = followUps.removeFirst()
            Task { [weak self] in try? await Task.sleep(for: .milliseconds(1500)); print("skynoob: next request: \(next)"); fflush(stdout); self?.agent?.submit(next) }
        } else { Task { try? await Task.sleep(for: .seconds(1)); NSApp.terminate(nil) } }
    }

    private func pauseVoice(sound: Bool) {
        if sound, speech != nil, !scripted { HaloSound.play(false) }
        session?.cancel(); session = nil
        if let speech { Task { await speech.stop() } }
        speech = nil
    }

    func stop(message: String? = nil, interrupted: Bool = false) {
        pauseVoice(sound: !interrupted)
        mic?.endTyping()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let takeover { NSEvent.removeMonitor(takeover); self.takeover = nil }
        for key in talkKeys { NSEvent.removeMonitor(key) }
        talkKeys.removeAll()
        testingServer?.cancel(); testingServer = nil
        library?.close()
        hands?.rest(); hands = nil
        preparing?.cancel(); preparing = nil
        warming?.cancel(); warming = nil
        eyes?.close(); eyes = nil
        agent?.cancel(interrupted: interrupted || message != nil)
        lastTiming = agent?.timings ?? lastTiming
        agent = nil
        mic?.render(.idle)
        if let message { mic?.notice(message) }
    }
    func applicationWillTerminate(_ notification: Notification) { stop(interrupted: true) }

    // Settings apply at once: an active session restarts with the new choice.
    private func restart() {
        guard agent != nil else { return }
        let listening = speech != nil
        stop(interrupted: true)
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
    private func chooseSession(_ id: String? = nil, temporaryMode: Bool? = nil) {
        let listening = speech != nil, running = agent != nil
        if running { stop(interrupted: true) }
        testingServer?.cancel(); testingServer = nil
        library?.close(); library = nil; tokenServer = nil
        if let temporaryMode {
            defaults.set(temporaryMode, forKey: "temporarySession")
            temporary = temporaryMode ? SessionMemory() : nil
        } else {
            do { try memory.select(id) }
            catch { mic?.notice("Couldn’t switch sessions. Your current session is still open.") }
        }
        if running { start(listening: listening) }
    }
    private func resumeTask() {
        guard agent != nil || start(listening: false) else { return }
        agent?.resumeLast()
    }
    func typeRequest() {
        if speech != nil { pauseVoice(sound: true) }
        mic?.beginTyping(busy: agent?.busy == true)
    }
    @discardableResult func submit(_ text: String) -> Bool {
        guard agent != nil || start(listening: false) else { return false }
        agent?.submit(text)
        return true
    }
    @objc private func setKey() {
        guard let text = ask("OpenRouter key", detail: "Saved in your Keychain, so you only enter it once.", placeholder: "sk-or-v1-…", secret: true) else { return }
        guard OpenRouterKey.save(text) else {
            mic?.notice("That is not a valid OpenRouter key.", fix: .models)
            return
        }
        openRouterKey = text
        restart()
    }
    private func editDictation() {
        Task {
            let installed = await DictationSettings.installedAccents()
            let current = DictationSettings(defaults: defaults)
            guard let next = DictationPanel().edit(current, installed: installed), next != current else { return }
            next.save(to: defaults)
            if speech != nil, !CommandLine.arguments.contains("--hear") { restart() }
        }
    }
    // The Mac's own sound is cancelled automatically; other voices in the room need the system's Voice Isolation, which only the user can switch on.
    @objc private func micMode() { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }
    @objc private func useGPT() { defaults.set("gpt", forKey: "brain"); restart() }
    private func usePicker(_ model: DecisionModel) { defaults.set(model.rawValue, forKey: "brain"); restart() }
    private func useModel(_ name: String) {
        defaults.set("model:" + name, forKey: "brain"); restart()
    }
    @objc private func removeModel() {
        guard let choice = chosen else { return }
        ModelStore.save(ModelStore.load().filter { $0.name != choice.name })
        defaults.set("gpt", forKey: "brain"); restart()
    }
    /// Any model from any service or local server that speaks the common chat format. It is tested before it is kept.
    @objc private func addModel() {
        let previous = NSWorkspace.shared.frontmostApplication
        let dialog = NSAlert()
        dialog.messageText = "Add a model"
        dialog.informativeText = "Any service or local server with a chat-completions address works: OpenRouter, Gemini, Anthropic, OpenAI, Ollama, LM Studio and others. The key is saved in your Keychain; leave it empty for a local server or a service whose key is already saved. The model is tested once before it is kept."
        let rows = [("Name", "Shown in the menu", false), ("Address", "https://openrouter.ai/api/v1 or http://localhost:11434/v1", false), ("Model", "The service's name for the model", false), ("Key", "Optional", true)]
        let fields = rows.map { row -> NSTextField in
            let field: NSTextField = row.2 ? NSSecureTextField() : NSTextField()
            field.placeholderString = row.1
            field.setAccessibilityLabel(row.0)
            field.widthAnchor.constraint(equalToConstant: 380).isActive = true
            return field
        }
        let stack = NSStackView(views: zip(rows, fields).flatMap { [NSTextField(labelWithString: $0.0.0), $0.1] as [NSView] })
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 4
        stack.frame = NSRect(x: 0, y: 0, width: 380, height: 210)
        dialog.accessoryView = stack
        dialog.addButton(withTitle: "Test and add")
        dialog.addButton(withTitle: "Cancel")
        dialog.window.initialFirstResponder = fields[0]
        dialog.window.sharingType = .none
        NSApp.activate(ignoringOtherApps: true)
        let result = dialog.runModal()
        dialog.window.orderOut(nil)
        previous?.activate()
        let values = fields.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard result == .alertFirstButtonReturn, !values[0].isEmpty, !values[1].isEmpty, !values[2].isEmpty else { return }
        let choice = ModelChoice(name: values[0], address: values[1], model: values[2])
        mic?.notice("Testing \(choice.name)…", warning: false)
        let display = CGDisplayBounds(CGMainDisplayID()), scale = min(1, Double(tuning.side) / max(display.width, display.height, 1))
        Task { [weak self] in
            do {
                let result = try await ModelStore.add(choice, suppliedKey: values[3], width: Int(display.width * scale), height: Int(display.height * scale))
                guard let self else { return }
                defaults.set("model:" + choice.name, forKey: "brain")
                if agent != nil { restart() }
                mic?.notice("\(choice.name) added · first command \(result.test.firstCommandMs ?? 0) ms", warning: false)
            } catch { self?.mic?.notice("\(choice.name) not added · \(error.localizedDescription)", fix: .models) }
        }
    }
    @objc private func openControlSettings() {
        guard agent == nil, !diagnostics else { return }
        if Permissions.canPost() {
            showControlSettings = false
            mic?.render(.idle)
            return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func toggleScreen() {
        guard agent == nil else { return }
        if visionEnabled { screenAccess.disable(); mic?.render(.idle); return }
        screenAccess.enable(allowRequest: !diagnostics)
        mic?.notice(visionEnabled ? "Screen enabled while listening" : "Allow Screen Recording in Settings", warning: !visionEnabled)
    }
    func openMenu(_ page: MicPage) { mic?.showMenu(page) }

    func setup(_ page: MicPage, width: CGFloat) -> ToolSetup? {
        guard [.addServer, .importSkills, .token].contains(page) else { return nil }
        return ToolSetup(page: page, width: width, tools: tools, server: tokenServer) { [weak self] in
            self?.openMenu(page == .importSkills ? .skills : .servers)
        }
    }
    private func saveWorkflow() {
        guard agent?.busy != true, let id = memory.lastCompletedID else { return }
        submit("Save the successful workflow from task #\(id) as a reusable skill. Recall that task first. Do not run it again.")
    }
    private func editFile(_ file: Workspace.File?) {
        manage(.files) { ToolsPanel().edit(file, in: memory) }
    }
    private func manage(_ page: MicPage, change: () throws -> Void) {
        do { try change() }
        catch { mic?.notice((error as? Issue)?.errorDescription ?? "Couldn’t update Tools.") }
        if page == .files { openMenu(page) }
    }
    private func test(_ server: MCPServer) {
        mic?.notice("Testing \(server.name)…", warning: false)
        testingServer = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { testingServer = nil } }
            do {
                try await tools.test(server.id)
                try Task.checkCancellation()
                mic?.notice("\(server.name) responded" + (server.enabled ? "" : " · still off"), warning: false)
            } catch { if !Task.isCancelled { mic?.notice((error as? Issue)?.errorDescription ?? "Connection failed") } }
        }
    }
    func options(_ page: MicPage) -> [MicItem] {
        var items = [MicItem]()
        switch page {
        case .main:
            let action = speech != nil ? "Stop listening" : agent?.busy == true ? "Stop" : "Start listening"
            items.append(MicItem(action) { $0.toggleListening() })
            items.append(MicItem("Type a request") { $0.typeRequest() })
            if ink.hasReply {
                items.append(.divider)
                if ink.previous { items.append(MicItem("Previous page of reply") { $0.ink.page(-1) }) }
                if ink.next { items.append(MicItem("Next page of reply") { $0.ink.page(1) }) }
                items.append(MicItem("Dismiss reply") { $0.ink.dismissReply() })
            }
            if !ink.drawings.isEmpty { items.append(MicItem("Erase drawings", .link(.drawings))) }
            let signedIn = GGLogin.signedIn
            let model = chosen?.name ?? decisionModel(signedIn: signedIn)?.title ?? (signedIn ? "GPT-6.1 Terra" : "Choose…")
            items.append(.divider)
            items.append(MicItem("Model", .link(.models), detail: model))
            items.append(MicItem("Voice", .link(.voice), detail: talkKey ? "Hold Option" : "Hands-free"))
            let privateMode = temporary != nil || isolated || defaults.bool(forKey: "temporarySession")
            items.append(MicItem("Sessions", .link(.sessions), detail: privateMode ? "Temporary" : nil))
            items.append(MicItem("Tools", .link(.tools)))
            items.append(MicItem("Settings", .link(.settings)))
            if (agent?.timings ?? lastTiming) != nil { items.append(MicItem("Last request", .link(.timings))) }
            items.append(.divider)
            items.append(MicItem("Quit Skynoob") { _ in NSApp.terminate(nil) })
        case .tools:
            items.append(MicItem("Session files", .link(.files), icon: "doc.text", detail: memory.temporary ? "Temporary" : nil))
            items.append(MicItem("Skills", .link(.skills), icon: "book.closed"))
            items.append(MicItem("MCP servers", .link(.servers), icon: "network"))
        case .files:
            items.append(MicItem("New file…", icon: "plus") { $0.editFile(nil) })
            if memory.files.isEmpty { items.append(MicItem("No text files in this session yet.", .text)) }
            for file in memory.files {
                items.append(.divider)
                if !file.trashed { items.append(MicItem(file.name, icon: "doc.text") { $0.editFile(file) }) }
                items.append(MicItem((file.trashed ? "Restore " : "Trash ") + file.name, icon: file.trashed ? "arrow.uturn.backward" : "trash") { owner in
                    owner.manage(.files) { try owner.memory.editFile(["op": file.trashed ? "restore" : "trash", "name": file.name, "revision": file.revision]) }
                })
            }
        case .addServer, .importSkills, .token: break
        case .skills:
            items.append(MicItem("Save last workflow", icon: "sparkles", enabled: agent?.busy != true && memory.lastCompletedID != nil) { $0.saveWorkflow() })
            items.append(MicItem("Import skills", .link(.importSkills), icon: "square.and.arrow.down"))
            if tools.temporary { items.append(MicItem("Changes last only for this session.", .text)) }
            if tools.skills.isEmpty { items.append(MicItem("After a task, say “Save that workflow as a skill.”", .text)) }
            for skill in tools.skills {
                items.append(.divider)
                items.append(MicItem(skill.name, .toggle(skill.enabled)) { owner in owner.manage(.skills) { try owner.tools.setSkill(skill.id, enabled: !skill.enabled) } })
                items.append(MicItem(skill.detail, .text))
            }
        case .servers:
            items.append(MicItem("Add server", .link(.addServer), icon: "plus"))
            if tools.servers.isEmpty { items.append(MicItem("Say “Add this MCP server” followed by its URL or local path.", .text)) }
            if tools.temporary { items.append(MicItem("Changes last only for this session.", .text)) }
            items.append(MicItem("Tool arguments go to the server. Results can reach your model.", .text))
            for server in tools.servers {
                items.append(.divider)
                items.append(MicItem(server.name, .toggle(server.enabled)) { owner in owner.manage(.servers) { try owner.tools.setServer(server.id, enabled: !server.enabled) } })
                items.append(MicItem(server.endpoint, .text))
                if server.local, !server.arguments.isEmpty {
                    items.append(MicItem("Arguments: " + server.arguments.map(\.debugDescription).joined(separator: " "), .text))
                }
                if !server.local && !tools.temporary {
                    items.append(MicItem("Set token", .link(.token), icon: "key") { $0.tokenServer = server })
                }
                items.append(MicItem("Test connection", icon: "bolt", enabled: testingServer == nil) { $0.test(server) })
            }
        case .models:
            let custom = chosen, signedIn = GGLogin.signedIn
            let picker = decisionModel(signedIn: signedIn)
            items.append(MicItem("GPT-6.1 Terra", .check(custom == nil && picker == nil && signedIn),
                                 detail: signedIn ? "ChatGPT sign-in" : "Sign in through GG Coder",
                                 enabled: signedIn) { $0.useGPT() })
            for model in DecisionModel.allCases {
                let detail = model == .jev ? "Races GPT · faster, less exact" : "Races GPT · Mac controls"
                let available = signedIn ? detail : "OpenRouter only · no GPT"
                items.append(MicItem(model.title, .check(custom == nil && model == picker),
                                     detail: openRouterKey == nil ? "Requires an OpenRouter key" : available,
                                     enabled: openRouterKey != nil) { $0.usePicker(model) })
            }
            for choice in ModelStore.load() {
                items.append(MicItem(choice.name, .check(choice == custom), detail: choice.local ? "On this Mac" : choice.host) { $0.useModel(choice.name) })
            }
            items.append(.divider)
            items.append(MicItem("Add a model…", icon: "plus") { $0.addModel() })
            if let custom { items.append(MicItem("Remove " + custom.name) { $0.removeModel() }) }
            items.append(MicItem(openRouterKey == nil ? "Set OpenRouter key…" : "Change OpenRouter key…") { $0.setKey() })
        case .sessions:
            let session = memory
            items.append(MicItem("New session", icon: "plus") { $0.chooseSession() })
            if let paused = session.lastPaused, agent?.busy != true {
                items.append(MicItem("Resume last task", .check(false), icon: "play", detail: paused) { $0.resumeTask() })
            }
            items.append(MicItem("Temporary session", .toggle(session.temporary), enabled: !isolated) { $0.chooseSession(temporaryMode: !session.temporary) })
            let detail = session.temporary ? "Not saved on this Mac" : "Shared with your selected model"
            items.append(MicItem(detail, .text))
            do {
                for entry in try session.sessions() {
                    let date = entry.updated.formatted(date: .abbreviated, time: .shortened)
                    items.append(MicItem(entry.title, .check(entry.id == session.selected), detail: date) { owner in
                        if entry.id != session.selected { owner.chooseSession(entry.id) }
                    })
                }
            } catch { items.append(MicItem("Couldn’t read saved sessions.", .text)) }
            if !session.shared.isEmpty {
                items.append(.divider)
                items.append(MicItem(session.temporary ? "Temporary preferences" : "Shared preferences", .text))
                for fact in session.shared { items.append(MicItem(fact, .text)) }
            }
        case .voice:
            items.append(MicItem("Hands-free", .check(!talkKey), enabled: !tuning.talk) { if $0.talkKey { $0.toggleTalkKey() } })
            items.append(MicItem("Hold right Option", .check(talkKey)) { if !$0.talkKey { $0.toggleTalkKey() } })
        case .settings:
            items.append(MicItem("Sound effects", .toggle(HaloSound.enabled)) { _ in HaloSound.enabled.toggle() })
            items.append(MicItem("Hold right Option to talk", .toggle(talkKey)) { $0.toggleTalkKey() })
            items.append(MicItem("Dictation…") { $0.editDictation() })
            items.append(MicItem("Microphone mode…") { $0.micMode() })
            if agent == nil {
                items.append(.divider)
                if showControlSettings && !diagnostics { items.append(MicItem("Device Control Settings…") { $0.openControlSettings() }) }
                items.append(MicItem(visionEnabled ? "Disable screen capture" : "Enable Screen Recording…") { $0.toggleScreen() })
            }
        case .drawings:
            for drawing in ink.drawings { items.append(MicItem(drawing.name) { $0.ink.erase(drawing.id) }) }
            items.append(.divider)
            items.append(MicItem("Erase drawings in this window") { $0.ink.erase("window") })
            items.append(MicItem("Erase all drawings") { $0.ink.erase("all") })
        case .timings:
            for line in (agent?.timings ?? lastTiming ?? "").components(separatedBy: "\n") where !line.hasPrefix("  –") {
                for part in line.components(separatedBy: " · ") { items.append(MicItem(part, .text)) }
            }
        }
        return items
    }
}

/// For `--hear --asks`: stands in for the model. It prints each question the agent would put and answers "nothing" about as late as a model would.
private struct AskLog: Brain {
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        print("ask [\(Int(Date().timeIntervalSince1970 * 1000))]: \(turn.speaking ? "talking" : "FINISHED") “\(turn.request)”"); fflush(stdout)
        try await Task.sleep(for: .milliseconds(900))
        return []
    }
}
@MainActor private final class NoHands: Acting {
    func perform(_ move: Move) async throws -> String { "nothing was done" }
}

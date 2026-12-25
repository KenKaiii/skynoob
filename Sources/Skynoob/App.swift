import Agent
import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement

@main @MainActor final class App: NSObject, NSApplicationDelegate {
    private var practiceApp: PracticeApp?
    private var setup: Setup?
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
    private var talkKeys = [Any]()
    private var hearing: Hearing?
    private var vocabulary = Vocabulary()
    private var sound: MacSound?
    private var hearsMac: Bool { tuning.sound || (!isolated && defaults.bool(forKey: "hearMac")) }
    private lazy var startKey = HotKey(1) { [weak self] in if self?.setup == nil { self?.toggleListening() } }
    private lazy var yesKey = HotKey(2) { [weak self] in self?.sayYes() }
    private var offering: Task<Void, Never>?
    private lazy var recorder = TaskRecorder { [weak self] text in self?.mic?.notice(text) }
    private var records: Bool { defaults.bool(forKey: "recordTasks") && !scripted }
    /// ChatGPT's faster speed, which uses more of the plan.
    var fast: Bool { defaults.object(forKey: "fastReplies") as? Bool ?? true }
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
    private var login: Task<Void, Never>?
    private let defaults = UserDefaults.standard
    private lazy var updater = Updater(store: defaults, busy: { [weak self] in self?.agent?.busy == true || self?.speech != nil },
                                       notice: { [weak self] title, detail in self?.mic?.notice(title, detail: detail, warning: false, pending: title.hasSuffix("…")) })
    private var diagnostics: Bool { CommandLine.arguments.contains("--diagnostics") }
    // `gpt`, or `model:` and the name of a model the owner added. Older: a Decisions picker's own name, meaning that picker with GPT.
    private var pick: String { CommandLine.value("--brain") ?? defaults.string(forKey: "brain") ?? "gpt" }
    /// The decision model beside the writer: a preset or an OpenRouter model ID.
    private var picker: String? { CommandLine.value("--picker") ?? defaults.string(forKey: "picker") }
    private var chosen: ModelChoice? { pick.hasPrefix("model:") ? ModelStore.load().first { $0.name == pick.dropFirst(6) } : nil }
    private func decisionModel(signedIn: Bool, added: Bool? = nil) -> DecisionModel? {
        // A named model that is no longer in the list, or cannot be reached, counts as no model, as it did before.
        let none = !(added ?? (chosen != nil)) && pick.hasPrefix("model:")
        return DecisionModel.selected(none ? "gpt" : pick, picker: picker, hasKey: openRouterKey != nil, signedIn: signedIn)
    }

    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let folder = CommandLine.value("--art") {
            // Draws the icon and the disk image's background for build.sh and dmg.sh, then quits.
            do { try Pictures.write(to: URL(fileURLWithPath: folder)) }
            catch { print("skynoob: \(error.localizedDescription)"); fflush(stdout); exit(1) }
            exit(0)
        } else if let mode = CommandLine.value("--update") {
            // `--update check|stage|install|report` walks the update path and prints it. It reads no key and shows no window.
            Updater.probe(mode)
        } else if CommandLine.arguments.contains("--practice") {
            // The setup's practice calendar, opened by the setup as a separate process.
            practiceApp = PracticeApp()
            practiceApp?.show()
        } else {
            mic = MicPanel(owner: self)
            // A measuring run has nothing to show, and its orb would lie over the one in use.
            if CommandLine.value("--probe") == nil { mic?.orderFrontRegardless() }
            Task.detached(priority: .utility) { await Eyes.wakeReader() }
            if diagnostics {
                if let replay = CommandLine.value("--do") {
                    let run = DirectAgent(brain: ReplayBrain(replay), hands: NoHands(), eyes: { Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero) },
                                          status: { [weak self] in self?.receive($0) })
                    run.memory = memory; agent = run
                    run.replace(CommandLine.value("--say") ?? "replay")
                    for request in followUps { run.enqueue(request) }
                }
                // `--notice NAME` (repeatable) shows what a failure looks like without causing it; the name alone lists them.
                let samples = CommandLine.values("--notice")
                if !samples.isEmpty {
                    if CommandLine.arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
                    let known = Issue.samples
                    for name in samples {
                        if let issue = known.first(where: { $0.name == name })?.issue { mic?.notice(issue) }
                        else { print("--notice: " + known.map(\.name).joined(separator: ", ")) }
                    }
                    // Once when they have settled, and again after the longest one should have gone.
                    Task {
                        for wait in [0.6, 21] { try? await Task.sleep(for: .seconds(wait)); print(mic?.noticeFrames ?? ""); fflush(stdout) }
                    }
                } else if CommandLine.arguments.contains("--sessions-menu") {
                    Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.sessions) }
                } else if CommandLine.arguments.contains("--models-menu") {
                    Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.models) }
                } else if CommandLine.arguments.contains("--tools-menu") {
                    Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.tools) }
                } else if CommandLine.arguments.contains("--settings-menu") {
                    Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.settings) }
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
                        if tuning.hints { _ = await readHints(); print("hear: \(vocabulary.words.count) names from the screen"); fflush(stdout) }
                        try await source.start(hints: vocabulary.words, notice: { print("hear: \($0)"); fflush(stdout) }, ready: {
                            print("hear [\(stamp())]: listening, echo cancel \(source.cancelsEcho.withLock { $0 } ? "ON" : "OFF")"); fflush(stdout)
                            if self.tuning.hints { self.keepHints(for: source) }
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
                print("This build: \(BuildID.text)\n" + RunLog.summary() + "\n" + Trust.shared.summary()); fflush(stdout)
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
                        if DecisionModel(rawValue: picker ?? pick) != nil || !GGLogin.signedIn { openRouterKey = OpenRouterKey.load() }
                        if let (brain, _, _) = makeBrain(), let profile = brain.contextPlan?.profile {
                            await brain.warm()
                            func describe(_ profile: ModelContext) -> String { "\(profile.window) tokens · \(profile.advertised ? "advertised" : "estimate")" }
                            if let decision = brain as? DecisionBrain, decision.picker.profile !== profile { print("Picker: " + describe(decision.picker.profile)) }
                            print("Context: " + describe(profile))
                        } else { print("No model available") }
                    case "race":
                        // Real models and the real loop on screens drawn for the purpose: nothing is captured, clicked or typed.
                        openRouterKey = OpenRouterKey.load()
                        if let key = openRouterKey, let model = decisionModel(signedIn: true), let ledger = CommandLine.value("--ledger") {
                            await Race.run(model, key: key, arms: CommandLine.value("--arms") ?? Race.arms, tasks: CommandLine.value("--tasks") ?? Race.tasks,
                                           rounds: Int(CommandLine.value("--rounds") ?? "") ?? 1, ledger: ledger)
                        } else { print("The race needs a decision model, its key and --ledger FILE") }
                    case "list":
                        // Real apps, each window photographed by itself: asks the decision model and never clicks or types.
                        openRouterKey = OpenRouterKey.load()
                        if let key = openRouterKey, let model = decisionModel(signedIn: true), let ledger = CommandLine.value("--ledger") {
                            print(await Probe.list(model, key: key, ledger: ledger))
                        } else { print("The list probe needs a decision model, its key and --ledger FILE") }
                    case "top": print(await Probe.top())
                    case "aim": print(await Probe.aim())
                    case "names": print(Probe.names())
                    case "panes": print(Probe.panes(pages: tuning.pages))
                    case "snap": print(Probe.snap())
                    case "words": print(await Probe.words())
                    case "sound": print(await Probe.sound())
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
            // First launch, or `--setup [step]` to see it again. Nothing is read from the Keychain until the setup reaches its model step.
            let scripts = ["--say", "--do", "--speak", "--listen"].contains { CommandLine.arguments.contains($0) }
            if !scripts, CommandLine.arguments.contains("--setup") || !defaults.bool(forKey: "onboarded") { beginSetup(); return }
            openRouterKey = OpenRouterKey.load()
            // `--say "open Notes"` runs one typed request and quits; used to check the whole path without a microphone.
            let typed = CommandLine.arguments.firstIndex(of: "--say").map { $0 + 1 }.flatMap { CommandLine.arguments.indices.contains($0) ? CommandLine.arguments[$0] : nil }
            if let request = typed ?? (CommandLine.arguments.contains("--do") ? "replay" : nil) {
                scripted = true; logging = true
                guard start(listening: false) else { print("skynoob: not ready"); fflush(stdout); NSApp.terminate(nil); return }
                Task { [weak self] in await self?.prepare(); self?.agent?.replace(request) }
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
            } else { updater.start(); holdShortcut() }
        }
    }
    private func holdShortcut() {
        let shortcut = StartShortcut.chosen(defaults)
        if !startKey.use(shortcut) { mic?.notice("\(shortcut.title) is taken by another app.", fix: .settings) }
    }

    // MARK: First-run setup

    private func beginSetup() {
        mic?.orderOut(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = Setup.menu()
        let asked = CommandLine.value("--setup").flatMap(SetupStep.init)
        let setup = Setup(owner: self, start: asked ?? SetupStep.resuming(defaults.string(forKey: "setupStep")))
        self.setup = setup
        setup.show()
    }
    /// Running from its disk image, or from where macOS puts a download that was never moved.
    var unmoved: Bool { updater.standing == .unmoved }
    /// Opens the disk image's window, with Applications beside the app, and quits: the copy in Applications cannot open while this one runs.
    func showInstaller() {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
        let image = volumes.first { $0.path.hasPrefix("/Volumes/") && FileManager.default.fileExists(atPath: $0.appendingPathComponent("Skynoob.app").path) }
        NSWorkspace.shared.open(image ?? URL(fileURLWithPath: "/Applications", isDirectory: true))
        NSApp.terminate(nil)
    }
    var loggingIn: Bool { login != nil }
    /// Sends the owner to ChatGPT's own login in the browser. `done` hears what went wrong, or nil. Asking again starts it over.
    func logIn(then done: @escaping @MainActor (String?) -> Void) {
        login?.cancel()
        login = Task { [weak self] in
            var trouble: String?
            do { try await ChatGPTLogin.logIn { address in Task { @MainActor in NSWorkspace.shared.open(address) } } }
            catch is CancellationError { return }
            catch { trouble = error.localizedDescription }
            guard let self, !Task.isCancelled else { return }
            login = nil
            if trouble == nil { restart() }
            done(trouble)
        }
    }
    func cancelLogin() { login?.cancel(); login = nil }
    func modelChanged() {
        openRouterKey = OpenRouterKey.load()
        restart()
    }
    var working: Bool { agent?.busy == true }
    /// The setup's practice step: one button sends its one request to the real agent. The control stays out of sight, so nothing is typed or said.
    func runPractice() -> Bool {
        openRouterKey = OpenRouterKey.load()
        ink.quiet = true
        return submit(PracticePhrase.order)
    }
    func endPractice() {
        if agent != nil || speech != nil { stop(interrupted: true) }
        ink.quiet = false
    }
    /// Puts the control back under the menu bar while it is still out of sight, and says where its mark is.
    func controlHome() -> CGRect? {
        mic?.rest(at: nil)
        return mic?.markFrame
    }
    func finishSetup(after mark: OrbitMark? = nil) {
        defaults.set(true, forKey: "onboarded")
        defaults.removeObject(forKey: "setupStep")
        openRouterKey = OpenRouterKey.load()
        mic?.rest(at: nil)
        mic?.arrive(after: mark)
        if !CommandLine.arguments.contains("--setup") { updater.start(); holdShortcut() }
    }
    func setupClosed() {
        setup = nil
        NSApp.setActivationPolicy(.accessory)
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
        func solo(_ brain: any Brain) -> any Brain {
            if tuning.route { return SingleRoute(brain) }
            return tuning.hedge ? HedgedBrain(brain) : brain
        }
        let added = chosen.flatMap { choice in ChatBrain(choice, key: ModelStore.key(for: choice), tuning: tuning).map { (choice: choice, brain: $0) } }
        var writing = tuning
        if !fast { writing.tier = "" }
        let gpt: GPTBrain? = added == nil && GGLogin.signedIn ? GPTBrain(writing) : nil
        if let key = openRouterKey, let model = decisionModel(signedIn: gpt != nil, added: added != nil) {
            // A picker races whichever model is selected. With a key and no ChatGPT login the default writer is reached through OpenRouter, so a key alone can do everything.
            let writer: (any Brain)? = added?.brain ?? gpt ?? ChatBrain(DecisionModel.writer, key: key, tuning: tuning)
            // Beside a decision model the writer gets the same second attempt on a late reply as it does alone.
            let backed: (any Brain)? = tuning.backup ? writer.map { HedgedBrain($0) } : writer
            if let brain = DecisionBrain(model, key: key, fallback: backed, writerName: added?.choice.name ?? "GPT", tuning: tuning) {
                return (brain, added.map { model.label + " + " + $0.choice.name } ?? model.label, added?.choice.side ?? tuning.side)
            }
        }
        if let added { return (solo(added.brain), added.choice.name, added.choice.side ?? tuning.side) }
        return gpt.map { (solo($0), "GPT", tuning.side) }
    }

    private static let screenOff = Issue("Screen Recording is off", advice: "Turn on Skynoob in System Settings.", fix: .open("Open Settings", Doors.screen))
    @discardableResult private func start(listening: Bool) -> Bool {
        showControlSettings = !Permissions.canPost()
        guard !showControlSettings else {
            mic?.notice(Issue("Device Control is off", advice: "Turn on Skynoob in System Settings.", fix: .open("Open Settings", Doors.control)))
            return false
        }
        guard visionEnabled else {
            mic?.notice(Permissions.screen() ? Issue("Screen capture is off", advice: "Turn it back on to use Skynoob.", fix: .settings) : Self.screenOff)
            return false
        }
        guard let (brain, label, side) = makeBrain() else {
            mic?.notice("Log in with ChatGPT or add an OpenRouter key.", fix: .models)
            return false
        }
        // A run made with switches off is recorded apart from normal runs.
        let recorded = label + (CommandLine.value("--tune").map { " [\($0)]" } ?? "")
        let hands = Hands(snap: tuning.snap, cursor: tuning.cursor, brisk: tuning.brisk, keys: tuning.keys, proofs: tuning.proof, bunch: tuning.bunch)
        let eyes = Eyes(live: tuning.live, side: side, prewarm: tuning.prewarm, quality: tuning.quality, webp: tuning.webp && chosen == nil && GGLogin.signedIn,
                        ready: tuning.ready, wide: tuning.wide, brisk: tuning.brisk)
        hands.acted = { eyes.forget(next: $0) }
        let loaded = tuning.loaded
        let calm: (@Sendable (Double, Settle) async -> Void)? = tuning.settle ? { @Sendable since, step in
            await eyes.settle(since: since, after: step, target: hands.target)
            if step == .open, loaded, await Pages.wait() { await eyes.still(for: 0.3, most: 1.2) }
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
        self.hearing = hearing
        agent.settlesByLastStep = tuning.tail
        agent.freshChecks = !tuning.checks
        agent.quickRestart = tuning.restart
        agent.quickHistory = tuning.history
        agent.seesThrough = tuning.whole
        agent.answersStand = tuning.stands
        agent.saysWhy = tuning.stuck
        agent.keepsWork = tuning.keeps
        agent.knowsDeeds = tuning.deeds
        agent.recallsPages = tuning.glances
        agent.readPages(with: eyes)
        agent.standing = isolated ? "" : defaults.string(forKey: "instructions") ?? ""
        holdSound(for: agent)
        agent.beat = Pause(exact: tuning.brisk)
        if tuning.ready { agent.anticipate = { Task { await eyes.prepare(target: hands.target) } } }
        agent.asksAhead = tuning.ahead; agent.during = tuning.during; agent.onward = tuning.onward
        agent.waitsForWords = tuning.caught; agent.countsFromVoice = tuning.silence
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
        var shortcuts = [any Shortcuts]()
        if tuning.scroll {
            shortcuts.append(LocalScroll(pages: tuning.pages, look: { eyes.patch($0) }, changed: { before, rect in await eyes.changed(from: before, in: rect) }))
        }
        if tuning.instant { shortcuts += [LocalCommand(eyes: eyes), LocalOpen(eyes: eyes, target: { hands.target })] }
        if tuning.named { shortcuts.append(LocalPress(eyes: eyes, target: { hands.target })) }
        if !shortcuts.isEmpty { agent.shortcuts = LocalShortcuts(shortcuts) }
        if tuning.missed { agent.missed = { await eyes.stirred() == false } }
        if tuning.renew { agent.turned = { await eyes.turned(since: $0) } }
        if tuning.aim { agent.gone = { await eyes.gone($0, since: $1, first: $2) } }
        if tuning.window { agent.watchWindows() }
        if tuning.ripe { agent.ripen = { try await eyes.ripen($0, target: hands.target, last: $1) } }
        ink.yesKey = scripted ? nil : "tab"
        agent.useScreen(ink)
        agent.record = { run in
            var run = run
            run.brain = recorded
            run.build = BuildID.text
            RunLog.append(run)
        }
        self.agent = agent
        self.hands = hands
        self.eyes = eyes
        ink.watch(with: eyes)
        // The screen stream and the connection to the model stay open while the app is on, like a call, so a request never pays to set them up.
        preparing = Task { [tuning] in
            async let screen: Void = eyes.open()
            if tuning.warm { await brain.warm() }
            await screen
        }
        warming = Task { [weak agent, tuning, preparing] in
            await preparing?.value
            while tuning.warm, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(40))
                if !Task.isCancelled, agent?.sleeping == false { await brain.warm() }
            }
        }
        guard installMonitors() else { stop(issue: Issue("Escape monitor unavailable.")); return false }
        if listening { startVoice(for: agent) } else { receive(.listening) }
        return true
    }

    /// Hears what the Mac plays while Skynoob is on, when the owner has switched that on. A lost stream, such as after a display goes, is started again.
    private func holdSound(for agent: DirectAgent) {
        dropSound()
        guard hearsMac else { return }
        let heard = HeardSound(), first = MacSound(into: heard)
        sound = first
        agent.playing = { heard.told() }
        Task { [weak self] in
            var source = first, failures = 0
            while let self, sound === source {
                do { try await source.listen { }; failures = 0 } catch { failures += 1 }
                guard sound === source else { return }
                guard failures < 3 else { dropSound(); mic?.notice("Couldn’t hear this Mac’s sound.", fix: .settings); return }
                try? await Task.sleep(for: .seconds(2))
                guard sound === source else { return }
                source = MacSound(into: heard); sound = source
            }
        }
    }
    private func dropSound() {
        agent?.playing = nil
        if let sound { Task { await sound.stop() } }
        sound = nil
    }
    private func toggleSound() {
        let on = !defaults.bool(forKey: "hearMac")
        defaults.set(on, forKey: "hearMac")
        if let agent { holdSound(for: agent) }
        if on { mic?.notice("You can ask about videos and calls.", detail: "Their words go to your model with each request.", warning: false) }
    }
    private func readHints() async -> Bool {
        var words = vocabulary
        let new = await words.look()
        vocabulary = words
        return new
    }
    /// While it listens, the names on whatever comes to the front reach the recogniser in the next pause.
    private func keepHints(for source: SpeechInput) {
        Task { [weak self] in
            var scene = Vocabulary.scene(), read = ProcessInfo.processInfo.systemUptime, owed = false
            while let self, self.speech === source {
                try? await Task.sleep(for: .milliseconds(500))
                let now = ProcessInfo.processInfo.systemUptime, next = Vocabulary.scene()
                if next != scene || now - read > 8 {
                    scene = next; read = now
                    if await self.readHints() { owed = true }
                }
                if owed { owed = await !source.hint(self.vocabulary.words) }
            }
        }
    }
    private func startVoice(for agent: DirectAgent) {
        // `--open-mic` is for measuring only: voice processing off, so a test voice played from the Mac's own speaker is heard.
        let source = speechSource(hearing)
        speech = source
        mic?.render(.starting, hearing: hearing)
        session = Task { [weak self] in
            guard let self else { return }
            do {
                if tuning.hints { _ = await readHints() }
                try await source.start(hints: vocabulary.words, notice: { [weak self] message in
                    guard let self, self.speech === source else { return }
                    self.mic?.notice(message)
                }, fetching: { [weak self] in
                    guard let self, self.speech === source else { return }
                    self.mic?.notice("Downloading speech…", detail: "Your Mac needs it once. You can type meanwhile.", pending: true)
                }, ready: { [weak self] in
                    guard let self, self.speech === source else { return }
                    self.receive(.listening)
                    if self.tuning.hints { self.keepHints(for: source) }
                }, receive: { [weak self] revision in
                    guard let self, self.speech === source else { return }
                    agent.ingest(revision)
                })
                if self.speech === source { stop(issue: Issue("Microphone stopped.")) }
            } catch {
                if self.speech === source { stop(issue: error as? Issue ?? Issue("On-device speech could not start. Check your microphone.")) }
            }
        }
    }

    private func installMonitors() -> Bool {
        // Escape stops everything. Using the Mac elsewhere never cancels a request; reaching into the app the agent is working in takes over.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .mouseMoved]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.type == .keyDown || self.agent?.busy == true else { return }
                if event.type == .mouseMoved, self.agent?.movementTarget == nil { return }
                switch OwnerInput.read(event) {
                case .stop: self.stop()
                case .takeover(let pid): self.agent?.takeOver(in: pid)
                case .movement(let pid): self.agent?.moved(in: pid)
                case nil: break
                }
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let stopped = MainActor.assumeIsolated {
                guard OwnerInput.read(event, local: true) == .stop else { return false }
                self?.stop()
                return true
            }
            return stopped ? nil : event
        }
        // Optional talk key: hold the right Option key while speaking; letting go ends the request at once.
        if talkKey {
            let handle: (NSEvent) -> Void = { [weak self] event in
                guard event.keyCode == 61, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Reach.eventTag else { return }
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
        let typed = speech == nil
        switch state {
        case .listening: message = speech == nil ? "Ready" : "Listening"
        case .heard(let text):
            message = "“" + text.suffix(60) + "”"
            if agent?.busy == true { mode = typed ? .typedWork : .working }
        case .working(let note): message = note; mode = typed ? .typedWork : .working
        case .asking(let question):
            message = question; if speech == nil { mode = .reply }
            if tuning.keeps, let speech { Task { await speech.settle() } }
            offerYes(to: question)
        case .yielded: message = "You took over · queue paused"; ended = scripted
        case .finished(let say):
            message = say.isEmpty ? "Done" : say; ended = agent?.busy != true
            if !ended { mode = typed ? .typedWork : .working }
        case .failed(let issue):
            message = issue.errorDescription ?? issue.title; ended = true
            // The setup says it where the owner is looking.
            if setup?.practising != true { mic?.notice(issue) }
        case .stopped: stop(); return
        }
        mic?.render(mode, hearing: hearing)
        if records, agent?.busy == true { recorder.begin() } else { recorder.end() }
        setup?.agent(state)
        guard logging else { return }
        print("skynoob [\(Int(Date().timeIntervalSince1970 * 1000))]:", message)
        if ended, let timings = agent?.timings { print(timings) }
        fflush(stdout)
        guard ended, scripted else { return }
        // `--then "…"` after `--say`: the next request in the same session, so a follow-up can be checked with what came before still remembered.
        if !followUps.isEmpty {
            let next = followUps.removeFirst()
            Task { [weak self] in try? await Task.sleep(for: .milliseconds(1500)); print("skynoob: next request: \(next)"); fflush(stdout); self?.agent?.replace(next) }
        } else { Task { try? await Task.sleep(for: .seconds(1)); NSApp.terminate(nil) } }
    }

    private func pauseVoice(sound: Bool) {
        if sound, speech != nil, !scripted { HaloSound.play(false) }
        session?.cancel(); session = nil
        if let speech { Task { await speech.stop() } }
        speech = nil
    }

    func stop(issue: Issue? = nil, interrupted: Bool = false) {
        pauseVoice(sound: !interrupted)
        offering?.cancel(); yesKey.release()
        mic?.dismissMenu(); mic?.endTyping()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        for key in talkKeys { NSEvent.removeMonitor(key) }
        talkKeys.removeAll()
        testingServer?.cancel(); testingServer = nil
        library?.close()
        hands = nil
        preparing?.cancel(); preparing = nil
        warming?.cancel(); warming = nil
        eyes?.close(); eyes = nil
        dropSound()
        agent?.cancel(interrupted: interrupted || issue != nil)
        lastTiming = agent?.timings ?? lastTiming
        agent = nil
        recorder.end()
        mic?.render(.idle)
        if let issue { mic?.notice(issue) }
        if !interrupted { setup?.stopped() }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard recorder.running else { return .terminateNow }
        stop(interrupted: true)
        Task { await recorder.finish(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) {
        setup?.close()
        stop(interrupted: true)
    }

    // Settings apply at once: an active session restarts with the new choice.
    private func restart() {
        guard agent != nil else { return }
        let listening = speech != nil
        stop(interrupted: true)
        start(listening: listening)
    }
    private func ask(_ title: String, detail: String, placeholder: String, secret: Bool) -> String? {
        let dialog = HaloDialog(title, detail: detail, symbol: secret ? "key" : "pencil", action: "OK")
        let field = dialog.field(nil, placeholder: placeholder, secret: secret, label: title)
        guard dialog.run(hidden: secret) else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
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
    private func resumeTask(_ id: String, group: Bool = false) {
        guard agent != nil || start(listening: false) else { return }
        agent?.resume(id, group: group)
    }
    var questioning: Bool { agent?.questioning == true }
    /// Tab says yes while a question that yes can answer shows. Pressed within 2 s of other typing, or in one of Skynoob's own fields, it stays an ordinary Tab.
    private func offerYes(to question: String) {
        offering?.cancel(); yesKey.release()
        guard setup == nil, !scripted, question.takesYes else { return }
        offering = Task { [weak self] in
            // Long enough that a Tab already on its way is not taken for an answer to a question nobody has read.
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled, let self, questioning {
                let typing = NSApp.keyWindow != nil || CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) < 2
                if typing { yesKey.release() } else { yesKey.hold(kVK_Tab) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !Task.isCancelled { self?.yesKey.release() }
        }
    }
    private func sayYes() {
        offering?.cancel(); yesKey.release()
        guard questioning, submit("yes") else { return }
        mic?.render(speech == nil ? .typedWork : .working, hearing: hearing)
    }
    var typeLabel: String { agent?.draft().label ?? "Type a request" }
    func draft(_ action: DirectAgent.Draft.Action) -> DirectAgent.Draft {
        agent?.draft(action) ?? .init(action, session: memory.selected)
    }
    func typeRequest(_ action: DirectAgent.Draft.Action = .current) {
        if speech != nil { pauseVoice(sound: true) }
        mic?.beginTyping(busy: agent?.busy == true, draft: draft(action))
    }
    @discardableResult func submit(_ text: String, for original: DirectAgent.Draft? = nil) -> Bool {
        guard agent != nil || start(listening: false), let agent else { return false }
        guard agent.submit(text, for: original ?? agent.draft()) else {
            mic?.notice("Task or question changed. Draft kept. Clear it to start again.")
            return false
        }
        return true
    }
    @objc private func setKey() {
        guard let text = ask("OpenRouter key", detail: "Saved in your Keychain, so you only enter it once.", placeholder: "sk-or-v1-…", secret: true) else { return }
        guard OpenRouterKey.valid(text) else {
            mic?.notice("That is not a valid OpenRouter key.", fix: .models)
            return
        }
        mic?.notice("Checking your key…", pending: true)
        Task { [weak self] in
            let trouble = await OpenRouterKey.trouble(text)
            guard let self else { return }
            if let trouble { mic?.notice(trouble); return }
            guard OpenRouterKey.save(text) else { mic?.notice("That key could not be saved.", fix: .models); return }
            mic?.notice("OpenRouter key saved.", warning: false)
            openRouterKey = text
            restart()
        }
    }
    private func editDictation() {
        Task {
            let installed = await DictationSettings.installedAccents()
            let current = DictationSettings(defaults: defaults)
            let panel = DictationPanel()
            guard let next = panel.edit(current, installed: installed), next != current else { return }
            next.save(to: defaults)
            if speech != nil, !CommandLine.arguments.contains("--hear") { restart() }
        }
    }
    private func editInstructions() {
        let dialog = HaloDialog("Custom instructions", detail: "Rules and preferences for every request, such as which browser or folder to use.",
                                symbol: "text.quote", action: "Save")
        let current = defaults.string(forKey: "instructions") ?? ""
        guard let text = dialog.text(current, height: 142, label: "Custom instructions") else { return }
        var next = current
        guard dialog.run(save: {
            next = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard next.utf8.count <= 2_400 else { throw Issue("Too long.", advice: "Keep it under about 2,000 characters.") }
        }), next != current else { return }
        defaults.set(next, forKey: "instructions")
        agent?.standing = next
    }
    private func toggleFast() {
        let on = !fast
        defaults.set(on, forKey: "fastReplies")
        restart()
        if on { mic?.notice("Fast replies are on.", detail: "They use your ChatGPT plan 2.5 times as fast.", warning: false) }
    }
    private func toggleLogin() {
        let item = SMAppService.mainApp
        do {
            if item.status == .enabled { try item.unregister() } else { try item.register() }
            if item.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { mic?.notice("Couldn’t change opening at login.") }
    }
    // The Mac's own sound is cancelled automatically; other voices in the room need the system's Voice Isolation, which only the user can switch on.
    @objc private func micMode() { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }
    /// An older stored choice named the picker as the model. Split it in two before either is changed, so choosing a model keeps the picker.
    private func separate() {
        guard let old = defaults.string(forKey: "brain"), DecisionModel(rawValue: old) != nil else { return }
        if defaults.string(forKey: "picker") == nil { defaults.set(old, forKey: "picker") }
        defaults.set("gpt", forKey: "brain")
    }
    @objc private func useGPT() { separate(); defaults.set("gpt", forKey: "brain"); restart() }
    private func logInToUse() {
        mic?.notice("Finish logging in to ChatGPT in your browser.", pending: true)
        logIn { [weak self] trouble in
            if let trouble { self?.mic?.notice(trouble, fix: .models); return }
            self?.mic?.notice("Logged in to ChatGPT.", warning: false)
            self?.useGPT()
        }
    }
    private func logOut() {
        Task { [weak self] in
            await ChatGPTLogin.logOut()
            self?.restart()
        }
    }
    /// On, or off when it is the one already racing the model.
    private func usePicker(_ model: DecisionModel) {
        let on = decisionModel(signedIn: GGLogin.signedIn) == model
        separate()
        if on { defaults.removeObject(forKey: "picker") } else { defaults.set(model.rawValue, forKey: "picker") }
        restart()
    }
    private func otherDecisionModel() {
        let detail = "Enter the OpenRouter ID of a Decisions model that accepts screenshots and supports choice and noul questions. It will work alongside your writing model."
        guard let name = ask("Decision model", detail: detail, placeholder: "provider/model", secret: false) else { return }
        guard let model = DecisionModel(rawValue: name) else {
            mic?.notice("Use the model ID in provider/model format", fix: .models)
            return
        }
        if decisionModel(signedIn: GGLogin.signedIn) != model { usePicker(model) }
    }
    private func useModel(_ name: String) {
        separate(); defaults.set("model:" + name, forKey: "brain"); restart()
    }
    @objc private func removeModel() {
        guard let choice = chosen else { return }
        ModelStore.save(ModelStore.load().filter { $0.name != choice.name })
        defaults.set("gpt", forKey: "brain"); restart()
    }
    /// Any model from any service or local server that speaks the common chat format. It is tested before it is kept.
    @objc private func addModel() {
        let detail = "Any service or local server with a chat-completions address works: OpenRouter, Gemini, Anthropic, OpenAI, Ollama, LM Studio and others. The key is saved in your Keychain; leave it empty for a local server or a service whose key is already saved. The model is tested once before it is kept."
        let dialog = HaloDialog("Add a model", detail: detail, symbol: "plus", action: "Test and add", width: 400)
        let rows = [("Name", "Shown in the menu", false), ("Address", "https://openrouter.ai/api/v1 or http://localhost:11434/v1", false), ("Model", "The service's name for the model", false), ("Key", "Optional", true)]
        let fields = rows.map { dialog.field($0.0, placeholder: $0.1, secret: $0.2) }
        guard dialog.run() else { return }
        let values = fields.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !values[0].isEmpty, !values[1].isEmpty, !values[2].isEmpty else { return }
        let choice = ModelChoice(name: values[0], address: values[1], model: values[2])
        mic?.notice("Testing \(choice.name)…", pending: true)
        let display = CGDisplayBounds(CGMainDisplayID()), scale = min(1, Double(tuning.side) / max(display.width, display.height, 1))
        Task { [weak self] in
            do {
                let result = try await ModelStore.add(choice, suppliedKey: values[3], width: Int(display.width * scale), height: Int(display.height * scale))
                guard let self else { return }
                defaults.set("model:" + choice.name, forKey: "brain")
                if agent != nil { restart() }
                mic?.notice("\(choice.name) added · first command \(result.test.firstCommandMs ?? 0) ms", warning: false)
            } catch { self?.mic?.notice("\(choice.name) wasn’t added", detail: error.localizedDescription, fix: .models) }
        }
    }
    @objc private func openControlSettings() {
        guard agent == nil, !diagnostics else { return }
        if Permissions.canPost() {
            showControlSettings = false
            mic?.render(.idle)
            return
        }
        if let url = URL(string: Doors.control) { NSWorkspace.shared.open(url) }
    }
    @objc private func toggleScreen() {
        guard agent == nil else { return }
        if visionEnabled { screenAccess.disable(); mic?.render(.idle); return }
        screenAccess.enable(allowRequest: !diagnostics)
        if visionEnabled { mic?.notice("Screen capture is on.", warning: false) } else { mic?.notice(Self.screenOff) }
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
        mic?.notice("Testing \(server.name)…", pending: true)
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
    private func taskRows(_ shown: [SessionMemory.WorkItem], of tasks: [SessionMemory.WorkItem]) -> [MicItem] {
        var items = [MicItem](), groups = Set<String>()
        for task in shown {
            let time = task.nextCheck.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            if task.state == .paused {
                if groups.insert(task.group).inserted, tasks.count(where: { $0.group == task.group && $0.state == .paused }) > 1 {
                    items.append(MicItem("Resume queue", .check(false), icon: "play", detail: task.title) { $0.resumeTask(task.id, group: true) })
                }
                items.append(MicItem("Resume task" + time, .check(false), icon: "play", detail: task.title) { $0.resumeTask(task.id) })
            } else if task.id != agent?.currentID && task.state == .queued {
                items.append(MicItem("Prioritize", .check(false), icon: "arrow.up", detail: task.title) { $0.agent?.prioritize(task.id) })
            } else {
                items.append(MicItem(task.state.rawValue.capitalized + time, .check(false), detail: task.title, enabled: false))
            }
        }
        return items
    }
    private func sessionRows(_ entries: [SessionMemory.Entry]) -> [MicItem] {
        let current = memory.selected
        return entries.map { entry in
            MicItem(entry.title, .check(entry.id == current), detail: entry.updated.formatted(date: .abbreviated, time: .shortened), stay: true) { owner in
                if entry.id != current { owner.chooseSession(entry.id) }
            }
        }
    }
    func options(_ page: MicPage) -> [MicItem] {
        var items = [MicItem]()
        switch page {
        case .main:
            let action = speech != nil ? "Stop listening" : agent?.busy == true ? "Stop" : "Start listening"
            items.append(MicItem(action) { $0.toggleListening() })
            items.append(MicItem(typeLabel) { $0.typeRequest() })
            if agent?.busy == true {
                items.append(MicItem("Replace task", icon: "arrow.triangle.2.circlepath") { $0.typeRequest(.replace) })
            }
            if ink.hasReply {
                items.append(.divider)
                if ink.previous { items.append(MicItem("Previous page of reply") { $0.ink.page(-1) }) }
                if ink.next { items.append(MicItem("Next page of reply") { $0.ink.page(1) }) }
                items.append(MicItem("Dismiss reply") { $0.ink.dismissReply() })
            }
            if !ink.drawings.isEmpty { items.append(MicItem("Erase drawings", .link(.drawings))) }
            let signedIn = GGLogin.signedIn
            let racing = decisionModel(signedIn: signedIn)
            let writer = chosen?.name ?? (signedIn || racing != nil ? "GPT-6.1 Terra" : nil)
            let model = writer.map { name in racing.map { $0.label + " + " + name } ?? name } ?? "Choose…"
            items.append(.divider)
            items.append(MicItem("Model", .link(.models), detail: model))
            items.append(MicItem("Voice", .link(.voice), detail: talkKey ? "Hold Option" : "Hands-free"))
            let privateMode = temporary != nil || isolated || defaults.bool(forKey: "temporarySession")
            items.append(MicItem("Sessions", .link(.sessions), detail: privateMode ? "Temporary" : nil))
            items.append(MicItem("Tools", .link(.tools)))
            items.append(MicItem("Settings", .link(.settings)))
            if (agent?.timings ?? lastTiming) != nil { items.append(MicItem("Last request", .link(.timings))) }
            items.append(.divider)
            if let version = updater.ready {
                items.append(MicItem("Restart to update", .check(false), detail: "Skynoob \(version) is ready") { $0.updater.install() })
            } else {
                items.append(MicItem("Check for Updates…", .check(false), detail: updater.summary, enabled: updater.standing == .ready) { $0.updater.check(manual: true) })
            }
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
            // The models are one choice. With a key and no login the same model is reached through OpenRouter, behind a picker.
            items.append(MicItem("GPT-6.1 Terra", .check(custom == nil && (signedIn || picker != nil)),
                                 detail: signedIn ? "ChatGPT login" : loggingIn ? "Finish in your browser" : "Log in with ChatGPT", stay: signedIn) { owner in
                if signedIn { owner.useGPT() } else { owner.logInToUse() }
            })
            for choice in ModelStore.load() {
                items.append(MicItem(choice.name, .check(choice == custom), detail: choice.local ? "On this Mac" : choice.host, stay: true) { $0.useModel(choice.name) })
            }
            items.append(.divider)
            // A picker is on or off beside whichever model is chosen. The one that stays on with nothing chosen cannot be switched off.
            let kept = custom == nil ? DecisionModel.selected("gpt", hasKey: openRouterKey != nil, signedIn: signedIn) : nil
            var options = DecisionModel.allCases
            if let picker, !options.contains(picker) { options.append(picker) }
            for model in options {
                let detail = "Decision model · Mac controls"
                items.append(MicItem(model.title, .check(model == picker),
                                     detail: openRouterKey == nil ? "Requires an OpenRouter key" : detail,
                                     enabled: openRouterKey != nil && !(model == picker && model == kept), stay: true) { $0.usePicker(model) })
            }
            items.append(MicItem("Other decision model…", icon: "plus", enabled: openRouterKey != nil) { $0.otherDecisionModel() })
            items.append(.divider)
            items.append(MicItem("Add a model…", icon: "plus") { $0.addModel() })
            if let custom { items.append(MicItem("Remove " + custom.name) { $0.removeModel() }) }
            items.append(MicItem(openRouterKey == nil ? "Set OpenRouter key…" : "Change OpenRouter key…") { $0.setKey() })
            if ChatGPTLogin.loggedIn { items.append(MicItem("Log out of ChatGPT") { $0.logOut() }) }
        case .sessions:
            let session = memory
            items.append(MicItem("New session", icon: "plus") { $0.chooseSession() })
            items.append(MicItem("Queue a request", icon: "text.badge.plus") { $0.typeRequest(.queue) })
            // Unfinished tasks and saved sessions both grow with use: the first few here, all of them on a page of their own.
            let tasks = session.workItems, work = HaloLayout.first(tasks)
            if agent?.busy == true { items.append(MicItem("Pause queue", icon: "pause") { $0.agent?.pauseQueue() }) }
            items += taskRows(work.shown, of: tasks)
            if work.more { items.append(MicItem("Unfinished tasks", .link(.tasks), detail: "\(tasks.count)")) }
            items.append(MicItem("Temporary session", .toggle(session.temporary), enabled: !isolated) { $0.chooseSession(temporaryMode: !session.temporary) })
            let detail = session.temporary ? "Not saved on this Mac" : "Shared with your selected model"
            items.append(MicItem(detail, .text))
            do {
                let saved = try session.sessions(), recent = HaloLayout.first(saved)
                items += sessionRows(recent.shown)
                if recent.more { items.append(MicItem("All sessions", .link(.allSessions), detail: "\(saved.count)")) }
            } catch { items.append(MicItem("Couldn’t read saved sessions.", .text)) }
            if !session.shared.isEmpty {
                items.append(.divider)
                items.append(MicItem(session.temporary ? "Temporary preferences" : "Shared preferences", .text))
                for fact in session.shared { items.append(MicItem(fact, .text)) }
            }
        case .tasks:
            let tasks = memory.workItems
            items += taskRows(tasks, of: tasks)
        case .allSessions:
            do { items += sessionRows(try memory.sessions()) } catch { items.append(MicItem("Couldn’t read saved sessions.", .text)) }
        case .voice:
            items.append(MicItem("Hands-free", .check(!talkKey), enabled: !tuning.talk, stay: true) { if $0.talkKey { $0.toggleTalkKey() } })
            items.append(MicItem("Hold right Option", .check(talkKey), stay: true) { if !$0.talkKey { $0.toggleTalkKey() } })
            items.append(.divider)
            items.append(MicItem("Dictation…") { $0.editDictation() })
            items.append(MicItem("Microphone mode…") { $0.micMode() })
        case .shortcut:
            for shortcut in StartShortcut.allCases {
                items.append(MicItem(shortcut.title, .check(shortcut == .chosen(defaults)), stay: true) { owner in
                    owner.defaults.set(shortcut.rawValue, forKey: "startShortcut"); owner.holdShortcut()
                })
            }
        case .settings:
            items.append(MicItem("Start shortcut", .link(.shortcut), detail: StartShortcut.chosen(defaults).keys))
            items.append(MicItem("Open at login", .toggle(SMAppService.mainApp.status == .enabled)) { $0.toggleLogin() })
            items.append(MicItem("Sound effects", .toggle(HaloSound.enabled)) { _ in HaloSound.enabled.toggle() })
            let updates = updater.standing == .ready
            items.append(MicItem("Automatic updates", .toggle(updates && updater.automatic), enabled: updates) { $0.updater.automatic.toggle() })
            items.append(.divider)
            items.append(MicItem("Custom instructions…") { $0.editInstructions() })
            if chosen == nil, GGLogin.signedIn { items.append(MicItem("Fast ChatGPT replies", .toggle(fast)) { $0.toggleFast() }) }
            items.append(MicItem("Hear what this Mac plays", .toggle(defaults.bool(forKey: "hearMac"))) { $0.toggleSound() })
            items.append(MicItem("Save task recordings", .toggle(defaults.bool(forKey: "recordTasks"))) { owner in
                let on = !owner.defaults.bool(forKey: "recordTasks")
                owner.defaults.set(on, forKey: "recordTasks")
                if on { owner.mic?.notice("Recordings go to Movies/Skynoob.", warning: false) }
            })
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

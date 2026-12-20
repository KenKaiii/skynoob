import AVFoundation
import AppKit
import Speech
import ScreenCaptureKit
import Synchronization

enum TrialMode: String { case reference, tabs, canvas, browser, sequence, clock, holdout, unseen, novel, monitor, transfer, interrupt, human }

private final class TrialPicker: NSObject, SCContentSharingPickerObserver, Sendable {
    private let result = AsyncStream.makeStream(of: PickedDisplay.self, bufferingPolicy: .bufferingOldest(1))
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        result.continuation.finish()
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) { result.continuation.finish() }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        if stream == nil, let display = PickedDisplay(filter) { result.continuation.yield(display) }
        result.continuation.finish()
    }
    @MainActor func choose() async throws -> PickedDisplay {
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleDisplay]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self)
        defer { picker.remove(self) }
        picker.isActive = true
        NSApp.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(350))
        guard picker.isActive else { throw Issue("System picker unavailable") }
        let timeout = Task {
            try await Task.sleep(for: .seconds(90))
            result.continuation.finish()
        }
        defer { timeout.cancel() }
        picker.present()
        print("Display picker requested; waiting up to 90 seconds"); fflush(stdout)
        for await display in result.stream { return display }
        throw Issue("No shared display received. Picker cancelled, timed out or unavailable.")
    }
}

// Only the scoring harness knows the permitted target and event family.
actor Pinned: Driving {
    let driver: VisualDesktop
    let pid: pid_t
    let mode: TrialMode
    private(set) var events = 0
    private(set) var clicks = [String]()
    private var lock: WindowKey?
    func pin(_ owner: WindowKey) { lock = owner }
    func refresh(_ screen: Screen) async throws { try await driver.refresh(screen) }
    var inputTime: Double? { get async { await driver.inputTime } }
    init(_ driver: VisualDesktop, pid: pid_t, mode: TrialMode) { self.driver = driver; self.pid = pid; self.mode = mode }
    private func trace(_ phase: String, _ screen: Screen) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        print("focus", phase, "uptime ms", Int(ProcessInfo.processInfo.systemUptime * 1000), "expected", pid,
              "front", front, "captured", screen.key?.pid ?? -1, "window", screen.sight?.frontWindow?.id ?? 0, "completed inputs", events)
        fflush(stdout)
    }
    func observe() async throws -> Screen {
        let screen = try await driver.observe()
        guard lock == nil || screen.sight?.frontWindow == lock, screen.key?.pid == pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            trace("observation rejected", screen)
            throw Issue("Trial lost focus")
        }
        return screen
    }
    func perform(_ action: Action, on screen: Screen) async throws {
        trace("preflight", screen)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              case .interact(let step) = action, let view = screen.sight, let window = view.frontWindow,
              window.pid == pid, view.owner(at: step.point) == window else { throw Issue("Trial lost target") }
        if let lock {
            guard lock == window, events == 0 else { throw Issue("Coordinate window changed or extra action") }
            switch step.input {
            case .click: break
            case .drag(let end) where view.owner(at: end) == lock: break
            default: throw Issue("Unexpected fixture input")
            }
            try await driver.perform(action, on: screen)
            events += 1
            return
        }
        switch (mode, step.input) {
        case (.canvas, .drag(let end)), (.transfer, .drag(let end)):
            guard view.owner(at: end) == window else { throw Issue("Off board") }
        case (.clock, .click), (.holdout, .click), (.unseen, .click), (.novel, .click):
            guard ClockScore.tabs.contains(step.label), step.point.y < window.bounds.minY + 45,
                  view.label(at: step.point, named: step.label) != nil else { throw Issue("Outside Clock tab strip") }
        case (.reference, .click):
            guard events == 0, step.referenceHit != nil, view.title == "Reference trial" else { throw Issue("Not the disposable reference window") }
        case (.monitor, .click):
            guard ["CPU", "Memory", "Energy", "Disk", "Network"].contains(step.label),
                  step.point.y < window.bounds.minY + 45,
                  view.label(at: step.point, named: step.label) != nil else { throw Issue("Outside tab strip") }
        case (.browser, .scroll) where step.point.y > window.bounds.minY + 160:
            guard view.title?.contains("StreamTrial") == true, view.blocks.contains(where: { $0.text.mentions("orchard") }) else { throw Issue("Not the trial tab") }
        case (.tabs, .click), (.sequence, .click), (.interrupt, .click), (.human, .click):
            guard ["Calculator", "Filters", "Devices", "Profiles", "Profile First Aid"].contains(step.label),
                  let row = view.label(at: step.point, named: step.label), view.toolbar(row) else { throw Issue("Not a tab") }
        default:
            if case .scroll = step.input { print("rejected unexpected scroll") }
            throw Issue("Action outside disposable trial")
        }
        if case .scroll(let down) = step.input { print("scroll", down ? "down" : "up") }
        else { print("attempt", mode.rawValue, step.point) }
        do { try await driver.perform(action, on: screen) }
        catch {
            trace("dispatch rejected", screen)
            if let sent = await driver.inputTime {
                events += 1
                print("posted before error uptime ms", Int(sent * 1000), type(of: error))
            }
            throw error
        }
        if let sent = await driver.inputTime { print("posted uptime ms", Int(sent * 1000)) }
        if step.input == .click { clicks.append(step.label) }
        events += 1
    }
    func verify(after screen: Screen) async throws -> String { try await driver.verify(after: screen) }
    func assess(after screen: Screen, action: Action) async throws -> Assessment {
        do {
            let result = try await driver.assess(after: screen, action: action)
            switch result {
            case .achieved: trace("achieved", screen)
            case .progress: trace("progress", screen)
            case .uncertain:
                if mode == .browser, let old = screen.sight, case .interact(let step) = action,
                   let new = try? await driver.observe().sight {
                    let matched = old.blocks.filter { line in new.blocks.contains { $0.text == line.text && abs($0.center.y - line.center.y) > 8 } }
                    print("scroll evidence", old.blocks.count, new.blocks.count, "shifts", matched.count, "point owner", new.owner(at: step.point) == old.frontWindow)
                }
                trace("uncertain", screen)
            case .noEffect: trace("no effect", screen)
            }
            return result
        } catch { trace("verification failed", screen); throw error }
    }
}

#if !REFERENCE_TRIAL
@main
#endif
@MainActor struct LiveTrial {
    static func main() {
        if CommandLine.arguments.contains("--target") { canvas(); return }
        let app = NSApplication.shared
        app.setActivationPolicy(CommandLine.arguments.contains("coordinates") ? .regular : .accessory)
        Task {
            do {
                #if LIVE_COORDINATES
                if CommandLine.arguments.contains("--coordinate-child") { try await coordinateChild(); exit(0) }
                #endif
                try await run()
                exit(0)
            } catch { print("Trial blocked:", error.localizedDescription); exit(1) }
        }
        app.run()
    }
    static func run() async throws {
        let args = CommandLine.arguments.dropFirst()
        guard args.first == "--share-display" else { throw Issue("No capture started. Use --share-display to choose a display in the macOS picker.") }
        #if LIVE_COORDINATES
        let coordinates = Array(args.dropFirst()) == ["coordinates"]
        #else
        let coordinates = false
        #endif
        let modes = try args.dropFirst(coordinates ? 2 : 1).map { argument -> TrialMode in
            guard let mode = TrialMode(rawValue: argument) else { throw Issue("Unknown trial") }
            return mode
        }
        guard !modes.contains(.human) || modes.count == 1 else { throw Issue("Run the microphone trial separately.") }
        _ = NSApplication.shared
        guard CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess() else { throw Issue("Permissions required") }
        let panel = NSPanel(contentRect: CGRect(x: 100, y: 50, width: 30, height: 30), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        defer { SCContentSharingPicker.shared.isActive = false }
        print("Waiting for a display selection in the macOS picker"); fflush(stdout)
        let display = try await TrialPicker().choose()
        print("Display choice received"); fflush(stdout)
        let feed = ScreenFeed(picked: display)
        feed.start()
        defer { feed.stop() }
        #if LIVE_COORDINATES
        if coordinates {
            for (index, sample) in try CoordinateCase.all().enumerated() where sample.foreground == true {
                try await coordinateTrial(index, sample: sample, feed: feed)
            }
            return
        }
        #endif
        for mode in modes.isEmpty ? [.tabs] : modes {
            try Task.checkCancellation()
            try await run(mode, feed: feed)
        }
    }
    private static func run(_ mode: TrialMode, feed: ScreenFeed) async throws {
        let launch = ProcessInfo.processInfo.systemUptime
        let child = Process()
        let pid: pid_t
        switch mode {
        case .reference: throw Issue("Use the separate trial fixture")
        case .clock, .holdout, .unseen, .novel:
            let target = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Clock.app"), configuration: .init())
            pid = target.processIdentifier
        case .monitor:
            let target = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"), configuration: .init())
            pid = target.processIdentifier
        case .canvas, .transfer:
            child.executableURL = Bundle.main.executableURL
            child.arguments = ["--target", mode.rawValue]
            try child.run()
            pid = child.processIdentifier
        case .browser:
            let url = URL(fileURLWithPath: ".build/stream-\(UUID().uuidString).html")
            let rows = (1...80).map { "<p>Observation number \($0) from the orchard.</p>" }.joined()
            let html = """
            <!doctype html><title>StreamTrial Origin</title><body style="font:24px system-ui">\(rows)
            <script>onscroll=()=>document.title='StreamTrial '+(scrollY>100?'Lower':'Origin')</script>
            """
            try html.write(to: url, atomically: true, encoding: .utf8)
            guard let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.org")!) else { throw Issue("Browser unavailable") }
            let target = try await NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: .init())
            pid = target.processIdentifier
        case .tabs, .sequence, .interrupt, .human:
            let target = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/ColorSync Utility.app"), configuration: .init())
            pid = target.processIdentifier
        }
        defer { if child.isRunning { child.terminate() } }
        let planner = Planner(model: LocalAgentModel { stage, duration in
            print("model", stage, "ms", Int(duration * 1000))
        })
        try await planner.prepare()
        let desktop = VisualDesktop(feed: feed, planner: planner)
        let pinned = Pinned(desktop, pid: pid, mode: mode)
        let deadline = ContinuousClock.now + .seconds(60)
        while true {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
               let view = try feed.latest(), view.frontWindow?.pid == pid, !view.tiles.isEmpty,
               mode != .browser || (view.title?.contains("StreamTrial Origin") == true && view.blocks.contains { $0.text.mentions("orchard") }) { break }
            guard ContinuousClock.now < deadline else {
                print("readiness failed", "expected", pid, "front", NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1, "feed", feed.mode)
                throw Issue("Capture not ready")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        if try feed.latest()?.obstructed == true { throw Issue("Another window obscures the trial. No input sent.") }
        print("mode start to ready ms", Int((ProcessInfo.processInfo.systemUptime - launch) * 1000))
        let cases: [(String, String)]
        switch mode {
        case .reference: throw Issue("Use the separate trial fixture")
        case .clock: cases = [("Take me to the stopwatch", "Stopwatch"), ("Where do I set a countdown?", "Timers"),
                              ("Show the time in other cities", "World Clock")]
        case .holdout: cases = [("Show my wake up alerts", "Alarms"), ("I need to time a lap", "Stopwatch"),
                                ("Select Timers then switch to World Clock", "World Clock")]
        case .unseen: cases = [("Switch to the stopwatch then select alarms", "Alarms"),
                               ("How do I see different time zones?", "World Clock")]
        case .monitor: cases = [("Show me how much RAM is in use", "Memory"), ("Switch to Network", "Network")]
        case .novel: cases = [("Where can I track how long a race takes?", "Stopwatch"),
                              ("Show me my scheduled wake ups", "Alarms"),
                              ("Where can I see the local time abroad?", "World Clock")]
        case .transfer: cases = [("Move the red disk onto the green box", "Matched")]
        case .interrupt: cases = [("Click Calculator, wait", ""), ("Select Profiles", "Profiles"), ("Click Devices, stop", "")]
        case .human: cases = []
        case .browser: cases = [("Scroll down", "Lower"), ("Now scroll the other way", "Origin")]
        case .canvas: cases = [("Drag the blue circle to the orange square", "Matched")]
        case .sequence: cases = [("Select Devices then click Filters", "Filters")]
        case .tabs: cases = [("Click Calculator", "Calculator"), ("Show me the hardware this manages", "Devices"),
                     ("Select the Filters tab", "Filters"), ("Where can I inspect the installed color profiles?", "Profiles"),
                     ("Could you click Devices please", "Devices"), ("Select Calculator", "Calculator"),
                     ("Click Filters", "Filters"), ("Please click Profiles", "Profiles"),
                     ("Select Devices", "Devices"), ("Tap Calculator", "Calculator")]
        }
        var first = [Double](), done = [Double]()
        var stopped = false
        let loop = Loop(driver: pinned, planner: planner, stability: .milliseconds(160), allowsReview: false) { state in
            switch state {
            case .paused(let reason):
                stopped = true
                if mode != .human { print("paused", reason) }
                else { print("paused", reason == "Stopped." ? "stop command" : "pipeline or focus failure") }
            case .confirm: print("review required")
            case .clarify: print("clarification")
            default: break
            }
        }
        loop.start()
        defer { loop.cancel() }
        if mode == .human {
            guard try feed.latest()?.title == "Profiles" else { throw Issue("Start the microphone trial on Profiles") }
            try await microphone(loop, driver: pinned, stopped: { stopped })
            return
        }
        if mode == .canvas || mode == .transfer {
            guard let id = try feed.latest()?.frontWindow?.id else { throw Issue("No board") }
            var stable = 0
            while stable < 10 && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
                stable = loop.frontWindowID == id ? stable + 1 : 0
            }
        }
        for (phrase, expected) in cases {
            guard !stopped else { throw Issue("Trial stopped before next task") }
            fflush(stdout)
            let before = await pinned.events
            if mode == .monitor, let view = try feed.latest(), let front = view.frontWindow {
                let tabs = ["CPU", "Memory", "Energy", "Disk", "Network"]
                print("monitor options", view.blocks.filter(view.navigationTab).map(\.text).filter(tabs.contains),
                      "selection", view.segmentedSelection(in: front).map { tabs.firstIndex(of: $0.selected.text) ?? -1 } ?? -1)
            }
            if mode == .clock || mode == .holdout || mode == .unseen || mode == .novel, let view = try feed.latest() {
                print("navigation candidates", view.blocks.filter(view.navigationTab).map(\.text).filter(ClockScore.tabs.contains))
            }
            let start = try await speak(phrase, to: loop)
            print("synthetic stream start ms", Int(start * 1000))
            await loop.idle()
            if expected.isEmpty {
                try await Task.sleep(for: .milliseconds(500))
                let count = await pinned.events - before
                let pass = count == 0 && (phrase.hasSuffix("stop") ? stopped : loop.metrics?.stage == .interrupted && !stopped)
                print("interruption", pass ? "PASS" : "FAIL", "inputs", count, loop.stageTimings ?? "no speech")
                fflush(stdout)
                if !pass { throw Issue("Interruption failed") }
                continue
            }
            if stopped { print("aborted", loop.stageTimings ?? "no speech", "actions", await pinned.events - before) }
            let screen = try await pinned.observe()
            let title = (CGWindowListCopyWindowInfo(.optionIncludingWindow, screen.sight?.frontWindow?.id ?? 0) as? [[String: Any]])?.first?[kCGWindowName as String] as? String
            let correct: Bool
            if mode == .clock || mode == .holdout || mode == .unseen || mode == .novel {
                let selected = ClockScore.selected(screen.sight)
                print("Clock selected", selected ?? "unknown")
                correct = selected == expected
            } else if mode == .monitor {
                let evidence = expected == "Memory" ? "Memory Pressure" : "Packets In"
                correct = screen.sight?.blocks.contains { $0.text.mentions(evidence) } == true
            } else { correct = mode == .browser ? title?.contains("StreamTrial " + expected) == true : title?.tokens == expected.tokens }
            let count = await pinned.events - before
            let route: [String]
            switch mode {
            case .clock, .holdout, .unseen, .novel, .monitor, .tabs, .sequence, .interrupt:
                let intermediate: [String] = switch mode {
                case .holdout: ["Timers"]
                case .unseen: ["Stopwatch"]
                case .sequence: ["Devices"]
                default: []
                }
                route = (phrase.contains(" then ") ? intermediate : []) + [expected]
            default: route = []
            }
            let clicked = await pinned.clicks
            let ordered = route.isEmpty || Array(clicked.suffix(count)) == route
            let pass = !stopped && correct && ordered && count == max(1, route.count) && loop.metrics?.stage == .complete
            if pass, let sent = loop.metrics?.dispatched, let verified = loop.metrics?.finished {
                first.append(sent - start); done.append(verified - start)
            }
            print(phrase, pass ? "PASS" : "FAIL", "title", correct, "actions", count, loop.stageTimings ?? "no speech")
            fflush(stdout)
        }
        let required = cases.filter { !$0.1.isEmpty }.count
        print("verified", first.count, "/", required, "dispatch", TurnMetrics.distribution(first), "completion", TurnMetrics.distribution(done))
        if first.count != required { throw Issue("Some tasks did not pass") }
    }
    static func speak(_ phrase: String, to loop: Loop) async throws -> Double {
        let speech = SpeechInput()
        let module = try await SpeechInput.makeTranscriber(for: Locale(identifier: "en_US"))
        let analyzer = try await SpeechInput.makeAnalyzer(for: [module])
        let converter = try await AnalyzerInputConverter.converter(compatibleWith: [module])
        let (stream, sink) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: stream)
        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.46
        let (buffers, output) = AsyncThrowingStream.makeStream(of: (Double, [Float]).self)
        synth.write(utterance) { @Sendable audio in
            guard let pcm = audio as? AVAudioPCMBuffer, pcm.frameLength > 1 else { output.finish(); return }
            guard let channel = pcm.floatChannelData?[0], pcm.format.channelCount == 1 else {
                output.finish(throwing: Issue("Expected mono floating-point speech")); return
            }
            output.yield((pcm.format.sampleRate, Array(UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength)))))
        }
        var inputs = [AnalyzerInput]()
        for try await (rate, samples) in buffers {
            let count = AVAudioFrameCount(samples.count)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                  let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { throw Issue("Bad sample rate") }
            pcm.frameLength = count
            pcm.floatChannelData?[0].update(from: samples, count: samples.count)
            inputs += try converter.convert(pcm, at: nil)
        }
        inputs += try converter.flush()
        guard !inputs.isEmpty else { throw Issue("No synthetic audio") }
        let start = ProcessInfo.processInfo.systemUptime
        let task = Task {
            try await speech.transcribe(module.results, origin: start) { result in
                if result.words.allSatisfy(\.final) { print("final ms", Int((ProcessInfo.processInfo.systemUptime - start) * 1000), result.words.map(\.text).joined()) }
                loop.ingest(result)
            }
        }
        var elapsed = 0.0
        for chunk in inputs {
            elapsed += chunk.bufferDuration.seconds
            let wait = start + elapsed - ProcessInfo.processInfo.systemUptime
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            sink.yield(chunk)
        }
        sink.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        try await task.value
        return start
    }
}

private final class Board: NSView {
    var ball = CGRect(x: 85, y: 128, width: 124, height: 124)
    var target = CGRect(x: 510, y: 120, width: 160, height: 160)
    let transfer = CommandLine.arguments.contains("transfer")
    var offset: CGPoint?
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        (transfer ? NSColor.green : .orange).setFill(); target.fill()
        (transfer ? NSColor.red : .blue).setFill(); NSBezierPath(ovalIn: ball).fill()
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard NSBezierPath(ovalIn: ball).contains(p) else { return }
        offset = CGPoint(x: p.x - ball.minX, y: p.y - ball.minY)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let offset else { return }
        let p = convert(event.locationInWindow, from: nil)
        ball.origin = CGPoint(x: p.x - offset.x, y: p.y - offset.y)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        offset = nil
        if target.contains(CGPoint(x: ball.midX, y: ball.midY)) { window?.title = "Matched" }
    }
}

extension LiveTrial {
    static func canvas() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let box = CGRect(x: 0, y: 0, width: 760, height: 400)
        let window = NSWindow(contentRect: box, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Shapes"
        let board = Board(frame: box)
        if board.transfer {
            board.ball.origin = CGPoint(x: .random(in: 485...600), y: .random(in: 25...95))
            board.target.origin = CGPoint(x: .random(in: 35...165), y: .random(in: 160...225))
        }
        window.contentView = board
        window.center(); window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        withExtendedLifetime(window) { app.run() }
    }
}

// Test-only oracle: measure the four known Clock segment backgrounds, not the model's answer.
private enum ClockScore {
    static let tabs = ["World Clock", "Alarms", "Stopwatch", "Timers"]
    static func selected(_ sight: Sight?) -> String? {
        guard let sight, let w = sight.frontWindow else { return nil }
        let samples = tabs.compactMap { tab -> (String, Int)? in
            guard let row = sight.blocks.first(where: { $0.text == tab && $0.center.y < w.bounds.minY + 45 }),
                  let image = sight.crop(CGRect(x: row.center.x - 7, y: row.center.y + 9, width: 14, height: 2)),
                  let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
            c.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            guard let data = c.data else { return nil }
            return (tab, Int(data.load(as: UInt8.self)))
        }.sorted { $0.1 > $1.1 }
        guard samples.count == 4, samples[0].1 > samples[1].1 + 5 else { return nil }
        return samples[0].0
    }
}

extension LiveTrial {
    private static func microphone(_ loop: Loop, driver: Pinned, stopped: @escaping @MainActor () -> Bool) async throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw Issue("Existing microphone permission required") }
        let source = SpeechInput()
        var ready = false, revisions = 0, waits = 0, stops = 0, ended = false
        let audio = Mutex(0.0)
        let launched = ProcessInfo.processInfo.systemUptime
        var peak: Float?, audible = 0, lastStage: TurnMetrics.Stage?
        var started: Double?, firstRevision: Double?, finalRevision: Double?
        let frame = NSScreen.main?.visibleFrame ?? .zero
        let cue = NSPanel(contentRect: CGRect(x: frame.midX - 202, y: frame.minY + 44, width: 404, height: 140),
                          styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
        cue.title = "Skynoob · Local microphone test"
        cue.level = .floating
        cue.hidesOnDeactivate = false
        cue.ignoresMouseEvents = true
        let status = NSTextField(labelWithString: "Preparing microphone…")
        status.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        status.frame = CGRect(x: 20, y: 98, width: 364, height: 22)
        let script = NSTextField(wrappingLabelWithString: "1. Say “Select Calculator” and wait for the switch.\n2. Say “Click Devices, wait” in one breath.\n3. Say “Stop” to finish.")
        script.font = .systemFont(ofSize: 15)
        script.frame = CGRect(x: 20, y: 14, width: 364, height: 70)
        cue.contentView?.addSubview(status)
        cue.contentView?.addSubview(script)
        cue.orderFrontRegardless()
        defer { cue.orderOut(nil) }
        let listener = Task {
            defer { ended = true }
            try await source.start(audioDuration: { seconds in audio.withLock { $0 += seconds } }, ready: {
                ready = true
                started = ProcessInfo.processInfo.systemUptime
                print("microphone startup ms", Int((ProcessInfo.processInfo.systemUptime - launched) * 1000))
                NSSound.beep()
                print("MIC READY: 30 seconds, ColorSync tabs only")
                fflush(stdout)
            }, receive: { revision in
                guard !stopped() else { return }
                revisions += 1
                print("ASR uptime ms", Int(ProcessInfo.processInfo.systemUptime * 1000), "words", revision.words.count,
                      "final", revision.words.allSatisfy(\.final))
                let before = ProcessInfo.processInfo.systemUptime
                if firstRevision == nil { firstRevision = before }
                if finalRevision == nil, !revision.words.isEmpty, revision.words.allSatisfy(\.final) { finalRevision = before }
                if let started, let word = revision.words.first {
                    print("from ready ms: received", Int((before-started)*1000), "word start", Int((word.start-started)*1000), "word end", Int((word.end-started)*1000))
                }
                loop.ingest(revision)
                if let word = revision.words.last, let token = word.text.tokens.last, ["stop", "wait", "cancel"].contains(token) {
                    if stopped() { stops += 1 }
                    else if loop.metrics?.stage == .interrupted { waits += 1 }
                    print("interrupt: word end to ASR ms", Int((before - word.end) * 1000), "handling ms", Int((ProcessInfo.processInfo.systemUptime - before) * 1000))
                }
            })
        }
        let deadline = ContinuousClock.now + .seconds(30)
        while !stopped() && !ended && ContinuousClock.now < deadline {
            if ready {
                let left = max(0, ContinuousClock.now.duration(to: deadline).components.seconds + 1)
                let level = await source.power
                if let level {
                    peak = max(peak ?? level, level)
                    if level > -50 { audible += 1 }
                }
                if let metrics = loop.metrics, metrics.stage != lastStage {
                    lastStage = metrics.stage
                    print("turn", metrics.summary)
                }
                let signal = audio.withLock { $0 } > 0 ? (revisions > 0 ? "Speech detected" : "Speak now") : "Waiting for audio"
                status.stringValue = "Mic on · \(left)s · \(signal)" + (level.map { " · \(Int($0)) dB" } ?? "")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let requestedShutdown = !ended
        loop.cancel()
        await source.stop()
        let seconds = audio.withLock { $0 }
        print("Audio seconds delivered:", Int(seconds), "listening seconds", Int(ProcessInfo.processInfo.systemUptime - (started ?? launched)),
              "max average dB", peak.map { String(Int($0)) } ?? "unavailable", "samples above -50 dB", audible)
        print("ASR results", await source.recognitionResults, "invalid timing", await source.rejectedRanges, "echo gated", await source.mutedResults)
        if seconds == 0 { print("No microphone buffers reached analyzer") }
        else if revisions == 0 { print(peak != nil && audible == 0 ? "Low input: check default mic and gain" : "Audio delivered but no accepted recognition") }
        print("MIC OFF, revisions", revisions, "posted actions", await driver.events, "verified turns", loop.samples.count, "wait revisions", waits, "stop", stops)
        for turn in loop.samples { print(turn.summary) }
        if let firstRevision, let turn = loop.samples.first, let input = turn.dispatched, let completion = turn.finished {
            print("first ASR to dispatch ms", Int((input-firstRevision)*1000), "to verification ms", Int((completion-firstRevision)*1000))
            if let finalRevision { print("first final ASR to dispatch ms", Int((input-finalRevision)*1000)) }
        }
        print("human ASR timestamp estimate dispatch", TurnMetrics.distribution(loop.samples.compactMap { turn in turn.dispatched.map { $0 - turn.start } }),
              "completion", TurnMetrics.distribution(loop.samples.compactMap { turn in turn.finished.map { $0 - turn.start } }))
        do { try await listener.value }
        catch is CancellationError where requestedShutdown && ready { }
        catch { throw Issue("Microphone pipeline ended: " + String(describing: type(of: error))) }
        let title = try await driver.observe().sight?.title
        guard await driver.events == 1, await driver.clicks == ["Calculator"], title == "Calculator",
              loop.samples.count == 1, waits > 0, stops == 1 else { throw Issue("Human trial incomplete") }
    }
}

#if LIVE_COORDINATES
extension LiveTrial {
    static func coordinateChild() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let cases = try CoordinateCase.all()
        guard let index = Int(CommandLine.arguments.last ?? ""), cases.indices.contains(index), cases[index].foreground == true else { throw Issue("Bad case") }
        let sample = cases[index]
        let board = CoordinateBoard(layout: sample.layout, canvas: sample.surface == "canvas")
        final class FixtureWindow: NSWindow {
            override var canBecomeKey: Bool { true }
            override var canBecomeMain: Bool { true }
        }
        let window = FixtureWindow(contentRect: board.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = board
        board.onReceipt = { receipt in
            guard let data = try? JSONEncoder().encode(receipt) else { return }
            print(String(decoding: data, as: UTF8.self)); fflush(stdout)
        }
        window.center(); window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
        try await board.ready()
        print("ready", window.windowNumber); fflush(stdout)
        while window.isVisible { try await Task.sleep(for: .milliseconds(100)) }
    }

    static func coordinateTrial(_ index: Int, sample: CoordinateCase, feed: ScreenFeed) async throws {
        let child = Process(), pipe = Pipe()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--coordinate-child", String(index)]
        child.standardOutput = pipe
        let buffer = Mutex(Data())
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let bytes = handle.availableData
            if bytes.isEmpty { handle.readabilityHandler = nil }
            else { buffer.withLock { $0.append(bytes) } }
        }
        try child.run()
        defer {
            pipe.fileHandleForReading.readabilityHandler = nil
            if child.isRunning { child.terminate() }
        }
        let pid = child.processIdentifier
        let planner = Planner(), pointer = AgentPointer()
        defer { pointer.stop() }
        try await planner.prepare()
        let desktop = VisualDesktop(feed: feed, planner: planner, pointer: pointer)
        let pinned = Pinned(desktop, pid: pid, mode: .reference)
        let deadline = ContinuousClock.now + .seconds(45)
        let owner: WindowKey
        while true {
            try Task.checkCancellation()
            guard child.isRunning, ContinuousClock.now < deadline else { throw Issue("No fresh shared fixture window") }
            let ready = buffer.withLock { String(decoding: $0, as: UTF8.self) }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
               let view = try feed.latest(), let front = view.frontWindow, front.pid == pid,
               front.bounds.size == CGSize(width: 760, height: 264), !view.obstructed, ready.hasPrefix("ready \(front.id)\n") {
                owner = front; break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        await pinned.pin(owner)
        let loop = Loop(driver: pinned, planner: planner, stability: .milliseconds(500), allowsReview: false, continuous: true) { _ in }
        defer { loop.cancel() }
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        guard let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != VisualDesktop.eventTag else { return }
            MainActor.assumeIsolated { pointer.hide(); loop.cancel() }
        }) else { throw Issue("Takeover monitor unavailable") }
        defer { NSEvent.removeMonitor(monitor) }
        loop.start()
        while loop.frontWindowID != owner.id && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        guard loop.frontWindowID == owner.id else { throw Issue("Window lock unavailable") }
        let trace = Mutex([TurnTrace.Event]())
        let start = ProcessInfo.processInfo.systemUptime
        TurnTrace.$sink.withValue({ event in trace.withLock { $0.append(event) } }, operation: {
            loop.ingest(.init(range: start..<(start+0.001), words: [.init(start: start, end: start+0.001, text: sample.request, final: true)]))
        })
        await loop.idle()
        try await Task.sleep(for: .milliseconds(300))
        guard loop.frontWindowID == owner.id, child.isRunning, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw Issue("Takeover or lost target") }
        let records = try buffer.withLock { data in
            try data.split(separator: 10).dropFirst().map { try JSONDecoder().decode(CoordinateCase.Receipt.self, from: Data($0)) }
        }
        let count = await pinned.events
        let status = sample.score(records, valid: records.count == count && (count > 0 || trace.withLock { !$0.contains(where: { $0.stage == .dispatch }) }))
        let forms = trace.withLock { $0.filter { $0.stage == .dispatch }.map(\.target) }
        print("coordinate", sample.surface, status, "forms", forms, "receipts", records.count,
              "errors", sample.errors(records), "completed", loop.samples.count, loop.stageTimings ?? "no samples")
        fflush(stdout)
    }
}
#endif

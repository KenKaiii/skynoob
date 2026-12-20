import AppKit
import AVFoundation
import Speech

// The fixture permits only focus and scroll actions in the disposable child.
private let workflow = CommandLine.arguments.contains("--workflow")
private actor Fixture: Driving {
    let desktop = Desktop()
    private var pending: String?
    private(set) var verified = [String]()
    let pid: pid_t
    init(pid: pid_t) { self.pid = pid }
    func observe() async throws -> Screen {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw Issue("Fixture lost focus") }
        let snapshot = try await desktop.observe()
        guard snapshot.window.hasSuffix(" • Synthetic speech trial") else { throw Issue("Fixture window mismatch") }
        return snapshot
    }
    func perform(_ action: Action, on screen: Screen) async throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let target = action.target(on: screen) else { throw Issue("Fixture lost focus") }
        let name: String
        switch action {
        case .focus where ["Origin", "Destination"].contains(target.label):
            guard !screen.controls.contains(where: { $0.label == target.label && $0.role == "type into field" }) else {
                throw Issue("Redundant focus refused")
            }
            name = target.label
        case .scroll(_, let direction) where workflow && target.role == "scroll": name = "Scroll " + direction
        default: throw Issue("Unexpected action refused")
        }
        try await desktop.perform(action, on: screen)
        pending = name
    }
    func verify(after screen: Screen) async throws -> String {
        let ack = try await desktop.verify(after: screen)
        guard let pending else { throw Issue("Unmatched acknowledgement") }
        verified.append(pending)
        self.pending = nil
        return ack
    }
}

@MainActor @main struct Trial {
    static func main() async {
        do { try await run() }
        catch { print(error.localizedDescription); exit(1) }
    }
    static func run() async throws {
        if CommandLine.arguments.contains("--window") {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: workflow ? 360 : 160), styleMask: [.titled], backing: .buffered, defer: false)
            panel.title = "Synthetic speech trial"
            for (index, name) in ["Origin", "Destination"].enumerated() {
                let field = NSTextField(frame: NSRect(x: 30, y: (workflow ? 298 : 98) - 60 * index, width: 360, height: 30))
                field.placeholderString = name
                field.setAccessibilityLabel(name)
                panel.contentView?.addSubview(field)
                if index == 0 { panel.initialFirstResponder = field }
            }
            var observer: NSObjectProtocol?
            defer { if let observer { NotificationCenter.default.removeObserver(observer) } }
            if workflow {
                let view = NSScrollView(frame: NSRect(x: 30, y: 20, width: 360, height: 190))
                view.hasVerticalScroller = true
                view.autohidesScrollers = false
                view.setAccessibilityLabel("Results")
                let document = NSView(frame: NSRect(x: 0, y: 0, width: 330, height: 1500))
                for i in 0..<50 {
                    let row = NSTextField(labelWithString: "Route \(i+1)")
                    row.frame = NSRect(x: 12, y: 1470 - i * 30, width: 250, height: 24)
                    document.addSubview(row)
                }
                view.documentView = document
                panel.contentView?.addSubview(view)
                document.scroll(NSPoint(x: 0, y: 1310))
                let clip = view.contentView
                let initial = clip.bounds.minY
                clip.postsBoundsChangedNotifications = true
                observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        if clip.bounds.minY < initial - 10 {
                            print(ProcessInfo.processInfo.systemUptime)
                            fflush(stdout)
                        }
                    }
                }
            }
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps: true)
            app.run()
            return
        }
        guard AXIsProcessTrusted() else { throw Issue("Requires existing Accessibility access") }
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = workflow ? ["--window", "--workflow"] : ["--window"]
        let receipt = Pipe()
        child.standardOutput = receipt
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let speech = SpeechInput()
        let planner = Planner()
        try await planner.prepare()
        let driver = Fixture(pid: child.processIdentifier)
        let loop = Loop(driver: driver, planner: planner, stability: .milliseconds(160)) { state in
            switch state {
            case .verified: print("Verified effect")
            case .clarify: print("Unclear")
            case .paused(let reason): print(reason)
            case .confirm(let request): print("Skipped: requires confirmation (\(request.prefix(while: { !$0.isWhitespace })))")
            default: break
            }
        }
        defer { loop.cancel() }
        let module = try await SpeechInput.makeTranscriber(for: Locale(identifier: "en_US"))
        let analyzer = try await SpeechInput.makeAnalyzer(for: [module])
        let converter = try await AnalyzerInputConverter.converter(compatibleWith: [module])
        let (stream, sink) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: stream)
        let synth = AVSpeechSynthesizer()
        let sequence = CommandLine.arguments.contains("--sequence")
        let utterance = AVSpeechUtterance(string: workflow
            ? "Put the cursor in the destination field, then scroll down through the results so I can see more routes."
            : sequence
            ? "Could you focus the destination field first, then move the cursor back to the origin field for me, please?"
            : "Please focus the destination field and leave it ready for me while I decide where I would like to go this afternoon.")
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
        let readyBy = ContinuousClock.now + .seconds(3)
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != child.processIdentifier {
            guard child.isRunning, ContinuousClock.now < readyBy else { throw Issue("Fixture did not become active.") }
            try await Task.sleep(for: .milliseconds(20))
        }
        let screen = try await driver.observe()
        guard screen.controls.contains(where: { $0.label == "Origin" && $0.role == "type into field" }),
              screen.controls.contains(where: { $0.label == "Destination" && $0.role == "field" }) else {
            throw Issue("Expected initial focus in Origin and an accessible Destination")
        }
        var partials = 0, lastWord = 0.0
        loop.start()
        let start = ProcessInfo.processInfo.systemUptime
        let task = Task {
            try await speech.transcribe(module.results, origin: start) { result in
                if result.words.contains(where: { !$0.final }) { partials += 1 }
                lastWord = result.words.last?.end ?? lastWord
                loop.ingest(result)
            }
        }
        var elapsed = 0.0
        for input in inputs {
            elapsed += input.bufferDuration.seconds
            let wait = start + elapsed - ProcessInfo.processInfo.systemUptime
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            sink.yield(input)
        }
        sink.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        try await task.value
        await loop.idle()
        print("\(partials) partials. \(loop.timings)")
        print("Step ms:", loop.stepTimes)
        let verified = await driver.verified
        print("Verified order: \(verified)")
        let expected = workflow ? ["Destination", "Scroll down"] : sequence ? ["Destination", "Origin"] : ["Destination"]
        guard verified == expected else { throw Issue("Incomplete or out-of-order work") }
        guard partials > 0, loop.effectDuringSpeech else { throw Issue("No verified mid-speech effect.") }
        guard loop.lastEffectDuringSpeech else { throw Issue("Work remained after speech ended.") }
        if workflow {
            loop.cancel()
            child.terminate()
            child.waitUntilExit()
            let data = try receipt.fileHandleForReading.readToEnd() ?? Data()
            let timestamps = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { Double($0) }
            guard timestamps.contains(where: { $0 >= start && $0 < lastWord }) else {
                throw Issue("The target did not confirm document movement during speech.")
            }
            print("Document movement confirmed by target")
        }
    }
}

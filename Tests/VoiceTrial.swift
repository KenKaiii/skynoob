import AppKit
import AVFoundation
import Speech
import Synchronization

/// Spoken requests and answers with real pauses, from files of a synthetic voice, through the Mac's own recogniser and the real loop, timed as in the app.
/// The model is scripted and nothing is clicked or typed. `.build/VoiceTrial [--voice Karen] [--rounds 3] [--only "yes after 1 s"] [--log] [--tune keeps=0]`
private final class Speaker: @unchecked Sendable {
    private let queue = Mutex([Float]()), rate = 48_000.0
    private let marks = Mutex((said: 0.0, busy: false))
    /// When the last clip ended.
    var ended: Double { marks.withLock { $0.said } }
    var busy: Bool { marks.withLock { $0.busy } }

    func say(_ samples: [Float]) { marks.withLock { $0.busy = true }; queue.withLock { $0 += samples } }

    /// One buffer after another at the speed of a microphone: the clip when there is one, otherwise the faint noise of a room.
    func stream(to target: AVAudioFormat, hearing: Hearing?) throws -> AsyncStream<AnalyzerInput> {
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target) else { throw Issue("No converter") }
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let size = 2048
        let convert = converter
        Thread.detachNewThread { [self] in
            var frames = 0.0
            let began = ProcessInfo.processInfo.systemUptime
            while true {
                let due = began + (frames + Double(size)) / rate, wait = due - ProcessInfo.processInfo.systemUptime
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                var block = queue.withLock { samples in
                    let taken = Array(samples.prefix(size))
                    samples.removeFirst(taken.count)
                    if samples.isEmpty, !taken.isEmpty { marks.withLock { $0 = (ProcessInfo.processInfo.systemUptime, false) } }
                    return taken
                }
                block += [Float](repeating: 0, count: size - block.count)
                for index in block.indices { block[index] += Float.random(in: -0.0004...0.0004) }
                frames += Double(size)
                let level = (block.reduce(0) { $0 + $1 * $1 } / Float(size)).squareRoot()
                hearing?.feed(level: level, audioEnd: frames / rate, length: Double(size) / rate, now: ProcessInfo.processInfo.systemUptime)
                guard let input = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(size)),
                      let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(size) * target.sampleRate / rate) + 32) else { return }
                input.frameLength = AVAudioFrameCount(size)
                block.withUnsafeBufferPointer { if let from = $0.baseAddress { input.floatChannelData?[0].update(from: from, count: size) } }
                nonisolated(unsafe) var given = false
                nonisolated(unsafe) let source = input
                var failure: NSError?
                convert.convert(to: out, error: &failure) { _, status in
                    if given { status.pointee = .noDataNow; return nil }
                    given = true; status.pointee = .haveData
                    return source
                }
                if failure == nil, out.frameLength > 0, case .terminated = feed.yield(AnalyzerInput(buffer: out)) { return }
            }
        }
        return stream
    }

    static func clip(_ text: String, voice: String) throws -> [Float] {
        let file = URL.temporaryDirectory.appending(path: "skynoob-voice-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        let speak = Process()
        speak.executableURL = URL(filePath: "/usr/bin/say")
        speak.arguments = ["-v", voice, "-o", file.path, "--data-format=LEF32@48000", text]
        try speak.run(); speak.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)) else { throw Issue("No clip") }
        try audio.read(into: buffer)
        guard let data = buffer.floatChannelData?[0] else { throw Issue("No clip") }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        // The silence a file begins and ends with would blur when the voice began.
        guard let first = samples.firstIndex(where: { abs($0) > 0.004 }), let last = samples.lastIndex(where: { abs($0) > 0.004 }) else { return samples }
        return Array(samples[first...last])
    }
}

/// Answers from the words alone, about as late as the real models do.
private actor Script: Brain {
    let reply: @Sendable (Turn) -> [Step]
    private(set) var turns = [(turn: Turn, at: Double)]()
    init(_ reply: @escaping @Sendable (Turn) -> [Step]) { self.reply = reply }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append((turn, ProcessInfo.processInfo.systemUptime))
        try await Task.sleep(for: .milliseconds(turn.speaking ? 500 : 900))
        return reply(turn)
    }
}

@MainActor private final class Hand: Acting {
    var moves = [Move]()
    func perform(_ move: Move) async throws -> String { moves.append(move); return "sent" }
}

private struct Scene {
    let name: String
    /// What is said, each after a silence of so many seconds: since the clip before it, or since the question was put.
    let said: [(after: Double, text: String)], answers: [(after: Double, text: String)]
    let reply: @Sendable (Turn) -> [Step]
    /// What went wrong, or nil.
    let check: @MainActor (_ moves: [Move], _ turns: [Turn], _ asked: Int, _ last: DirectAgent.Status?) -> String?
}

@main @MainActor private enum VoiceTrial {
    static func value(_ name: String) -> String? { CommandLine.arguments.firstIndex(of: name).map { CommandLine.arguments[$0 + 1] } }

    static func main() async {
        do { try await run(); exit(0) } catch { print("Trial stopped:", (error as? Issue)?.message ?? error.localizedDescription); exit(1) }
    }

    /// Opens the app as soon as it is named, types once the request is whole, and calls it done when both are there.
    private static let shopping: @Sendable (Turn) -> [Step] = { turn in
        let words = turn.request.lowercased(), opened = turn.done.contains { $0.contains("app “Notes”") || $0.contains("open_app") }
        if !opened { return words.contains("notes") ? [Step(.openApp("Notes"))] : turn.speaking ? [] : [Step(.done(""))] }
        if turn.speaking { return [] }
        if turn.done.contains(where: { $0.contains("type “") }) { return [Step(.done(""))] }
        return words.contains("eggs") ? [Step(.type("milk and eggs")), Step(.done(""))] : [Step(.done(""))]
    }
    private static func question(_ text: String) -> @Sendable (Turn) -> [Step] {
        { turn in
            let asked = turn.done.contains { $0.contains("asked the user") }, acted = turn.done.contains { $0.contains("type “") }
            if acted { return [Step(.done(""))] }
            if let answer = turn.answer, !answer.isEmpty { return turn.speaking ? [] : [Step(.type(answer)), Step(.done(""))] }
            return asked ? [Step(.done("no answer came"))] : turn.speaking ? [] : [Step(.confirm(text))]
        }
    }
    private static func answered(_ wanted: String...) -> @MainActor ([Move], [Turn], Int, DirectAgent.Status?) -> String? {
        { moves, _, asked, last in
            guard asked == 1 else { return "asked \(asked) times" }
            guard case .type(let text)? = moves.first, moves.count == 1 else { return "no answer reached the model (\(last.map { "\($0)" } ?? "nothing"))" }
            return wanted.allSatisfy { text.lowercased().contains($0) } ? nil : "heard “\(text)”"
        }
    }
    private static let whole: @MainActor ([Move], [Turn], Int, DirectAgent.Status?) -> String? = { moves, _, _, last in
        moves == [.openApp("Notes"), .type("milk and eggs")] ? nil : "did \(moves.map { Step($0).summary }), ended \(last.map { "\($0)" } ?? "nothing")"
    }

    private static func run() async throws {
        let tuning = Tuning(value("--tune") ?? ""), voice = value("--voice") ?? "Karen", rounds = Int(value("--rounds") ?? "") ?? 1
        let open = "Open the Notes app", rest = "and write down milk and eggs", ask = "Write to Sam"
        let scenes = [
            Scene(name: "no pause", said: [(0, open + " " + rest)], answers: [], reply: shopping, check: whole),
            Scene(name: "pause 0.8 s", said: [(0, open), (0.8, rest)], answers: [], reply: shopping, check: whole),
            Scene(name: "pause 1.6 s", said: [(0, open), (1.6, rest)], answers: [], reply: shopping, check: whole),
            Scene(name: "answer after 0.6 s", said: [(0, ask)], answers: [(0.6, "The second one")], reply: question("Which one?"), check: answered("second")),
            Scene(name: "answer after 1.5 s", said: [(0, ask)], answers: [(1.5, "The second one")], reply: question("Which one?"), check: answered("second")),
            Scene(name: "answer after 6 s", said: [(0, ask)], answers: [(6, "The second one")], reply: question("Which one?"), check: answered("second")),
            Scene(name: "yes after 1 s", said: [(0, ask)], answers: [(1, "Yes")], reply: question("Send it now?"), check: answered("yes")),
            Scene(name: "answer with a pause", said: [(0, ask)],
                  answers: [(1, "The second one"), (0.7, "on the left side")], reply: question("Which one?"), check: answered("second", "left"))
        ]
        .filter { value("--only") == nil || value("--only") == $0.name }
        var lags = [String: [Int]](), good = [String: Int](), wrong = [String]()
        for round in 1...rounds {
            for scene in scenes {
                let (problem, lag) = try await play(scene, tuning, voice)
                if let problem { wrong.append("\(scene.name), round \(round): \(problem)") } else { good[scene.name, default: 0] += 1 }
                if let lag { lags[scene.name, default: []].append(lag) }
            }
        }
        print("voice \(voice), \(rounds) rounds, tune “\(value("--tune") ?? "")”")
        for scene in scenes {
            let times = (lags[scene.name] ?? []).sorted()
            print("  \(scene.name): right \(good[scene.name] ?? 0)/\(rounds), from the end of the voice to the model asked with all of it: \(times.isEmpty ? "–" : "\(times[times.count / 2]) ms (worst \(times.last ?? 0))")")
        }
        for line in wrong { print("  wrong:", line) }
    }

    private static func play(_ scene: Scene, _ tuning: Tuning, _ voice: String) async throws -> (String?, Int?) {
        let speaker = Speaker(), hearing = Hearing(), speech = SpeechInput(hearing: hearing), script = Script(scene.reply), hands = Hand()
        var states = [DirectAgent.Status](), questions = 0, shown = 0.0
        let shot = Shot(jpeg: Data(), width: 100, height: 100, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let agent = DirectAgent(brain: script, hands: hands, eyes: { shot }, calm: { _, _ in }, lull: .milliseconds(tuning.lull),
                                sure: tuning.endpoint > 0 ? .milliseconds(tuning.lull) : tuning.lull < 450 ? .seconds(1) : nil,
                                pause: tuning.endpoint > 0 ? .milliseconds(tuning.endpoint) : nil, steady: .milliseconds(tuning.steady), status: { state in
            if case .asking = state, states.last != state {
                questions += 1; shown = ProcessInfo.processInfo.systemUptime
                if tuning.keeps { Task { await speech.settle() } }
            }
            states.append(state)
        })
        agent.hearing = hearing
        agent.seesThrough = tuning.whole; agent.answersStand = tuning.stands; agent.saysWhy = tuning.stuck; agent.keepsWork = tuning.keeps
        agent.asksAhead = tuning.ahead; agent.during = tuning.during; agent.onward = tuning.onward
        agent.waitsForWords = tuning.caught; agent.countsFromVoice = tuning.silence
        await speech.listen { try speaker.stream(to: $0, hearing: $1) }
        var ready = false
        let listening = Task { try await speech.start(ready: { ready = true }, receive: { revision in
            if CommandLine.arguments.contains("--log") {
                let now = ProcessInfo.processInfo.systemUptime, text = revision.transcript?.text ?? ""
                print("  \(Marks.ms(now - shown)) ms after the question:", revision.transcript?.final == true ? "final" : "so far", "“\(text)”", speaker.busy ? "(still speaking)" : "")
            }
            agent.ingest(revision)
        }) }
        defer { listening.cancel(); agent.cancel(); Task { await speech.stop() } }
        for _ in 0..<500 where !ready { try await Task.sleep(for: .milliseconds(20)) }
        guard ready else { _ = try await listening.value; throw Issue("Not listening") }
        try await Task.sleep(for: .milliseconds(700))

        func speak(_ lines: [(after: Double, text: String)], since start: Double) async throws {
            var from = start
            for line in lines {
                let clip = try Speaker.clip(line.text, voice: voice)
                let wait = from + line.after - ProcessInfo.processInfo.systemUptime
                if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
                speaker.say(clip)
                while speaker.busy { try await Task.sleep(for: .milliseconds(5)) }
                from = speaker.ended
            }
        }
        try await speak(scene.said, since: ProcessInfo.processInfo.systemUptime)
        if !scene.answers.isEmpty {
            for _ in 0..<600 where !agent.questioning { try await Task.sleep(for: .milliseconds(10)) }
            guard agent.questioning else { return ("never asked: \(states.suffix(2))", nil) }
            try await speak(scene.answers, since: shown)
        }
        let quiet = speaker.ended
        for _ in 0..<1200 where agent.busy { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(300))
        if CommandLine.arguments.contains("--log") {
            try await Task.sleep(for: .seconds(3))
            print("  voice ended \(Marks.ms(quiet - shown))")
            for turn in await script.turns { print("  asked at \(Marks.ms(turn.at - shown))", turn.turn.speaking ? "while talking" : "as finished", "answer “\(turn.turn.answer ?? "")”") }
            print("  did", hands.moves.map { Step($0).summary })
        }
        let turns = await script.turns, end = states.last { if case .finished = $0 { true } else { false } }
        let key = scene.answers.last?.text.lowercased().split(separator: " ").last.map(String.init) ?? "eggs"
        let first = turns.first { !$0.turn.speaking && ($0.turn.answer ?? (scene.answers.isEmpty ? $0.turn.request : "")).lowercased().contains(key) }
        return (scene.check(hands.moves, turns.map(\.turn), questions, end), first.map { Marks.ms($0.at - quiet) })
    }
}

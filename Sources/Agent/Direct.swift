import AppKit
import Synchronization

/// Millisecond marks for one stage, filled in by whoever does the work.
final class Marks: Sendable {
    @TaskLocal static var current: Marks?
    private let rows = Mutex<[String]>([])
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    static func note(_ name: String, since start: Double) { current?.rows.withLock { $0.append("\(name) \(ms(now - start))") } }
    var detail: String {
        let rows = rows.withLock { $0 }
        return rows.isEmpty ? "" : " (" + rows.joined(separator: ", ") + ")"
    }
}

// The direct path: hear the request, look at the screen, ask the model, do what it says.
// Nothing in here judges, filters or refuses an action.

package enum Move: Equatable, Sendable {
    case click(CGPoint, right: Bool, count: Int)
    /// Rest the cursor on a point so what only shows under the cursor appears.
    case hover(CGPoint)
    case drag(CGPoint, CGPoint)
    case type(String)
    case key(String)
    case scroll(CGPoint, dx: Int, dy: Int)
    case openURL(URL)
    case openApp(String)
    case wait(Double)
    /// Ask the user before something that cannot be undone. The model decides when; no code does.
    case confirm(String)
    case done(String)
}

package struct Step: Equatable, Sendable {
    package let move: Move
    package let note: String
    package init(_ move: Move, note: String = "") { self.move = move; self.note = note }
    var summary: String {
        let label = note.isEmpty ? "" : " “\(note)”"
        switch move {
        case .click(_, let right, let count): return (right ? "right-click" : count > 1 ? "double-click" : "click") + label
        case .hover: return "hover" + label
        case .drag: return "drag" + label
        case .type(let text): return "type “\(text.prefix(80))”"
        case .key(let keys): return "key \(keys)"
        case .scroll(_, let dx, let dy): return "scroll " + (dy != 0 ? (dy > 0 ? "down \(dy)" : "up \(-dy)") : (dx > 0 ? "right \(dx)" : "left \(-dx)"))
        case .openURL(let url): return "open_url \(url.absoluteString.prefix(120))"
        case .openApp(let name): return "open_app \(name)"
        case .wait(let seconds): return "wait \(Int(seconds * 1000))ms"
        case .confirm(let question): return "asked the user “\(question.prefix(120))”"
        case .done: return "done"
        }
    }
}

/// One picture of the active display, plus what is needed to turn its pixels back into screen points.
package struct Shot: Sendable {
    package let jpeg: Data
    package let width: Int
    package let height: Int
    package let bounds: CGRect
    package init(jpeg: Data, width: Int, height: Int, bounds: CGRect) {
        self.jpeg = jpeg; self.width = width; self.height = height; self.bounds = bounds
    }
    func point(_ x: Double, _ y: Double) -> CGPoint {
        let px = min(max(x, 0), Double(max(width - 1, 0))), py = min(max(y, 0), Double(max(height - 1, 0)))
        return CGPoint(x: bounds.minX + (px + 0.5) * bounds.width / Double(max(width, 1)),
                       y: bounds.minY + (py + 0.5) * bounds.height / Double(max(height, 1)))
    }
}

package struct Turn: Sendable {
    package var request: String
    /// They are still talking: the request may grow and its last word may be cut off.
    package var speaking = false
    /// What they said after the agent asked them something.
    package var answer: String?
    package var earlier: [String]
    package var done: [String]
    package var app: String
    var text: String {
        var lines = [speaking ? "Request so far (they are STILL TALKING; more may follow and the last word may be cut off): \(request)" : "Request (they have finished talking): \(request)"]
        if let answer, !answer.isEmpty { lines.append("Their answer to your question: \(answer)") }
        if !earlier.isEmpty { lines.append("Earlier requests, oldest first:\n" + earlier.joined(separator: "\n")) }
        if !done.isEmpty { lines.append("Already done for this request:\n" + done.joined(separator: "\n")) }
        if !app.isEmpty { lines.append("Frontmost app: \(app)") }
        return lines.joined(separator: "\n")
    }
}

package protocol Brain: Sendable {
    func next(_ turn: Turn, shot: Shot) async throws -> [Step]
    /// Steps as the model writes them, so the first can run while the rest is still being written.
    func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws
}
package extension Brain {
    func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        for step in try await next(turn, shot: shot) { await each(step) }
    }
}

@MainActor package protocol Acting: AnyObject {
    func perform(_ move: Move) async throws -> String
}

enum Reply {
    static func steps(_ text: String, shot: Shot) throws -> [Step] {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any] else {
            throw Issue("Model reply was not readable")
        }
        let raw = object["actions"] as? [[String: Any]] ?? (object["do"] != nil ? [object] : [])
        return try raw.map { try step($0, shot: shot) }
    }
    /// One command per line, the way the model writes them: `click 812,440 Search box`, `type hello`, `key return`, `done`.
    /// Unknown lines are skipped; blank lines and `nothing` carry no step.
    static func line(_ raw: String, shot: Shot) -> Step? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, !line.hasPrefix("```") else { return nil }
        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        let verb = parts[0].lowercased(), rest = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
        // Leading numbers such as "812,440" or "812, 440 20"; what follows them is a label.
        func numbers(_ most: Int) -> (values: [Double], tail: String) {
            var values = [Double](), token = "", index = rest.startIndex
            while index < rest.endIndex, values.count < most {
                let character = rest[index]
                if character.isNumber || character == "." || (character == "-" && token.isEmpty) { token.append(character) }
                else if character == "," || character == " " { if let value = Double(token) { values.append(value) }; token = "" }
                else { break }
                index = rest.index(after: index)
            }
            if values.count < most, let value = Double(token) { values.append(value); token = "" }
            return (values, String(rest[index...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,")))
        }
        switch verb {
        case "click", "double", "right", "hover":
            let (at, label) = numbers(2)
            guard at.count == 2 else { return nil }
            let point = shot.point(at[0], at[1])
            return Step(verb == "hover" ? .hover(point) : .click(point, right: verb == "right", count: verb == "double" ? 2 : 1), note: label)
        case "drag":
            let (at, label) = numbers(4)
            return at.count == 4 ? Step(.drag(shot.point(at[0], at[1]), shot.point(at[2], at[3])), note: label) : nil
        case "scroll":
            let at = numbers(4).values
            return at.count >= 3 ? Step(.scroll(shot.point(at[0], at[1]), dx: at.count > 3 ? Int(at[3]) : 0, dy: Int(at[2]))) : nil
        case "type": return rest.isEmpty ? nil : Step(.type(rest.replacingOccurrences(of: "\\n", with: "\n")))
        case "key": return rest.isEmpty ? nil : Step(.key(rest))
        case "open": return address(rest).map { Step(.openURL($0)) }
        case "app": return rest.isEmpty ? nil : Step(.openApp(rest))
        case "wait": return Step(.wait(min(max((Double(rest) ?? 500) / 1000, 0), 10)))
        case "confirm": return rest.isEmpty ? nil : Step(.confirm(rest))
        case "done": return Step(.done(rest))
        default: return nil
        }
    }
    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
    }
    static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let full = trimmed.contains(":") ? trimmed : "https://" + trimmed
        return URL(string: full) ?? full.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }
    private static func step(_ action: [String: Any], shot: Shot) throws -> Step {
        let note = action["note"] as? String ?? ""
        func point(_ x: String, _ y: String) throws -> CGPoint {
            guard let px = number(action[x]), let py = number(action[y]) else { throw Issue("Model left out a position") }
            return shot.point(px, py)
        }
        let centre = shot.point(Double(shot.width) / 2, Double(shot.height) / 2)
        let kind = (action["do"] as? String ?? "").lowercased()
        switch kind {
        case "click", "double_click", "right_click":
            let count = kind == "double_click" ? 2 : Int(number(action["count"]) ?? 1)
            let right = kind == "right_click" || (action["button"] as? String)?.lowercased() == "right"
            return Step(.click(try point("x", "y"), right: right, count: min(max(count, 1), 3)), note: note)
        case "drag": return Step(.drag(try point("x", "y"), try point("x2", "y2")), note: note)
        case "type":
            guard let text = action["text"] as? String else { throw Issue("Model left out the text to type") }
            return Step(.type(text), note: note)
        case "key":
            guard let keys = action["keys"] as? String ?? action["key"] as? String else { throw Issue("Model left out the key") }
            return Step(.key(keys), note: note)
        case "scroll":
            let at = (try? point("x", "y")) ?? centre
            return Step(.scroll(at, dx: Int(number(action["dx"]) ?? 0), dy: Int(number(action["dy"]) ?? 0)), note: note)
        case "open_url":
            guard let url = (action["url"] as? String).flatMap(address) else { throw Issue("Model left out the address") }
            return Step(.openURL(url), note: note)
        case "open_app":
            guard let name = action["name"] as? String, !name.isEmpty else { throw Issue("Model left out the app name") }
            return Step(.openApp(name), note: note)
        case "wait": return Step(.wait(min(max((number(action["ms"]) ?? 500) / 1000, 0), 10)), note: note)
        case "confirm":
            guard let question = action["say"] as? String, !question.isEmpty else { throw Issue("Model left out the question") }
            return Step(.confirm(question), note: note)
        case "done": return Step(.done(action["say"] as? String ?? ""), note: note)
        default: throw Issue("Model asked for an unknown action")
        }
    }
}

/// Numbers only for one finished request, so live speed can be judged over many runs. No words, pictures or addresses.
package struct RunRecord: Codable, Sendable {
    package var source: String
    package var brain = ""
    package var outcome: String
    /// First word spoken (or typed request received) to the first action.
    package var firstActionMs: Int?
    /// Last word spoken to the first action; negative means it acted while they were still talking.
    package var firstActionAfterSpeechMs: Int?
    /// How long the words behind the first action had been heard before it ran.
    package var decisionMs: Int?
    package var talkingMs: Int
    /// Last word spoken to the recogniser calling the transcript final.
    package var finalLagMs: Int?
    package var endAfterSpeechMs: Int
    package var endMs: Int
    package var looks: Int
    package var dropped: Int
    package var actions: Int
    package var failed: Int
}

/// One question put to the model: the words heard at that moment and a fresh look at the screen. Its steps arrive one at a time as the model writes them.
@MainActor private final class Thought {
    let heard: String
    let final: Bool
    let doneCount: Int
    let answer: String?
    let started: Double
    let number: Int
    let seen = Marks(), thought = Marks()
    var shotMs = 0, firstMs: Int?, modelMs: Int?
    var steps = [Step](), consumed = 0
    var finished = false
    var failure: (any Error)?
    var task: Task<Void, Never>?
    init(heard: String, final: Bool, doneCount: Int, answer: String?, started: Double, number: Int) {
        self.heard = heard; self.final = final; self.doneCount = doneCount; self.answer = answer; self.started = started; self.number = number
    }
}

/// Hears the request as it is spoken and starts on it before the sentence ends. Speech, looks at the screen, model calls and actions overlap:
/// a plan made from earlier words is used only if the words still stand and nothing has been done since its screenshot; otherwise it is dropped and remade.
@MainActor package final class DirectAgent {
    package enum Status: Equatable, Sendable {
        case listening, heard(String), working(String), asking(String), finished(String), failed(String), yielded, stopped
    }
    package enum Source: String, Sendable { case voice, typed, simulated }

    private let brain: any Brain
    private let hands: any Acting
    private let eyes: @Sendable () async throws -> Shot
    private let report: (Status) -> Void
    private let quiet: Duration
    private let lull: Duration
    private let rounds: Int
    private var voice: (any Replying)?
    private var fragments = [Fragment]()
    private var words = ""
    private var settled = false
    /// A lone "stop", "cancel" or "wait" may be forming; nothing new runs until it settles.
    private var held = false
    private var settle: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var done = [String]()
    private var earlier = [String]()
    private var active = true
    private var asked: (question: String, at: Double)?
    private var answer: String?
    private var source = Source.voice
    /// The current words have already had their run; a late re-send of the same speech must not start another.
    private var ran = false
    private var firstWord: Double?, lastWord: Double?, finalHeard: Double?, wordsAt: Double?
    /// What the agent is saying aloud right now; the same words coming back through the mic are its own voice, not a request.
    private var saying: (tokens: Set<String>, until: Double)?
    package var mute: ((Bool) -> Void)?
    package var record: ((RunRecord) -> Void)?
    package private(set) var timings: String?
    package var busy: Bool { job != nil }
    private var clock: Double { ProcessInfo.processInfo.systemUptime }

    package init(brain: any Brain, hands: any Acting, eyes: @escaping @Sendable () async throws -> Shot,
                 quiet: Duration = .milliseconds(300), lull: Duration = .milliseconds(450), rounds: Int = 40, status: @escaping (Status) -> Void) {
        self.brain = brain; self.hands = hands; self.eyes = eyes; self.quiet = quiet; self.lull = lull; self.rounds = rounds; report = status
    }
    package func useVoice(_ reply: VoiceReply) { voice = reply }
    func setReply(_ reply: any Replying) { voice = reply }

    private static func text(_ parts: some Sequence<Fragment>) -> String {
        parts.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func reset() {
        fragments.removeAll(); words = ""; settled = false; held = false; done = []; ran = false
        asked = nil; answer = nil; firstWord = nil; lastWord = nil; finalHeard = nil; wordsAt = nil
    }

    /// Words as they are spoken. A job starts on the first words and keeps reading `words` as they grow.
    package func ingest(_ revision: Revision, source: Source = .voice) {
        guard active else { return }
        let input = revision.transcript.map { [$0] } ?? revision.words
        if let saying, clock < saying.until {
            let heard = Self.text(input).tokens
            if !heard.isEmpty, heard.allSatisfy(saying.tokens.contains) { return }
        }
        let gap = revision.range.lowerBound - (fragments.last?.end ?? -.infinity)
        // With nothing running, speech after a pause is a new request. While work is running, more speech adds to the same request.
        if job == nil, fragments.isEmpty || (gap > 0.5 && fragments.allSatisfy(\.final)) || (gap >= 0 && settled) { reset(); self.source = source }
        var parts = fragments.filter { $0.end <= revision.range.lowerBound || $0.start >= revision.range.upperBound }
        parts += input
        parts.sort { $0.start < $1.start }
        fragments = parts
        // The last stretch of speech on its own: a lone "stop" there halts work instead of joining the request.
        var tail = [Fragment]()
        for part in parts.reversed() {
            if let next = tail.first, next.start - part.end > 0.5 { break }
            tail.insert(part, at: 0)
        }
        let signal = Interruption(Self.text(tail)) != nil
        let spoken = signal ? Array(parts.dropLast(tail.count)) : parts
        let mark = asked?.at ?? .infinity
        let text = Self.text(spoken.filter { $0.start < mark }), reply = Self.text(spoken.filter { $0.start >= mark })
        held = signal
        if text.tokens != words.tokens || (asked != nil && reply.tokens != (answer ?? "").tokens) {
            voice?.interrupt()
            if asked != nil { answer = reply } else { words = text }
            settled = false
            wordsAt = clock
            if firstWord == nil { firstWord = spoken.first?.start ?? clock }
            lastWord = spoken.map(\.end).max() ?? lastWord
            if !text.isEmpty { report(.heard(asked == nil ? text : reply)) }
        }
        let final = parts.allSatisfy(\.final)
        if final, finalHeard == nil || !settled { finalHeard = clock }
        settle?.cancel(); settle = nil
        // A final transcript is put to the model at once: its answer takes longer than any pause, and it is dropped if they talk on.
        if final, !signal { settled = true }
        else {
            // A lone "stop" waits a moment to be sure nothing follows it. Words that stop changing are treated as finished without
            // waiting for the recogniser to say so: the model's answer takes longer than the lull, and it is dropped if they talk on.
            settle = Task { [weak self, quiet, lull] in
                try? await Task.sleep(for: final ? quiet : lull)
                guard !Task.isCancelled, let self else { return }
                finish(signal: signal ? Interruption(Self.text(tail)) : nil)
            }
        }
        if job == nil, !ran, !words.isEmpty, !signal { job = Task { [weak self] in await self?.run() } }
    }

    private func finish(signal: Interruption?) {
        settle = nil
        if let signal {
            halt(outcome: "stopped by the user")
            reset()
            report(signal == .wait ? .listening : .stopped)
            return
        }
        settled = true
    }

    /// A typed request, or a typed answer to the agent's question.
    package func submit(_ request: String) {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !text.isEmpty else { return }
        if asked != nil, job != nil { answer = text; settled = true; return }
        halt(outcome: "interrupted"); settle?.cancel()
        reset()
        source = .typed; words = text; settled = true
        firstWord = clock; lastWord = clock; wordsAt = clock
        job = Task { [weak self] in await self?.run() }
    }

    /// Simulated speech for checks: one stretch of words with its audio times.
    package func hear(_ text: String, from start: Double, to end: Double, final: Bool) {
        let whole = Fragment(start: start, end: end, text: text, final: final)
        ingest(Revision(range: start..<end, words: [whole], transcript: whole), source: .simulated)
    }

    package func cancel() {
        active = false
        halt(outcome: "stopped by the user"); settle?.cancel(); settle = nil
    }

    /// The user reached into the app the agent is working in: it lets go at once and keeps listening.
    package func yield() {
        guard job != nil else { return }
        halt(outcome: "the user took over"); settle?.cancel()
        reset()
        report(.yielded)
    }

    private func halt(outcome: String) {
        voice?.interrupt()
        guard let job else { return }
        job.cancel(); self.job = nil
        remember(words, done, outcome: outcome)
    }

    private func remember(_ request: String, _ done: [String], outcome: String) {
        let steps = done.isEmpty ? "" : " after: " + done.joined(separator: " ")
        earlier = Array((earlier + ["“\(request)” → \(outcome)\(steps)"]).suffix(6))
    }

    /// A plan made for `heard` still stands if the user only kept talking. While they talk the last word may still change, so it is not compared.
    private func stands(_ thought: Thought) -> Bool {
        let then = thought.heard.tokens, now = words.tokens
        // Asked after they finished: good only for exactly those words. Asked early: good while they have only kept talking.
        return thought.doneCount == done.count && thought.answer == answer && (thought.final ? now == then : now.starts(with: then.dropLast()))
    }

    private func think(app: String, number: Int) -> Thought {
        let thought = Thought(heard: words, final: settled, doneCount: done.count, answer: answer, started: clock, number: number)
        let turn = Turn(request: words, speaking: !settled, answer: answer, earlier: earlier, done: done, app: app)
        thought.task = Task { [eyes, brain] in
            do {
                let began = Marks.now
                let shot = try await Marks.$current.withValue(thought.seen) { try await eyes() }
                let looked = Marks.now
                thought.shotMs = Marks.ms(looked - began)
                try await Marks.$current.withValue(thought.thought) {
                    try await brain.stream(turn, shot: shot) { step in
                        await MainActor.run {
                            if thought.steps.isEmpty { thought.firstMs = Marks.ms(Marks.now - looked) }
                            thought.steps.append(step)
                        }
                    }
                }
                thought.modelMs = Marks.ms(Marks.now - looked)
            } catch { thought.failure = error }
            thought.finished = true
        }
        return thought
    }

    /// Says a few words aloud. The user can talk over it: their words stop it and count as the next request.
    private func say(_ text: String) async {
        guard !text.isEmpty, let voice else { return }
        saying = (Set(text.tokens), .infinity)
        mute?(true)
        _ = await voice.speak(text)
        mute?(false)
        saying = (Set(text.tokens), clock + 0.6)
    }

    private func run() async {
        let began = clock
        var lines = [String]()
        var thoughts = [Thought]()
        /// The plan being carried out while the model is still writing it.
        var plan: Thought?
        var acts = [String](), slow = false, actStart = 0.0
        var put = "", lastPut = 0.0
        var looks = 0, dropped = 0, actions = 0, failed = 0
        var firstAction: Double?, basis: Double?
        var questionAt: Double?
        defer {
            for thought in thoughts { thought.task?.cancel() }
            plan?.task?.cancel()
        }

        func end(_ status: Status, outcome: String) {
            guard !Task.isCancelled else { return }
            let start = firstWord ?? began, spoke = lastWord ?? start, now = clock
            var record = RunRecord(source: source.rawValue, outcome: outcome, talkingMs: Marks.ms(spoke - start),
                                   endAfterSpeechMs: Marks.ms(now - spoke), endMs: Marks.ms(now - start),
                                   looks: looks, dropped: dropped, actions: actions, failed: failed)
            var head = [String]()
            if source != .typed {
                record.finalLagMs = finalHeard.map { Marks.ms($0 - spoke) }
                head.append("Speech (\(source.rawValue)): talking \(record.talkingMs) ms · transcript final \(record.finalLagMs.map(String.init) ?? "?") ms after the last word")
            }
            if let firstAction {
                record.firstActionMs = Marks.ms(firstAction - start)
                record.firstActionAfterSpeechMs = Marks.ms(firstAction - spoke)
                record.decisionMs = basis.map { Marks.ms(firstAction - $0) }
                let when = source == .typed ? "" : record.firstActionAfterSpeechMs! < 0 ? " · \(-record.firstActionAfterSpeechMs!) ms BEFORE they stopped talking" : " · \(record.firstActionAfterSpeechMs!) ms after the last word"
                head.append("First action: \(record.firstActionMs!) ms after the first word\(when) · \(record.decisionMs ?? 0) ms after its words were heard")
            }
            lines.append("Total: ended \(record.endMs) ms after the first word\(source == .typed ? "" : ", \(record.endAfterSpeechMs) ms after the last") · \(looks) looks, \(dropped) dropped as stale or early, \(actions) actions, \(failed) failed")
            timings = (head + lines).joined(separator: "\n")
            self.record?(record)
            remember(words, done, outcome: outcome)
            job = nil; ran = true
            report(status)
        }
        func asked(_ thought: Thought) -> String {
            "look \(thought.number)\(thought.final ? "" : " (while talking)"), asked \(Marks.ms(thought.started - (firstWord ?? began))) ms in"
        }
        func drop(_ thought: Thought, _ why: String) {
            dropped += 1
            thought.task?.cancel()
            lines.append("  – \(asked(thought)), dropped after \(Marks.ms(clock - thought.started)) ms: \(why)")
        }
        /// The words this plan was made for still stand.
        func fits(_ thought: Thought) -> Bool {
            let then = thought.heard.tokens, now = words.tokens
            return thought.answer == answer && (thought.final ? now == then : now.starts(with: then.dropLast()))
        }
        /// Ends the plan in hand and, if it did anything, lets the screen catch up before the next look.
        func close(_ thought: Thought) async throws {
            thought.task?.cancel()
            plan = nil
            guard !acts.isEmpty else { return }
            let whole = thought.modelMs.map { "whole reply \($0) ms" } ?? "reply cut short"
            lines.append("L\(asked(thought).dropFirst()) · screenshot \(thought.shotMs) ms\(thought.seen.detail) · first command \(thought.firstMs ?? 0) ms after the picture · \(whole)\(thought.thought.detail) · actions \(Marks.ms(clock - actStart)) ms (\(acts.joined(separator: ", ")))")
            let pause = slow ? 900 : 150
            acts = []; slow = false
            try await Task.sleep(for: .milliseconds(pause))
        }

        report(.working("Thinking…"))
        do {
            while true {
                try Task.checkCancellation()
                if let thought = plan {
                    guard thought.consumed < thought.steps.count else {
                        if thought.finished { try await close(thought) } else { try await Task.sleep(for: .milliseconds(4)) }
                        continue
                    }
                    let step = thought.steps[thought.consumed]
                    thought.consumed += 1
                    let complete = thought.final && settled && words.tokens == thought.heard.tokens
                    switch step.move {
                    case .done(let reply):
                        // While they are still talking a "done" is not believed.
                        guard complete else { try await close(thought); continue }
                        if !acts.isEmpty { actStart = actStart == 0 ? clock : actStart }
                        thought.task?.cancel(); plan = nil
                        if !acts.isEmpty {
                            lines.append("L\(asked(thought).dropFirst()) · screenshot \(thought.shotMs) ms\(thought.seen.detail) · first command \(thought.firstMs ?? 0) ms after the picture · whole reply \(thought.modelMs ?? Marks.ms(clock - thought.started) - thought.shotMs) ms\(thought.thought.detail) · actions \(Marks.ms(clock - actStart)) ms (\(acts.joined(separator: ", ")))")
                        }
                        end(.finished(reply), outcome: "finished")
                        await say(reply)
                        return
                    case .confirm(let question):
                        guard complete else { try await close(thought); continue }
                        try await close(thought)
                        done.append("\(done.count + 1). asked the user “\(question)”")
                        report(.asking(question))
                        await say(question)
                        try Task.checkCancellation()
                        // Whatever they say from here on is the answer, not more of the request.
                        self.asked = (question, clock); answer = nil; settled = false; questionAt = clock
                        continue
                    default:
                        // Words taken back, or a lone "stop" forming: the rest of this plan is stale.
                        guard !held, fits(thought) else { try await close(thought); continue }
                        if acts.isEmpty {
                            for other in thoughts { other.task?.cancel() }
                            dropped += thoughts.count; thoughts.removeAll()
                            actStart = clock
                        }
                        report(.working(step.note.isEmpty ? step.summary : step.note))
                        if firstAction == nil { firstAction = clock; basis = thought.started }
                        let began = clock
                        var result: String
                        do { result = try await hands.perform(step.move) }
                        catch is CancellationError { throw CancellationError() }
                        catch { result = "FAILED: " + ((error as? Issue)?.message ?? "could not do that"); failed += 1 }
                        try Task.checkCancellation()
                        actions += 1
                        acts.append("\(step.summary.prefix { $0 != " " }) \(Marks.ms(clock - began))")
                        done.append("\(done.count + 1). \(step.summary) → \(result)")
                        switch step.move {
                        case .openURL, .openApp: slow = true
                        default: break
                        }
                        continue
                    }
                }
                let waiting = self.asked != nil && (!settled || (answer ?? "").isEmpty)
                if waiting, let questionAt, clock - questionAt > 30 { end(.finished("No answer, so I left it."), outcome: "no answer to its question"); return }
                // Ask the model whenever the words, the answer or what has been done changed. While they talk, several questions overlap.
                let key = "\(words.tokens.joined(separator: " "))|\(settled)|\(done.count)|\(answer ?? "")"
                if !held, !waiting, !words.isEmpty, key != put, settled || (thoughts.count < 4 && clock - lastPut >= 0.5) {
                    guard looks < rounds else { end(.failed("Stopped after \(rounds) looks"), outcome: "gave up"); return }
                    if settled, thoughts.count >= 4 { thoughts.removeFirst().task?.cancel(); dropped += 1 }
                    looks += 1; put = key; lastPut = clock
                    thoughts.append(think(app: NSWorkspace.shared.frontmostApplication?.localizedName ?? "", number: looks))
                }
                // The first plan with something to show is taken up, as soon as its first command is written.
                guard let index = thoughts.firstIndex(where: { !$0.steps.isEmpty || $0.finished }) else {
                    try await Task.sleep(for: .milliseconds(8))
                    continue
                }
                let thought = thoughts.remove(at: index)
                let complete = thought.final && settled && words.tokens == thought.heard.tokens
                // Once they have finished and the whole request is already being answered, an early plan would only cancel that answer and cost a round trip.
                if !thought.final, settled, thoughts.contains(where: { $0.final && stands($0) }) { drop(thought, "set aside, the finished request is already being answered"); continue }
                if let error = thought.failure, thought.steps.isEmpty {
                    // Only a failure on the finished request ends it; an early guess that failed is simply remade.
                    if complete, stands(thought), !(error is CancellationError) { throw error }
                    drop(thought, "failed, asked again")
                    continue
                }
                guard stands(thought) else { drop(thought, "stale, the words or the screen had moved on"); continue }
                if thought.steps.isEmpty {
                    if complete { end(.finished(""), outcome: "finished"); return }
                    drop(thought, "nothing certain yet")
                    continue
                }
                plan = thought; acts = []; slow = false; actStart = 0
            }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            end(.failed((error as? Issue)?.message ?? "Model unreachable · check the connection"), outcome: "failed")
        }
    }
}

/// Keeps the numbers of finished requests on this Mac and sums them up: median and tail, live speech apart from typed and simulated.
package enum RunLog {
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Skynoob/runs.jsonl")
    }
    package static func append(_ record: RunRecord) {
        guard var line = try? JSONEncoder().encode(record) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else { try? line.write(to: file, options: .atomic) }
    }
    static func rank(_ values: [Int], _ share: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count) * share).rounded(.up)) - 1 < 0 ? 0 : Int((Double(sorted.count) * share).rounded(.up)) - 1)]
    }
    static func summary(_ records: [RunRecord]) -> String {
        var lines = [String]()
        for source in ["voice", "simulated", "typed"] {
            let runs = records.filter { $0.source == source }
            guard !runs.isEmpty else { continue }
            let label = source == "voice" ? "LIVE human speech" : source == "simulated" ? "Simulated speech (words fed on a timer)" : "Typed requests"
            lines.append("\(label): \(runs.count) runs")
            for brain in Set(runs.map(\.brain)).sorted() {
                let set = runs.filter { $0.brain == brain }
                func row(_ name: String, _ values: [Int]) -> String {
                    guard let median = rank(values, 0.5), let tail = rank(values, 0.9), let worst = values.max() else { return "    \(name): no data" }
                    return "    \(name): median \(median) ms · 90th percentile \(tail) ms · worst \(worst) ms (n=\(values.count))"
                }
                let outcomes = Dictionary(grouping: set, by: \.outcome).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
                lines.append("  \(brain.isEmpty ? "unknown brain" : brain) · \(set.count) runs · \(outcomes) · \(set.reduce(0) { $0 + $1.failed }) failed actions of \(set.reduce(0) { $0 + $1.actions })")
                lines.append(row("words heard to first action", set.compactMap(\.decisionMs)))
                lines.append(row("first word to first action", set.compactMap(\.firstActionMs)))
                if source != "typed" {
                    lines.append(row("end of speech to first action (negative = acted while talking)", set.compactMap(\.firstActionAfterSpeechMs)))
                    lines.append(row("end of speech to transcript final", set.compactMap(\.finalLagMs)))
                    lines.append(row("end of speech to finished", set.filter { $0.outcome == "finished" }.map(\.endAfterSpeechMs)))
                } else {
                    lines.append(row("request to finished", set.filter { $0.outcome == "finished" }.map(\.endMs)))
                }
            }
        }
        return lines.isEmpty ? "No runs recorded yet." : lines.joined(separator: "\n")
    }
    package static func summary() -> String {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return summary(text.split(separator: "\n").compactMap { try? JSONDecoder().decode(RunRecord.self, from: Data($0.utf8)) })
    }
}

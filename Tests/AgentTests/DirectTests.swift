import Foundation
import CoreGraphics
import Testing
@testable import Agent

private let shot = Shot(jpeg: Data(), width: 960, height: 600, bounds: CGRect(x: 100, y: 50, width: 1920, height: 1200))

@MainActor private final class RecordingHands: Acting {
    var moves = [Move]()
    var failing: Move?
    func perform(_ move: Move) async throws -> String {
        if move == failing { throw Issue("no app named “Nope”") }
        moves.append(move)
        return "sent"
    }
}

private actor ScriptedBrain: Brain {
    private var replies: [[Step]]
    /// Replies for questions asked while the user is still talking; with none left, nothing is certain yet.
    private var early: [[Step]]
    private var held: Bool
    private(set) var turns = [Turn]()
    init(_ replies: [[Step]], early: [[Step]] = [], hold: Bool = false) { self.replies = replies; self.early = early; held = hold }
    func release() { held = false }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append(turn)
        let reply = turn.speaking ? (early.isEmpty ? [] : early.removeFirst()) : (replies.isEmpty ? [Step(.done(""))] : replies.removeFirst())
        while held && !Task.isCancelled { await Task.yield() }
        try Task.checkCancellation()
        return reply
    }
}

/// Writes its first command, then keeps "writing" until released, the way a model's reply streams in.
private actor StreamingBrain: Brain {
    private var released = false
    func release() { released = true }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] { [] }
    func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        guard !turn.speaking else { return }
        await each(Step(.openApp("Notes")))
        while !released { await Task.yield(); try Task.checkCancellation() }
        await each(Step(.type("hello")))
        await each(Step(.done("")))
    }
}

@MainActor private final class Log {
    var states = [DirectAgent.Status]()
    var ended: Bool { states.contains { if case .finished = $0 { true } else if case .failed = $0 { true } else { $0 == .stopped } } }
}

private func said(_ text: String, at start: Double = 0, final: Bool = true) -> Revision {
    Revision(range: start..<(start + 1), words: [], transcript: Fragment(start: start, end: start + 1, text: text, final: final))
}

@MainActor private func agent(_ brain: any Brain, _ hands: RecordingHands, _ log: Log) -> DirectAgent {
    DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .seconds(30)) { log.states.append($0) }
}

@MainActor private func wait(_ done: () async -> Bool) async {
    for _ in 0..<400 where !(await done()) { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor @Suite struct DirectTests {
    @Test func replyMapsPicturePixelsToScreenPoints() throws {
        let steps = try Reply.steps("```json\n{\"actions\":[{\"do\":\"click\",\"x\":480,\"y\":300,\"note\":\"Subscribe\"},{\"do\":\"done\",\"say\":\"\"}]}\n```", shot: shot)
        #expect(steps == [Step(.click(CGPoint(x: 1061, y: 651), right: false, count: 1), note: "Subscribe"), Step(.done(""))])
        #expect(throws: Issue.self) { try Reply.steps("I cannot help with that", shot: shot) }
    }

    @Test func anyAddressIsAcceptedWithoutASiteList() throws {
        #expect(Reply.address("reddit.com")?.absoluteString == "https://reddit.com")
        #expect(Reply.address("https://github.com/search?q=swift")?.absoluteString == "https://github.com/search?q=swift")
        let steps = try Reply.steps(#"{"actions":[{"do":"open_url","url":"news.ycombinator.com"}]}"#, shot: shot)
        #expect(steps == [Step(.openURL(URL(string: "https://news.ycombinator.com")!))])
    }

    // The reported failure: “go to YouTube” was refused as unsafe. No code between the model and the hands may refuse.
    @Test func goToYouTubeAndLoadedLabelsRunWithoutAnyGate() async {
        let youtube = URL(string: "https://www.youtube.com")!
        let risky = ["Delete", "Send", "Pay now", "Sign in", "Password"].map { Step(.click(CGPoint(x: 10, y: 10), right: false, count: 1), note: $0) }
        let brain = ScriptedBrain([[Step(.openURL(youtube)), Step(.done(""))], risky + [Step(.type("hunter2")), Step(.key("return")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        agent.ingest(said("go to YouTube"))
        await wait { log.ended }
        #expect(hands.moves == [.openURL(youtube)])
        #expect(log.states.last == .finished(""))
        log.states.removeAll()
        agent.ingest(said("delete it, pay and sign in", at: 10))
        await wait { log.ended }
        #expect(hands.moves.count == 8)
        #expect(hands.moves.suffix(2) == [.type("hunter2"), .key("return")])
        #expect(await brain.turns.last?.earlier.first?.contains("go to YouTube") == true)
    }

    @Test func failedStepIsToldToTheModelInsteadOfEndingTheTurn() async {
        let brain = ScriptedBrain([[Step(.openApp("Nope"))], [Step(.openApp("Notes")), Step(.done("Opened Notes"))]])
        let hands = RecordingHands(), log = Log()
        hands.failing = .openApp("Nope")
        let agent = agent(brain, hands, log)
        agent.submit("open my notes")
        await wait { log.ended }
        #expect(hands.moves == [.openApp("Notes")])
        #expect(await brain.turns.last?.done.first?.contains("FAILED: no app named “Nope”") == true)
        #expect(log.states.last == .finished("Opened Notes"))
    }

    @Test func standaloneStopEndsListeningButStopInsideARequestIsJustAWord() async {
        let brain = ScriptedBrain([]), hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        agent.ingest(said("Stop."))
        await wait { log.ended }
        #expect(log.states.last == .stopped)
        #expect(await brain.turns.isEmpty)
        log.states.removeAll()
        agent.ingest(said("stop the music", at: 10))
        await wait { log.ended }
        #expect(await brain.turns.last?.speaking == false)
        #expect(await brain.turns.allSatisfy { $0.request == "stop the music" })
    }

    // The owner's example: “go to YouTube” is already opening while “and search up anxiety music” is still being said.
    @Test func workStartsWhileTheyAreStillTalkingAndFinishesWhenTheyStop() async {
        let youtube = URL(string: "https://www.youtube.com")!
        let field = CGPoint(x: 500, y: 90)
        let finish = [Step(.click(field, right: false, count: 1)), Step(.type("anxiety music")), Step(.key("return")), Step(.done(""))]
        let brain = ScriptedBrain([finish], early: [[Step(.openURL(youtube)), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        agent.ingest(said("go to YouTube", final: false))
        await wait { hands.moves.count == 1 }
        #expect(hands.moves == [.openURL(youtube)])
        // An early “done” is not believed: they have not finished the sentence.
        #expect(!log.ended)
        agent.ingest(said("go to YouTube and search up anxiety music"))
        await wait { log.ended }
        #expect(hands.moves == [.openURL(youtube), .click(field, right: false, count: 1), .type("anxiety music"), .key("return")])
        #expect(await brain.turns.first?.speaking == true)
        #expect(await brain.turns.last?.speaking == false)
        #expect(await brain.turns.last?.done.first?.contains("open_url") == true)
        #expect(agent.timings?.contains("while talking") == true)
    }

    @Test func aPlanMadeFromWordsThatWereTakenBackIsDropped() async {
        let brain = ScriptedBrain([[Step(.key("cmd+w")), Step(.done(""))]], early: [[Step(.openApp("Notes"))]], hold: true)
        let hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        agent.ingest(said("open notes", final: false))
        await wait { await brain.turns.count == 1 }
        // The recogniser rewrites what it heard while the first plan is still being made.
        agent.ingest(said("close the window", final: false))
        await brain.release()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(hands.moves.isEmpty)
        agent.ingest(said("close the window"))
        await wait { log.ended }
        #expect(hands.moves == [.key("cmd+w")])
    }

    @Test func wordsThatStopChangingCountAsFinishedWithoutWaitingForTheRecogniser() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(30)) { log.states.append($0) }
        agent.ingest(said("open notes", final: false))
        await wait { log.ended }
        #expect(hands.moves == [.openApp("Notes")])
        #expect(await brain.turns.first?.speaking == true)
        #expect(await brain.turns.last?.speaking == false)
    }

    @Test func aLoneStopHaltsRunningWorkAndTakingOverLetsGo() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true)
        let hands = RecordingHands(), log = Log()
        let first = agent(brain, hands, log)
        first.ingest(said("open notes"))
        await wait { await brain.turns.contains { !$0.speaking } }
        first.ingest(said("stop", at: 3))
        await wait { log.states.contains(.stopped) }
        await brain.release()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(log.states.last == .stopped)
        #expect(hands.moves.isEmpty)

        let second = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true)
        let other = RecordingHands(), record = Log()
        let next = agent(second, other, record)
        next.submit("open notes")
        await wait { await second.turns.count == 1 }
        #expect(next.busy)
        next.yield()
        await second.release()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(record.states.last == .yielded)
        #expect(other.moves.isEmpty && !next.busy)
    }

    @Test func theModelsQuestionWaitsForAnAnswerAndTheAnswerGoesBackToIt() async {
        let brain = ScriptedBrain([[Step(.type("running late")), Step(.confirm("Send it to Sam?")), Step(.key("return"))], [Step(.key("return")), Step(.done("Sent"))]])
        let hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        agent.submit("tell Sam I am running late")
        await wait { log.states.contains(.asking("Send it to Sam?")) }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(hands.moves == [.type("running late")])
        #expect(await brain.turns.count == 1)
        agent.submit("yes")
        await wait { log.ended }
        #expect(hands.moves == [.type("running late"), .key("return")])
        #expect(await brain.turns.last?.answer == "yes")
        #expect(await brain.turns.last?.request == "tell Sam I am running late")
        #expect(log.states.last == .finished("Sent"))
    }

    @Test func runNumbersKeepLiveSpeechApartAndGiveMedianAndTail() {
        func run(_ source: String, _ first: Int, outcome: String = "finished") -> RunRecord {
            var record = RunRecord(source: source, outcome: outcome, talkingMs: 2000, endAfterSpeechMs: first + 500, endMs: first + 2500, looks: 2, dropped: 1, actions: 2, failed: 0)
            record.brain = "GPT"; record.firstActionMs = first; record.firstActionAfterSpeechMs = first - 2000; record.decisionMs = first / 2; record.finalLagMs = 400
            return record
        }
        #expect(RunLog.rank([900, 100, 500], 0.5) == 500)
        #expect(RunLog.rank(Array(1...10), 0.9) == 9)
        #expect(RunLog.rank([], 0.5) == nil)
        let text = RunLog.summary([run("voice", 1000), run("voice", 3000), run("voice", 2000, outcome: "failed"), run("simulated", 700)])
        #expect(text.contains("LIVE human speech: 3 runs"))
        #expect(text.contains("Simulated speech (words fed on a timer): 1 runs"))
        #expect(text.contains("first word to first action: median 2000 ms · 90th percentile 3000 ms · worst 3000 ms (n=3)"))
        #expect(text.contains("1 failed, 2 finished"))
        #expect(RunLog.summary([]) == "No runs recorded yet.")
    }

    @Test func oneLineCommandsAreReadTheWayTheModelWritesThem() {
        let centre = CGPoint(x: 1061, y: 651)
        #expect(Reply.line("click 480,300 Search box", shot: shot) == Step(.click(centre, right: false, count: 1), note: "Search box"))
        #expect(Reply.line("hover 480, 300 timeline", shot: shot) == Step(.hover(centre), note: "timeline"))
        #expect(Reply.line("double 480,300", shot: shot) == Step(.click(centre, right: false, count: 2)))
        #expect(Reply.line("right 480,300 file", shot: shot) == Step(.click(centre, right: true, count: 1), note: "file"))
        #expect(Reply.line("drag 0,0 480,300", shot: shot) == Step(.drag(CGPoint(x: 101, y: 51), centre)))
        #expect(Reply.line("scroll 480,300 -3", shot: shot) == Step(.scroll(centre, dx: 0, dy: -3)))
        #expect(Reply.line("type anxiety music, 2 hours", shot: shot) == Step(.type("anxiety music, 2 hours")))
        #expect(Reply.line(#"type line one\nline two"#, shot: shot) == Step(.type("line one\nline two")))
        #expect(Reply.line("key cmd+l", shot: shot) == Step(.key("cmd+l")))
        #expect(Reply.line("open reddit.com", shot: shot) == Step(.openURL(URL(string: "https://reddit.com")!)))
        #expect(Reply.line("app Google Chrome", shot: shot) == Step(.openApp("Google Chrome")))
        #expect(Reply.line("done It is four o'clock", shot: shot) == Step(.done("It is four o'clock")))
        #expect(Reply.line("confirm Send it to Sam?", shot: shot) == Step(.confirm("Send it to Sam?")))
        // Nothing is tied to a site or an app, and chatter is not a command.
        for skipped in ["", "nothing", "```", "Sure, here you go", "click somewhere"] { #expect(Reply.line(skipped, shot: shot) == nil) }
    }

    @Test func theFirstCommandRunsWhileTheModelIsStillWritingTheRest() async {
        let brain = StreamingBrain(), hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        agent.submit("open notes and type hello")
        await wait { hands.moves.count == 1 }
        #expect(hands.moves == [.openApp("Notes")])
        #expect(!log.ended)
        await brain.release()
        await wait { log.ended }
        #expect(hands.moves == [.openApp("Notes"), .type("hello")])
        #expect(log.states.last == .finished(""))
    }

    @Test func keyCombinations() {
        #expect(KeyCombo("cmd+shift+t") == KeyCombo("Command + Shift + T"))
        #expect(KeyCombo("cmd+shift+t")?.code == 17)
        #expect(KeyCombo("cmd+shift+t")?.flags == [.maskCommand, .maskShift])
        #expect(KeyCombo("Return")?.code == 36)
        #expect(KeyCombo("cmd++")?.code == 24)
        #expect(KeyCombo("hyper+x") == nil)
    }

    @Test func jevPointsFastAndHandsWritingToTheOtherModel() async throws {
        func jev(_ json: String, fallback: (any Brain)?) -> JevBrain { JevBrain(send: { _ in Data(json.utf8) }, fallback: fallback) }
        let turn = Turn(request: "click Subscribe", earlier: [], done: [], app: "Safari")
        let click = #"{"answers":{"action":{"type":"choice","choice":"click","confidence":0.97},"source":{"type":"box","box":{"left":0.4,"top":0.4,"right":0.6,"bottom":0.6},"confidence":0.9},"last":{"type":"noul","noul":0.95}}}"#
        let steps = try await jev(click, fallback: nil).next(turn, shot: shot)
        #expect(steps == [Step(.click(CGPoint(x: 1061, y: 651), right: false, count: 1), note: "Clicking"), Step(.done(""))])
        let written = [Step(.type("hello")), Step(.done(""))]
        for reply in [#"{"answers":{"action":{"type":"choice","choice":"think","confidence":0.99}}}"#,
                      #"{"answers":{"action":{"type":"choice","choice":"click","confidence":0.4}}}"#] {
            #expect(try await jev(reply, fallback: ScriptedBrain([written])).next(turn, shot: shot) == written)
        }
        await #expect(throws: Issue.self) { try await jev(#"{"answers":{"action":{"type":"choice","choice":"think","confidence":0.99}}}"#, fallback: nil).next(turn, shot: shot) }
        // While they are still talking a pick may run early, but it never claims the request is finished.
        var early = turn
        early.speaking = true
        #expect(try await jev(click, fallback: nil).next(early, shot: shot) == [Step(.click(CGPoint(x: 1061, y: 651), right: false, count: 1), note: "Clicking")])
        // An answer to a question is for the model that asked it.
        var answered = turn
        answered.answer = "yes"
        #expect(try await jev(click, fallback: ScriptedBrain([written])).next(answered, shot: shot) == written)
    }

    @Test func signInIsReadFromGGStorage() {
        let stored = Data(#"{"openai-chatgpt":{"accessToken":"abc","baseUrl":"https://api.openai.com/v1","expiresAt":1800000000000},"openrouter":{"accessToken":"x"}}"#.utf8)
        let token = GGLogin.parse(stored)
        #expect(token?.base.absoluteString == "https://api.openai.com/v1")
        #expect(token?.expires == 1_800_000_000)
        #expect(GGLogin.parse(Data(#"{"openrouter":{"accessToken":"x"}}"#.utf8)) == nil)
        #expect(OpenRouterKey.valid("sk-or-v1-" + String(repeating: "a", count: 64)))
        #expect(!OpenRouterKey.valid("sk-or-v1-short"))
    }
}

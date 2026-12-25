import Foundation
import Synchronization
import CoreGraphics
import Testing
@testable import Agent

private let shot = Shot(jpeg: Data(), width: 960, height: 600, bounds: CGRect(x: 100, y: 50, width: 1920, height: 1200))

@MainActor private final class RecordingHands: Acting {
    var target: pid_t?
    var moves = [Move]()
    var previews = [CGPoint?]()
    func preview(_ point: CGPoint?) { previews.append(point) }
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
    func hold() { held = true }
    func release() { held = false }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append(turn)
        let reply = turn.speaking ? (early.isEmpty ? [] : early.removeFirst()) : (replies.isEmpty ? [Step(.done(""))] : replies.removeFirst())
        while held && !Task.isCancelled { await Task.yield() }
        try Task.checkCancellation()
        return reply
    }
}

/// Reads first, thinks about what it read until they say more, does that and is done.
private actor ReadingBrain: Brain {
    let then: Move
    private(set) var turns = [Turn]()
    init(then: Move) { self.then = then }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append(turn)
        if turn.done.isEmpty { return [Step(.read(CGPoint(x: 20, y: 30), 1))] }
        if turn.done.count > 1 { return turn.speaking ? [] : [Step(.done("ok"))] }
        if turn.since != nil { return [Step(then)] }
        try await Task.sleep(for: .seconds(20))
        return []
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
    DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
}

@MainActor private func wait(_ most: Int = 400, _ done: () async -> Bool) async {
    for _ in 0..<most where !(await done()) { try? await Task.sleep(for: .milliseconds(5)) }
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

    @Test func failureDiscardsTheRestOfTheBatchAndRechecksOnlyOnce() async throws {
        let click = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1)
        let brain = ScriptedBrain([
            [Step(click), Step(.wait(0)), Step(.openApp("Nope")), Step(.type("stale")), Step(.done("wrong"))],
            [Step(.type("corrected"))], [Step(.done("checked"))]
        ])
        let hands = RecordingHands(), log = Log(), captures = Mutex([String]())
        hands.failing = .openApp("Nope")
        let agent = DirectAgent(brain: brain, hands: hands, eyes: {
            captures.withLock { $0.append("normal") }; return shot
        }, calm: { _, _ in }, status: { log.states.append($0) })
        agent.recoveryEyes = { captures.withLock { $0.append("fresh") }; return shot }
        agent.submit("complete the task")
        await wait { log.ended }
        #expect(hands.moves == [click, .wait(0), .type("corrected")])
        #expect(captures.withLock { $0 } == ["normal", "fresh", "normal"])
        let turns = await brain.turns
        let next = try #require(turns.dropFirst().first)
        #expect(next.recovering && next.text.contains(Briefing.recovery))
        #expect(next.done == ["1. click → ATTEMPTED: sent", "2. wait 0ms → CONFIRMED: sent", "3. open_app Nope → FAILED: no app named “Nope”"])
        #expect(!next.text.contains("Already done") && !next.text.contains("stale"))
        #expect(turns.last?.recovering == false && turns.last?.text.contains(Briefing.recovery) == false)
        #expect(log.states.last == .finished("checked"))
        let archive = try #require(agent.memory.recent.first)
        #expect(archive.steps.last == "4. type text → ATTEMPTED: sent" && !archive.transcript.contains("corrected"))
    }

    @Test func failedNonInputCommandsAlsoDiscardQueuedActions() async throws {
        for move in [Move.remember("invalid"), .ink(.erase("all"))] {
            let brain = ScriptedBrain([[Step(move), Step(.key("return")), Step(.done("wrong"))], [Step(.done("checked"))]])
            let hands = RecordingHands(), log = Log(), agent = agent(brain, hands, log)
            agent.submit("try it")
            await wait { log.ended }
            let turn = try #require(await brain.turns.last)
            #expect(turn.recovering && turn.done.first?.contains("FAILED:") == true)
            #expect(hands.moves.isEmpty && log.states.last == .finished("checked"))
        }
    }

    @Test func theAssistantIsSkynoobRegardlessOfTheModel() throws {
        #expect(GPTBrain.instructions.contains("You are Skynoob"))
        for coordinates in [Briefing.Coordinates.pixels, .thousand] {
            let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "local", coordinates: coordinates)
            let brain = try #require(ChatBrain(choice, key: nil))
            let turn = Turn(request: "Who are you?", earlier: [], done: [], app: "")
            let messages = try #require(brain.body(turn, shot: shot, plain: true)["messages"] as? [[String: Any]])
            let system = try #require(messages.first { $0["role"] as? String == "system" }?["content"] as? String)
            #expect(system.contains("You are Skynoob"))
        }
    }

    @Test func visibleTargetsAndRecoveryAreExplainedToWritersAndPicker() async throws {
        for coordinates in [Briefing.Coordinates.pixels, .thousand] {
            let prompt = Briefing.instructions(coordinates)
            #expect(prompt.contains(Briefing.visibility) && prompt.contains("without done"))
            #expect(prompt.contains(Briefing.receipts) && !prompt.contains("Already done"))
        }
        let sent = Mutex(Data())
        var turn = Turn(request: "show the result", earlier: [], done: ["1. scroll → FAILED: no pane"], app: "")
        turn.recovering = true
        for coordinates in [Briefing.Coordinates.pixels, .thousand] {
            #expect(Briefing.request(turn, shot: shot, coordinates).contains("10% of the full picture height"))
        }
        let picker = DecisionBrain(send: { body in
            sent.withLock { $0 = body }
            return Data(#"{"answers":{"action":{"choice":"scroll_down","confidence":1},"last":{"noul":0}}}"#.utf8)
        }, fallback: nil)
        let steps = try await picker.next(turn, shot: shot)
        #expect(steps.count == 1)
        let body = try #require(try JSONSerialization.jsonObject(with: sent.withLock { $0 }) as? [String: Any])
        let questions = try #require(body["questions"] as? [String: [String: Any]])
        let action = try #require(questions["action"]?["instructions"] as? String)
        #expect(action.contains("You are Skynoob"))
        #expect(action.contains(Briefing.visibility) && action.contains(Briefing.receipts))
        #expect((questions["last"]?["instructions"] as? String)?.contains("check the next screenshot first") == true)
        let state = try #require((body["state"] as? [Any])?.first as? String)
        #expect(state.contains(Briefing.recovery) && state.contains("stepResults") && !state.contains("alreadyDone"))
        #expect(state.contains("10% of the full picture height"))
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
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(30),
                                status: { log.states.append($0) })
        agent.ingest(said("open notes", final: false))
        await wait { log.ended }
        #expect(hands.moves == [.openApp("Notes")])
        #expect(await brain.turns.first?.speaking == true)
        #expect(await brain.turns.last?.speaking == false)
    }

    @Test func expiredLeadingWaitReachesHandsOnceAndLaterWaitIsUnchanged() async {
        var first = Step(.wait(0.25))
        first.waitUntil = Marks.now - 1
        for enabled in [true, false] {
            let brain = ScriptedBrain([[first, Step(.key("tab")), Step(.wait(0.4)), Step(.done("ok"))]])
            let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
            run.creditsQueuedWait = enabled
            run.submit("wait then tab")
            await wait { log.ended }
            #expect(log.states.last == .finished("ok"))
            #expect(hands.moves == [.wait(enabled ? 0 : 0.25), .key("tab"), .wait(0.4)])
        }
    }

    /// They say one thing, pause, and go on. What the pause set going is done, not thrown away; what needed the whole request is not.
    @Test(arguments: [true, false]) func carryingOnAfterAPauseKeepsWhatWasUnderWay(during: Bool) async {
        let click = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1)
        let brain = ScriptedBrain([[Step(click), Step(.type("half a sentence")), Step(.done("early"))], [Step(.key("tab")), Step(.done("ok"))]], hold: true)
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
        run.during = during; run.asksAhead = false
        run.ingest(said("pause the video"))
        await wait { await !brain.turns.isEmpty }
        run.ingest(said("pause the video and write", final: false))
        await brain.release()
        if during {
            await wait { !hands.moves.isEmpty }
            #expect(hands.moves == [click])
        } else {
            try? await Task.sleep(for: .milliseconds(80))
            #expect(hands.moves.isEmpty)
        }
        run.ingest(said("pause the video and write a whole sentence"))
        await wait { log.ended }
        #expect(!hands.moves.contains(.type("half a sentence")) && log.states.last == .finished(during ? "ok" : "early") || !during)
        #expect(!during || hands.moves == [click, .key("tab")])
    }

    /// Going on after a real pause, a new stretch for the recogniser, starts nothing over: what was asked is still answered and its first step done.
    @Test(arguments: [true, false]) func speakingAgainAfterARealPauseStartsNothingOver(onward: Bool) async {
        let click = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1)
        var send = Step(.key("return")); send.lasting = true
        let brain = ScriptedBrain([[Step(click), send, Step(.done("early"))], [Step(.key("tab")), Step(.done("ok"))]], hold: true)
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log), record = Mutex(RunRecord?.none)
        run.during = true; run.asksAhead = false; run.onward = onward
        run.record = { run in record.withLock { $0 = run } }
        run.ingest(said("pause the video"))
        await wait { await !brain.turns.isEmpty }
        run.ingest(said("and then go on", at: 3, final: false))
        await brain.release()
        if onward { await wait { !hands.moves.isEmpty } } else { try? await Task.sleep(for: .milliseconds(80)) }
        #expect(hands.moves == (onward ? [click] : []))
        run.ingest(said("and then go on", at: 3))
        await wait { log.ended }
        #expect(!hands.moves.contains(.key("return")) || !onward)
        #expect(log.states.last == .finished(onward ? "ok" : "early") || !onward)
        let why = record.withLock { $0?.views?.map(\.why) ?? [] }
        #expect(why.contains { $0.contains("spoke again") } && why.contains { $0.contains("restart") } == !onward)
        #expect(Tuning().onward && !Tuning.before.onward && !Tuning("onward=0").onward)
    }

    /// A word put right further back drops the question that had it wrong, and only that one.
    @Test func wordsPutRightDropOnlyTheQuestionThatHadThemWrong() async {
        let wrong = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1), right = Move.click(CGPoint(x: 40, y: 30), right: false, count: 1)
        let brain = ScriptedBrain([[Step(.done("ok"))]], early: [[Step(wrong)], [Step(right)]], hold: true)
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
        run.during = true; run.asksAhead = false
        run.ingest(said("open the fist one", final: false))
        await wait { await !brain.turns.isEmpty }
        run.ingest(said("open the first one and", final: false))
        await wait { await brain.turns.count > 1 }
        await brain.release()
        await wait { !hands.moves.isEmpty }
        run.ingest(said("open the first one and stay there"))
        await wait { log.ended }
        #expect(hands.moves == [right] && log.states.last == .finished("ok"))
    }

    /// Asked while they talk, each step is done at once. One the model cannot put right waits until they have finished, and so does the end.
    @Test func stepsAreDoneWhileTheyTalkAndOnesThatLastWait() async {
        let click = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1)
        var send = Step(.key("return")); send.lasting = true
        #expect(Step(click).early && !send.early && !Step(.type("a")).early && !Step(.done("")).early && !Step(.wait(1)).early)
        let brain = ScriptedBrain([[send, Step(.done("sent"))]], early: [[Step(click)], [Step(.type("hello")), Step(.done("no"))], [send]])
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
        run.during = true; run.asksAhead = false
        run.ingest(said("open the chat and", final: false))
        await wait { hands.moves == [click, .type("hello")] }
        #expect(hands.moves == [click, .type("hello")] && !log.ended)
        run.ingest(said("open the chat and say hello then send it", final: false))
        try? await Task.sleep(for: .milliseconds(500))
        #expect(!log.ended)
        run.ingest(said("open the chat and say hello then send it"))
        await wait { log.ended }
        #expect(hands.moves.last == .key("return") && log.states.last == .finished("sent"))
        #expect(Tuning().during && !Tuning.before.during && !Tuning("during=0").during)
    }

    /// After a reading the writer goes on by itself, but only for what had been said when the reading was planned.
    @Test func wordsSaidAfterAReadingAreNewToBothModels() async {
        let click = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1)
        let brain = ScriptedBrain([[Step(.read(CGPoint(x: 20, y: 30), 1))], [Step(click)], [Step(.done("ok"))]])
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
        run.during = true; run.asksAhead = false
        run.submit("read this page")
        await wait { log.ended || hands.moves.contains(click) }
        run.cancel()
        let alone = await brain.turns
        #expect(alone.count >= 2 && alone[1].writerContinuation && alone[1].since == nil)

        let reader = ReadingBrain(then: click), next = RecordingHands(), after = Log(), talk = agent(reader, next, after)
        talk.during = true; talk.asksAhead = false
        talk.ingest(said("read this page"))
        for _ in 0..<400 where await reader.turns.count < 2 { try? await Task.sleep(for: .milliseconds(5)) }
        talk.ingest(said("read this page and open the first one", final: false))
        await wait { next.moves.contains(click) }
        talk.ingest(said("read this page and open the first one"))
        await wait { after.ended }
        let turns = await reader.turns
        #expect(turns.count >= 3 && turns[1].since == nil && turns.contains { $0.speaking && $0.writerContinuation && $0.since == "and open the first one" })
        #expect(turns.last?.since == nil && after.states.last == .finished("ok"))
    }

    /// “Search for lighthouse … keepers of Maine”: what they were still saying when it was asked is not typed yet.
    @Test func wordsThatMayStillBeGrowingAreNotTyped() async {
        let click = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1)
        let brain = ScriptedBrain([[Step(.type("lighthouse keepers")), Step(.done("ok"))]], early: [[Step(click), Step(.type("Lighthouse")), Step(.key("return"))]])
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
        run.during = true; run.asksAhead = false
        run.ingest(said("search for lighthouse", final: false))
        await wait { !hands.moves.isEmpty }
        run.ingest(said("search for lighthouse keepers"))
        await wait { log.ended }
        #expect(hands.moves == [click, .type("lighthouse keepers")] && log.states.last == .finished("ok"))
    }

    /// The owner's log, 24 December, 22:10: text it had planned was put off because they spoke again, and the next reply was a bare `done`.
    @Test(arguments: [true, false]) func textPutOffBecauseTheySpokeAgainIsNotForgotten(keeps: Bool) async {
        let click = Move.click(CGPoint(x: 20, y: 30), right: false, count: 1), text = Move.type("lighthouse keepers")
        let brain = ScriptedBrain([[Step(.done(""))], [Step(text), Step(.done("ok"))]], early: [[Step(click), Step(.type("Lighthouse")), Step(.key("return"))]])
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
        run.during = true; run.asksAhead = false; run.seesThrough = true; run.keepsWork = keeps
        run.ingest(said("search for lighthouse", final: false))
        await wait { !hands.moves.isEmpty }
        run.ingest(said("search for lighthouse keepers"))
        await wait { log.ended }
        #expect(hands.moves == (keeps ? [click, text] : [click]))
        let asked = await brain.turns.compactMap(\.done.last).contains { $0.contains("you had planned to type “Lighthouse”") && $0.contains("that was never begun") }
        #expect(asked == keeps)
    }

    /// Only a short pause that ends its reply may be cut short; one before another command, or long enough to have been asked for, is not.
    @Test func onlyTheShortPauseAtTheEndOfAReplyMayEndEarly() async {
        var credited = Step(.wait(0.3))
        credited.waitUntil = Marks.now + 30; credited.asked = 2.5
        let brain = ScriptedBrain([[credited, Step(.wait(2)), Step(.key("tab")), Step(.wait(0.5)), Step(.key("tab")), Step(.wait(1.2))], [Step(.done("ok"))]])
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log), pauses = Mutex([String]()), record = Mutex(RunRecord?.none)
        run.ripen = { seconds, last in
            try await Task.sleep(for: .milliseconds(20))
            let ends = await last()
            pauses.withLock { $0.append("\(seconds) \(ends)") }
        }
        run.record = { run in record.withLock { $0 = run } }
        run.submit("press tab twice")
        await wait { log.ended }
        #expect(log.states.last == .finished("ok"))
        #expect(pauses.withLock { $0 } == ["0.5 false", "1.2 true"])
        #expect(hands.moves.map { Step($0).summary } == [Step(.wait(0.3)), Step(.wait(2)), Step(.key("tab")), Step(.key("tab"))].map(\.summary))
        #expect(record.withLock { $0?.steps?.map(\.asked) } == [nil, nil, nil, 500, nil, 1200])
    }

    @Test func aLoneStopHaltsRunningWorkAndTakingOverLetsGo() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true)
        let hands = RecordingHands(), log = Log()
        let first = agent(brain, hands, log)
        var runs = [RunRecord]()
        first.record = { runs.append($0) }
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
        first.cancel()
        let next = agent(second, other, record)
        next.record = { runs.append($0) }
        next.submit("open notes")
        await wait { await second.turns.count == 1 }
        #expect(next.busy)
        next.yield()
        await second.release()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(record.states.last == .yielded)
        #expect(other.moves.isEmpty && !next.busy)
        next.cancel()
        #expect(runs.map(\.source) == ["voice", "typed"])
        #expect(runs.map(\.outcome) == ["stopped by the user", "the user took over"])
        #expect(runs.allSatisfy { $0.looks == 1 && $0.firstActionMs == nil && $0.actions == 0 })
    }

    @Test func immediateStopAndSupersededRequestsAreRecordedExactlyOnce() async {
        let log = Log(), hands = RecordingHands()
        let agent = agent(ScriptedBrain([[Step(.done("done"))]]), hands, log)
        var runs = [RunRecord]()
        agent.record = { runs.append($0) }
        agent.hear("first", from: Marks.now - 1, to: Marks.now, final: true)
        agent.replace("second")
        await wait { log.ended }
        agent.submit("third")
        agent.cancel()
        agent.cancel()
        #expect(runs.map(\.source) == ["simulated", "typed", "typed"])
        #expect(runs.map(\.outcome) == ["interrupted", "finished", "stopped by the user"])
        #expect(runs.map(\.looks) == [0, 1, 0])
        #expect(agent.timings?.contains("stopped by the user") == true)
        let summary = RunLog.summary(runs)
        #expect(summary.contains("1 finished, 1 stopped by the user"))
        #expect(summary.contains("end of speech to finished: no data"))
        #expect(summary.contains("request to finished:") && summary.contains("(n=1)"))
    }

    @Test func takeoverPreservesCompletedActionsAndTiming() async throws {
        let brain = StreamingBrain(), hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        var runs = [RunRecord]()
        agent.record = { runs.append($0) }
        agent.submit("start")
        await wait { !hands.moves.isEmpty }
        agent.yield()
        await brain.release()
        let run = try #require(runs.first)
        #expect(run.outcome == "the user took over" && run.actions == 1 && run.looks == 1)
        #expect(run.firstActionMs != nil && run.decisionMs != nil && run.failed == 0)
        agent.resumeLast()
        agent.cancel(interrupted: true)
        #expect(runs.map(\.outcome) == ["the user took over", "interrupted"])
        #expect(runs.last?.actions == 0)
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
            var record = RunRecord(source: source, outcome: outcome, talkingMs: 2000,
                                   endAfterSpeechMs: first + 500, endMs: first + 2500, looks: 2, dropped: 1, actions: 2, failed: 0)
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

    @Test func phaseTotalsStayNumericAndOlderRecordsStillDecode() throws {
        let old = RunRecord(source: "typed", outcome: "finished", talkingMs: 0, endAfterSpeechMs: 15, endMs: 15, looks: 2, dropped: 0, actions: 1, failed: 0)
        var run = try JSONDecoder().decode(RunRecord.self, from: JSONEncoder().encode(old))
        #expect(run.phasesMs == nil)
        let a = Marks(), b = Marks()
        a.measure(.capture, since: 0, until: 0.0014)
        b.measure(.capture, since: 0, until: 0.0014)
        b.measure(.writerBlocked, since: 1, until: 0)
        run.phasesMs = Marks.totals([a, b])
        #expect(run.phasesMs == ["capture": 3, "writerBlocked": 0])
        #expect(RunLog.summary([old, run]).contains("total capture: median 3 ms · 90th percentile 3 ms · worst 3 ms (n=1)"))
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
        for skipped in ["", "nothing", "```", "Sure, here you go"] { #expect(Reply.line(skipped, shot: shot) == nil) }
        // A command with its place left out does nothing and is told to the model.
        #expect(Reply.line("click somewhere", shot: shot) == Step(.unread("click somewhere")))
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

    @Test func aDecisionModelPointsFastAndHandsWritingToTheOtherModel() async throws {
        func pair(_ json: String, fallback: (any Brain)?) -> DecisionBrain { DecisionBrain(send: { _ in Data(json.utf8) }, fallback: fallback) }
        let turn = Turn(request: "click Subscribe", earlier: [], done: [], app: "Safari")
        let click = #"{"answers":{"action":{"type":"choice","choice":"click","confidence":0.97},"#
            + #""source":{"type":"box","box":{"left":0.4,"top":0.4,"right":0.6,"bottom":0.6},"confidence":0.9},"last":{"type":"noul","noul":0.95}}}"#
        let steps = try await pair(click, fallback: nil).next(turn, shot: shot)
        #expect(steps == [Step(.click(CGPoint(x: 1061, y: 651), right: false, count: 1), note: "Clicking"), Step(.done(""))])
        let written = [Step(.type("hello")), Step(.done(""))]
        for reply in [#"{"answers":{"action":{"type":"choice","choice":"think","confidence":0.99}}}"#,
                      #"{"answers":{"action":{"type":"choice","choice":"click","confidence":0.4}}}"#] {
            #expect(try await pair(reply, fallback: ScriptedBrain([written])).next(turn, shot: shot) == written)
        }
        await #expect(throws: Issue.self) { try await pair(#"{"answers":{"action":{"type":"choice","choice":"think","confidence":0.99}}}"#, fallback: nil).next(turn, shot: shot) }
        // While they are still talking a pick may run early, but it never claims the request is finished.
        var early = turn
        early.speaking = true
        #expect(try await pair(click, fallback: nil).next(early, shot: shot) == [Step(.click(CGPoint(x: 1061, y: 651), right: false, count: 1), note: "Clicking")])
        // An answer to a question is for the model that asked it.
        var answered = turn
        answered.answer = "yes"
        #expect(try await pair(click, fallback: ScriptedBrain([written])).next(answered, shot: shot) == written)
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

private func lines(_ text: [String]) -> AsyncThrowingStream<String, any Error> {
    AsyncThrowingStream { continuation in
        for line in text { continuation.yield(line) }
        continuation.finish()
    }
}

@Suite struct AnyModelTests {
    let shot = Shot(jpeg: Data(), width: 1000, height: 500, bounds: CGRect(x: 0, y: 0, width: 2000, height: 1000))

    @Test func switchesParse() {
        #expect(Tuning("before") == Tuning.before)
        #expect(Tuning().keys == 0.5 && Tuning.before.keys == 2 && Tuning("keys=90").keys == 20 && Tuning("keys=x").keys == 0.5)
        #expect(Tuning().priority && Tuning.before.tier.isEmpty && Tuning("tier=standard").tier.isEmpty && !Tuning("tier=ultrafast").priority)
        let tuning = Tuning("live=0,side=784,effort=none,priority=1")
        #expect(!tuning.live && tuning.side == 784 && tuning.effort == "none" && tuning.priority && tuning.settle)
        let older = Tuning("last=0,finish=0,checks=0")
        #expect(Tuning().last && Tuning().finish && Tuning().checks && !older.last && !older.finish && !older.checks)
    }

    @Test func linesTolerateOtherModelsHabits() {
        #expect(Reply.line("- click (500, 250) Search box", shot: shot) == Step(.click(CGPoint(x: 1001, y: 501), right: false, count: 1), note: "Search box"))
        #expect(Reply.line("`key cmd+l`", shot: shot)?.move == .key("cmd+l`") || Reply.line("`key cmd+l`", shot: shot)?.move == .key("cmd+l"))
        #expect(Reply.line("Sure, here are the commands:", shot: shot) == nil)
    }

    @Test func clickAliasesShareTheCommandAndPreviewParser() {
        for (name, canonical) in [("double-click", "double"), ("double_click", "double"), ("doubleclick", "double"),
                                  ("right-click", "right"), ("right_click", "right"), ("rightclick", "right")] {
            let line = "  - \(name.uppercased()) 102,207 Item"
            #expect(Reply.line(line, shot: shot) == Reply.line("\(canonical) 102,207 Item", shot: shot))
            #expect(Reply.preview(line, shot: shot) == shot.point(102, 207))
            #expect(Reply.preview("\(name) 102,20", shot: shot) == nil)
            #expect(Reply.line("\(name) item", shot: shot) == nil)
        }
    }

    @Test func aStreamedDoubleClickIsNotLostBeforeDone() async throws {
        let brain = try #require(ChatBrain(ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m"), key: nil) { _ in
            (200, lines([#"data: {"choices":[{"delta":{"content":"double-"}}]}"#,
                         #"data: {"choices":[{"delta":{"content":"click 500,250 Item\ndone"}}]}"#, "data: [DONE]"]))
        })
        let response = try await brain.next(Turn(request: "open the item", earlier: [], done: [], app: ""), shot: shot)
        #expect(response == [Step(.click(shot.point(500, 250), right: false, count: 2), note: "Item"), Step(.done(""))])
    }

    @Test func thousandScaleIsIndependentOfPictureSize() throws {
        let frame = Briefing.frame(shot, .thousand)
        // 750 of 1000 across a 2000-point-wide screen.
        let point = try #require(Reply.line("click 750,500 x", shot: frame)?.move.clickPoint)
        #expect(abs(point.x - 1501) < 2)
        #expect(Briefing.instructions(.thousand).contains("0 to 1000") && !Briefing.instructions(.pixels).contains("0 to 1000"))
    }

    @Test func previewWaitsForBothNumbersAndUsesTheSameFrameAsTheCommand() {
        for frame in [shot, Briefing.frame(shot, .thousand)] {
            let expected = frame.point(123, 45.5)
            for verb in ["click", "right", "double", "hover", "drag", "scroll"] {
                #expect(Reply.preview("\(verb) 123,4", shot: frame) == nil)
                #expect(Reply.preview("\(verb) 123,45.", shot: frame) == nil)
                #expect(Reply.preview("\(verb) 123,45.5 ", shot: frame) == expected)
                #expect(Reply.preview("- \(verb) (123, 45.5) rest", shot: frame) == expected)
            }
            #expect(Reply.preview("drag 123,45.5 321,999", shot: frame) == expected)
            #expect(Reply.preview("type 123,45.5 text", shot: frame) == nil)
            #expect(Reply.preview("click 123, ", shot: frame) == nil)
        }
    }

    @Test @MainActor func streamedCoordinatesSteerOnlyTheOverlayUntilTheLineCompletes() async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
        defer { writer.finish() }
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m", coordinates: .thousand)
        let brain = try #require(ChatBrain(choice, key: nil) { _ in (200, stream) })
        let hands = RecordingHands(), log = Log(), frame = Briefing.frame(shot, .thousand)
        let agent = DirectAgent(brain: HedgedBrain(brain), hands: hands, eyes: { [shot] in shot }, status: { log.states.append($0) })
        agent.submit("go")
        writer.yield(#"data: {"choices":[{"delta":{"content":"click 100,5"}}]}"#)
        writer.yield(#"data: {"choices":[{"delta":{"content":"00 Ta"}}]}"#)
        let point = frame.point(100, 500)
        await wait { !hands.previews.isEmpty }
        #expect(hands.previews == [point] && hands.moves.isEmpty)
        writer.yield(#"data: {"choices":[{"delta":{"content":"rget\ndrag 700,300 "}}]}"#)
        await wait { hands.previews.last == frame.point(700, 300) }
        #expect(hands.moves == [.click(point, right: false, count: 1)])
        agent.cancel()
        writer.yield(#"data: {"choices":[{"delta":{"content":"900,800\ndone\n"}}]}"#)
        await Task.yield()
        #expect(hands.previews.last == .some(nil) && hands.moves.count == 1)
    }

    @Test @MainActor func aLatePartialDragCannotWinOrMoveOverTheWinningCommand() async throws {
        let (slow, writer) = AsyncThrowingStream<String, any Error>.makeStream()
        defer { writer.finish() }
        let calls = Mutex(0)
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
        let brain = try #require(ChatBrain(choice, key: nil) { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            if call == 1 {
                writer.yield(#"data: {"choices":[{"delta":{"content":"drag 10,20 "}}]}"#)
                return (200, slow)
            }
            return (200, lines([#"data: {"choices":[{"delta":{"content":"click 400,200 Go\ndone\n"}}]}"#, "data: [DONE]"]))
        })
        let hedged = HedgedBrain(brain, floor: 0.08)
        for _ in 0..<4 { hedged.learn(0.04) }
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: hedged, hands: hands, eyes: { [shot] in shot }, status: { log.states.append($0) })
        agent.submit("go")
        await wait { log.ended }
        #expect(log.ended && calls.withLock { $0 } == 2)
        #expect(hands.moves == [.click(shot.point(400, 200), right: false, count: 1)])
        #expect(hands.previews.isEmpty || hands.previews.last == .some(nil))
    }

    @Test func chatFormatStreamsCommandsAndSendsThePicture() async throws {
        let seen = Mutex<URLRequest?>(nil)
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "any-vision", extra: #"{"temperature":0}"#)
        let brain = try #require(ChatBrain(choice, key: nil) { request in
            seen.withLock { $0 = request }
            return (200, lines([
                #"data: {"choices":[{"delta":{"role":"assistant","content":"click 100,"}}]}"#,
                #"data: {"choices":[{"delta":{"content":"50 Go\ntype hi"}}]}"#,
                #"data: {"choices":[{"delta":{"content":"\ndone"}}]}"#,
                "data: [DONE]"
            ]))
        })
        let steps = try await brain.next(Turn(request: "go", earlier: [], done: [], app: ""), shot: shot)
        #expect(steps.map(\.summary) == ["click “Go”", "type “hi”", "done"])
        let request = try #require(seen.withLock { $0 })
        #expect(request.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(body["model"] as? String == "any-vision" && body["temperature"] as? Int == 0 && body["stream"] as? Bool == true)
    }

    @Test func chatFormatReportsARejectedKeyAsText() async throws {
        let choice = ModelChoice(name: "Mine", address: "https://example.invalid/v1", model: "m")
        let brain = try #require(ChatBrain(choice, key: "k") { _ in (401, lines([#"{"error":{"message":"bad key"}}"#])) })
        let thrown = await #expect(throws: Issue.self) { _ = try await brain.next(Turn(request: "go", earlier: [], done: [], app: ""), shot: shot) }
        #expect(thrown?.title == "Mine’s key isn’t working" && thrown?.detail == "Add the model again with a new key." && thrown?.fix == .models)
    }

    @Test func credentialsBelongToOneServiceEndpoint() throws {
        func account(_ address: String) -> String? { ModelStore.account(for: ModelChoice(name: "Test", address: address, model: "m")) }
        let saved = try #require(account("https://example.invalid/v1"))
        #expect(account("https://EXAMPLE.invalid:443/v1/") == saved)
        for address in ["http://example.invalid/v1", "https://example.invalid:8443/v1", "https://example.invalid/V1", "https://example.invalid/v1?tenant=b"] {
            #expect(account(address) != saved)
        }
        #expect(account("http://localhost:1234/v1") != account("http://localhost:11434/v1"))
        #expect(account("https://openrouter.ai:443/api/v1/") == "openrouter")
        for address in ["http://openrouter.ai/api/v1", "https://openrouter.ai:1234/api/v1", "https://openrouter.ai/other", "https://openrouter.ai/api/v1?tenant=b"] {
            #expect(account(address) != "openrouter")
        }
    }

    @Test @MainActor func failedCalibrationLeavesTheWorkingKeyAlone() async {
        let choice = ModelChoice(name: "Test", address: "https://example.invalid/v1", model: "")
        let writes = Mutex(0)
        await #expect(throws: Agent.Issue.self) {
            _ = try await ModelStore.add(choice, suppliedKey: UUID().uuidString, width: 100, height: 100) { _, _ in
                writes.withLock { $0 += 1 }
                return true
            }
        }
        #expect(writes.withLock { $0 } == 0)
    }

    @Test func unfinishedRepliesNeverDispatchThePendingLine() async throws {
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
        let turn = Turn(request: "go", earlier: [], done: [], app: "")
        let pending = #"data: {"choices":[{"delta":{"content":"key return"}}]}"#
        let stop = #"data: {"choices":[{"finish_reason":"stop"}]}"#
        let length = #"data: {"choices":[{"finish_reason":"length"}]}"#
        for events in [[pending], [pending, length, "data: [DONE]"], [pending, "data: {", "data: [DONE]"]] {
            let chat = try #require(ChatBrain(choice, key: nil) { _ in (200, lines(events)) })
            let sent = Mutex([Step]())
            await #expect(throws: Agent.Issue.self) {
                try await chat.stream(turn, shot: shot) { step in sent.withLock { $0.append(step) } }
            }
            #expect(sent.withLock { $0.isEmpty })
        }
        let chat = try #require(ChatBrain(choice, key: nil) { _ in (200, lines([pending, stop])) })
        #expect(try await chat.next(turn, shot: shot) == [Step(.key("return"))])
    }

    @Test func modelListRoundTripsAndOlderEntriesStillLoad() throws {
        let old = try JSONDecoder().decode([ModelChoice].self, from: Data(#"[{"name":"A","address":"http://localhost:1234/v1","model":"m"}]"#.utf8))
        #expect(old[0].coordinates == .pixels && old[0].local && old[0].host == "localhost")
        let choice = ModelChoice(name: "B", address: "https://openrouter.ai/api/v1", model: "x/y", coordinates: .thousand, side: 1024)
        #expect(try JSONDecoder().decode(ModelChoice.self, from: JSONEncoder().encode(choice)) == choice)
    }

    @Test func lateAnswerIsAskedAgainAndTheFirstCommandWins() async throws {
        let calls = Mutex(0)
        let slowThenFast = CountingBrain { number in
            calls.withLock { $0 += 1 }
            if number == 1 { try await Task.sleep(for: .seconds(5)) }
            return [Step(.key(number == 1 ? "a" : "b"))]
        }
        let hedged = HedgedBrain(slowThenFast, floor: 0.05)
        // Four quick answers teach it this model's usual pace.
        let quick = HedgedBrain(CountingBrain { _ in [Step(.key("q"))] }, floor: 0.05)
        for _ in 0..<4 { _ = try await quick.next(Turn(request: "go", earlier: [], done: [], app: ""), shot: shot) }
        #expect(quick.patience < 1)
        for _ in 0..<4 { hedged.learn(0.04) }
        let began = ProcessInfo.processInfo.systemUptime
        let steps = try await hedged.next(Turn(request: "go", earlier: [], done: [], app: ""), shot: shot)
        #expect(steps == [Step(.key("b"))] && calls.withLock { $0 } == 2)
        #expect(ProcessInfo.processInfo.systemUptime - began < 2)
    }

    @Test func promptAnswerIsNotAskedTwice() async throws {
        let calls = Mutex(0)
        let hedged = HedgedBrain(CountingBrain { _ in calls.withLock { $0 += 1 }; return [Step(.done(""))] })
        #expect(try await hedged.next(Turn(request: "go", earlier: [], done: [], app: ""), shot: shot) == [Step(.done(""))])
        #expect(calls.withLock { $0 } == 1)
    }
}

private final class CountingBrain: Brain {
    private let count = Mutex(0)
    private let reply: @Sendable (Int) async throws -> [Step]
    init(_ reply: @escaping @Sendable (Int) async throws -> [Step]) { self.reply = reply }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let number = count.withLock { $0 += 1; return $0 }
        return try await reply(number)
    }
}

private extension Move {
    var clickPoint: CGPoint? { if case .click(let point, _, _) = self { return point } else { return nil } }
}

@Suite @MainActor struct PacingTests {
    @Test func waitsForAnOpenedAppToAppearBeforeTheNextStep() async throws {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.type("hello")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let waits = Mutex<[Bool]>([])
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, calm: { _, step in waits.withLock { $0.append(step == .open) } },
                                quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
        agent.submit("open notes and type hello")
        for _ in 0..<400 where !log.ended { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves == [.openApp("Notes"), .type("hello")])
        #expect(waits.withLock { $0 } == [true])
    }

    @Test func aPauseInSpeechIsAskedAboutAtOnceButOnlyBelievedOnceTheWordsHaveStopped() async throws {
        let brain = ScriptedBrain([[Step(.key("return")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(10), sure: .milliseconds(1500),
                                status: { log.states.append($0) })
        agent.ingest(said("press return", final: false))
        var asked = false
        for _ in 0..<200 where !asked {
            try await Task.sleep(for: .milliseconds(5))
            asked = await brain.turns.contains { !$0.speaking }
        }
        try await Task.sleep(for: .milliseconds(60))
        // The answer is back, but the words have not yet stood still long enough to be sure they are finished.
        #expect(asked && hands.moves.isEmpty)
        for _ in 0..<800 where !log.ended { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves == [.key("return")])
    }
}

@MainActor @Suite struct SpokenStopTests {
    private func heard(_ text: String, _ from: Double, _ to: Double, final: Bool = false) -> Revision {
        Revision(range: from..<to, words: [], transcript: Fragment(start: from, end: to, text: text, final: final))
    }

    /// The order and audio times measured with two recognisers listening: the stop word is reported before the late final for the sentence before it.
    @Test func wordsFromBeforeASpokenStopCannotUndoItOrStartTheWorkAgain() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true)
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(40),
                                status: { log.states.append($0) })
        agent.ingest(heard("Open the calculator and work out 12×4", 260.212, 265.252))
        agent.ingest(heard(" Stop", 265.132, 266.997))
        agent.ingest(heard("Open the calculator and work out 12×4 stop", 260.212, 267.172))
        await wait { log.states.contains(.stopped) }
        #expect(log.states.contains(.stopped))
        agent.ingest(heard(" Stop.", 266.392, 267.952, final: true))
        agent.ingest(heard("Open the calculator and work out 12×4", 261.952, 268.852, final: true))
        await brain.release()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(log.states.last == .stopped)
        #expect(hands.moves.isEmpty)
        #expect(await brain.turns.allSatisfy(\.speaking))

        agent.ingest(heard(" now open the Notes app", 268.852, 269.812, final: true))
        await wait { !hands.moves.isEmpty }
        #expect(!hands.moves.isEmpty)
        #expect(await brain.turns.last?.request.lowercased().contains("notes app") == true)
    }

    @Test func aStopThatGrowsIntoARequestIsStillARequest() async {
        let brain = ScriptedBrain([[Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
        agent.ingest(heard(" Stop", 10, 10.6))
        agent.ingest(heard(" Stop the music", 10, 11.4, final: true))
        await wait { await brain.turns.contains { !$0.speaking } }
        #expect(await brain.turns.last?.request.lowercased() == "stop the music")
        #expect(!log.states.contains(.stopped))
    }
}

/// Feeds the agent's ear the way a microphone would: loud while `speaking`, the room otherwise.
private final class FakeMic: Sendable {
    let hearing = Hearing()
    private let loud = Mutex(false)
    private let task = Mutex<Task<Void, Never>?>(nil)
    init() {
        hearing.begin(at: 0)
        let now = ProcessInfo.processInfo.systemUptime
        hearing.feed(level: 0.0005, audioEnd: now - 0.02, length: 0.01, now: now - 0.02)
        task.withLock { $0 = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.hearing.feed(level: self.loud.withLock { $0 } ? 0.1 : 0.0005, audioEnd: now, length: 0.005, now: now)
                try? await Task.sleep(for: .milliseconds(5))
            }
        } }
    }
    func speak(_ on: Bool) { loud.withLock { $0 = on } }
    deinit { task.withLock { $0?.cancel() } }
}

@MainActor @Suite struct EndpointTests {
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func heard(_ text: String, from: Double, final: Bool = false) -> Revision {
        let end = ProcessInfo.processInfo.systemUptime
        return Revision(range: from..<end, words: [], transcript: Fragment(start: from, end: end, text: text, final: final))
    }
    private func make(_ brain: any Brain, _ hands: RecordingHands, _ log: Log, lull: Int, pause: Int?) -> DirectAgent {
        DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(lull), sure: .milliseconds(lull),
                    pause: pause.map { .milliseconds($0) }, status: { log.states.append($0) })
    }
    /// Says the words aloud to the fake microphone for a moment, hands over the transcript, and goes quiet.
    private func say(_ text: String, to agent: DirectAgent, mic: FakeMic, from: Double? = nil) async -> Double {
        let began = from ?? now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        agent.ingest(heard(text, from: began))
        mic.speak(false)
        return began
    }

    /// The recogniser times an unfinished "yes" from the end of the request, before the question: it was ignored until it was final, 1.4 s or more later.
    @Test func aSpokenAnswerCountsBeforeTheRecogniserSettlesIt() async throws {
        let brain = ScriptedBrain([[Step(.confirm("Proceed?"))], [Step(.done("ok"))]])
        let log = Log(), mic = FakeMic()
        let agent = make(brain, RecordingHands(), log, lull: 200, pause: 60)
        agent.hearing = mic.hearing
        let request = heard("send the note", from: now - 0.5, final: true)
        agent.ingest(request)
        await wait { agent.questioning }
        try #require(agent.questioning)
        try await Task.sleep(for: .milliseconds(80))
        let asked = now
        mic.speak(true)
        await wait { mic.hearing.heard(after: asked) != nil }
        let partial = SpokenLine("yes", request.range.upperBound, now)
        mic.speak(false)
        try await SpeechInput(hearing: mic.hearing).transcribe(AsyncStream { $0.yield(partial); $0.finish() }, origin: 0) { agent.ingest($0) }
        await wait { !agent.busy }
        #expect(await brain.turns.last?.answer == "yes")
    }

    /// A cough or a key press took a half-written answer off the screen and put it up again.
    @Test func aSoundWithNoWordsLeavesAHalfWrittenAnswerUp() async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
        let chat = try #require(ChatBrain(ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m"), key: nil) { _ in (200, stream) })
        let log = Log(), mic = FakeMic(), screen = ScreenLog(), agent = make(chat, RecordingHands(), log, lull: 60, pause: 60)
        agent.hearing = mic.hearing; agent.screen = screen
        defer { agent.cancel() }
        agent.ingest(heard("explain it", from: now - 0.5, final: true))
        writer.yield(#"data: {"choices":[{"delta":{"content":"done It opens at"}}]}"#)
        await wait { !screen.drafts.isEmpty }
        try await Task.sleep(for: .milliseconds(80))
        mic.speak(true)
        try await Task.sleep(for: .milliseconds(100))
        mic.speak(false)
        try await Task.sleep(for: .milliseconds(400))
        #expect(screen.withdrawn == 0 && screen.current == .done("It opens at"))
        writer.yield(#"data: {"choices":[{"delta":{"content":" nine"}}]}"#)
        writer.yield("data: [DONE]")
        writer.finish()
        await wait { log.ended }
        #expect(screen.answers == ["It opens at nine"])
    }

    /// Asked before the recogniser had closed the request, it wrote the answer onto the end of it, “Write to Sam, yes”, and that was thrown away.
    @Test(arguments: [true, false]) func anAnswerWrittenOntoTheEndOfTheRequestStillCounts(keeps: Bool) async throws {
        let brain = ScriptedBrain([[Step(.confirm("Proceed?"))], [Step(.done("ok"))]])
        let agent = make(brain, RecordingHands(), Log(), lull: 60, pause: nil), began = now - 0.5
        agent.keepsWork = keeps
        agent.ingest(heard("write to Sam", from: began))
        await wait { agent.questioning }
        try #require(agent.questioning)
        try await Task.sleep(for: .milliseconds(60))
        let answer = now, both = Fragment(start: began, end: answer + 0.1, text: "write to Sam, yes", final: true)
        let words = [Fragment(start: began, end: began + 0.4, text: "write to Sam", final: true), Fragment(start: answer, end: answer, text: ", ", final: true),
                     Fragment(start: answer, end: answer + 0.1, text: "yes", final: true)]
        agent.ingest(Revision(range: began..<(answer + 0.1), words: words, transcript: both))
        if keeps { await wait { !agent.busy } } else { try await Task.sleep(for: .milliseconds(150)) }
        #expect(await brain.turns.last?.answer == (keeps ? "yes" : nil) && agent.busy == !keeps)
    }

    /// The recogniser can call half an answer final while they are still saying the rest.
    @Test func anAnswerCalledFinalTooSoonWaitsForTheRestOfIt() async throws {
        let brain = ScriptedBrain([[Step(.confirm("Which one?"))], [Step(.type("half")), Step(.done(""))], [Step(.type("whole")), Step(.done(""))]])
        let hands = RecordingHands(), mic = FakeMic(), agent = make(brain, hands, Log(), lull: 200, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true
        agent.ingest(heard("write to them", from: now - 0.5, final: true))
        await wait { agent.questioning }
        try #require(agent.questioning)
        try await Task.sleep(for: .milliseconds(80))
        let from = now
        mic.speak(true)
        try await Task.sleep(for: .milliseconds(80))
        // No model answers before the next few milliseconds of sound.
        await brain.hold()
        agent.ingest(heard("the second one", from: from, final: true))
        let cut = now
        try await Task.sleep(for: .milliseconds(50))
        await brain.release()
        try await Task.sleep(for: .milliseconds(250))
        mic.speak(false)
        try await Task.sleep(for: .milliseconds(400))
        #expect(hands.moves.isEmpty)
        agent.ingest(heard("on the left", from: cut, final: true))
        await wait { !agent.busy }
        #expect(hands.moves == [.type("whole")])
        let answers = await brain.turns.compactMap(\.answer)
        #expect(answers.contains("the second one on the left"), "\(answers)")
    }

    @Test func silenceAtTheMicrophoneAsksBeforeTheLullButTheAnswerWaitsForIt() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        // A long lull, so the two moments stay apart however busy the machine running the tests is.
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing
        _ = await say("open notes", to: agent, mic: mic)
        let quiet = now
        await wait { await brain.turns.contains { !$0.speaking } }
        let asked = now - quiet
        #expect(asked < 1.5, "asked \(Int(asked * 1000)) ms after the sound stopped, lull is 2500 ms")
        // The plan is back at once, but nothing is done on the strength of a silence alone.
        try? await Task.sleep(for: .milliseconds(120))
        #expect(hands.moves.isEmpty)
        for _ in 0..<1_600 where hands.moves.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(now - quiet >= 2.3)
    }

    @Test func carryingOnAfterASilenceDropsThatQuestionAndNothingFromItRuns() async {
        let brain = ScriptedBrain([[Step(.openApp("Too early")), Step(.done(""))], [Step(.openApp("Notes")), Step(.type("hello")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        // As above: with every test running at once the question alone can take over half a second.
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing
        let began = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        // A natural pause, then the rest of the sentence.
        _ = await say("open notes and write hello", to: agent, mic: mic, from: began)
        await wait(1_600) { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(!hands.moves.contains(.openApp("Too early")))
        #expect(await brain.turns.last { !$0.speaking }?.request == "open notes and write hello")
    }

    /// Words that change after a silence restart the question. Nothing has been done yet, so the restart looks at the screen the usual
    /// way; the slower picture taken on its own is for work that had already touched it.
    @Test(arguments: [true, false]) func aRestartBeforeAnythingWasDoneTakesNoSlowerPictureOfItsOwn(quick: Bool) async {
        let brain = ScriptedBrain([[Step(.openApp("Too early")), Step(.done(""))], [Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let slow = Mutex(0)
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing
        agent.recoveryEyes = { slow.withLock { $0 += 1 }; return shot }
        agent.quickRestart = quick
        var record: RunRecord?
        agent.record = { record = $0 }
        let began = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        _ = await say("open notes now", to: agent, mic: mic, from: began)
        await wait(1_600) { log.ended }
        #expect(hands.moves == [.openApp("Notes")])
        #expect((slow.withLock { $0 } == 0) == quick)
        // The log still says the question was asked again.
        #expect(record?.views?.contains { $0.why.contains("restart") && $0.fresh == !quick } == true)
        #expect(Tuning().restart && !Tuning.before.restart && !Tuning("restart=0").restart)
    }

    @Test func soundAfterTheEndpointHoldsTheAnswerUntilItGoesQuietAgain() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true)
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 150, pause: 60)
        agent.hearing = mic.hearing
        _ = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        // Deliver the answer during actual microphone frames, not before a busy test runner starts the mic.
        let resumed = now
        mic.speak(true)
        await wait { mic.hearing.heard(after: resumed) != nil }
        #expect(mic.hearing.heard(after: resumed) != nil)
        await brain.release()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(hands.moves.isEmpty)
        mic.speak(false)
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func aRoomThatNeverGoesQuietDoesNotHoldTheAnswerForEver() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 150, pause: 60)
        agent.hearing = mic.hearing
        _ = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        mic.speak(true)
        let began = now
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(now - began < 2.5)
    }

    /// The recogniser reports a word some time after it was said. With `caught`, silence ends the request only once it has reported since
    /// the voice stopped, so the question is not asked without the last words and then thrown away.
    @Test func silenceDoesNotEndARequestWhoseLastWordsAreStillOnTheirWay() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true
        // "open" is reported while they are still saying "notes".
        let began = now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        agent.ingest(heard("open", from: began))
        try? await Task.sleep(for: .milliseconds(80))
        mic.speak(false)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(await brain.turns.allSatisfy(\.speaking))
        // The rest arrives after the voice has stopped: nothing more can be on its way, so it is asked at once.
        agent.ingest(heard("open notes", from: began))
        let reported = now
        await wait { await brain.turns.contains { !$0.speaking } }
        #expect(now - reported < 1.0)
        #expect(await brain.turns.first { !$0.speaking }?.request == "open notes")
        #expect(Tuning().caught && !Tuning.before.caught && !Tuning("caught=0").caught)
        #expect(!Tuning().ahead && Tuning.before.ahead && Tuning("ahead=1").ahead)
    }

    /// The recogniser reports the last words some time after they are said, and the wait before a plan is believed starts at that report.
    /// With `silence` the same wait starts where the voice stopped, so the time the report took is not waited for twice.
    @Test(arguments: [true, false], [true, false]) func theWaitBeforeActingCanCountFromTheEndOfTheVoice(fromVoice: Bool, reportedWhileTalking: Bool) async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 1_500, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true; agent.countsFromVoice = fromVoice
        let began = now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        // A short request can be over before the recogniser has reported any of it: its one report is then its first and its last.
        if reportedWhileTalking { agent.ingest(heard("open", from: began)) }
        try? await Task.sleep(for: .milliseconds(60))
        mic.speak(false)
        // The last word is reported a second after the voice stopped.
        try? await Task.sleep(for: .milliseconds(1_000))
        #expect(hands.moves.isEmpty)
        agent.ingest(heard("open notes", from: began))
        let reported = now
        await wait { !hands.moves.isEmpty }
        let acted = now - reported
        #expect(hands.moves.first == .openApp("Notes"))
        if fromVoice { #expect(acted < 1.2, "acted \(Int(acted * 1000)) ms after the last report; 500 ms of the wait were left") }
        else { #expect(acted >= 1.4, "acted \(Int(acted * 1000)) ms after the last report; the whole wait is 1500 ms") }
    }

    /// Counting from the voice never acts while they can still be heard, and never before the recogniser has caught up with them.
    @Test func countingFromTheVoiceStillWaitsForTheWordsAndForQuiet() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 400, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true; agent.countsFromVoice = true
        let began = now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        agent.ingest(heard("open notes", from: began))
        // Still talking, long past the wait: the words have stood still, but nothing is done on them.
        try? await Task.sleep(for: .milliseconds(700))
        #expect(hands.moves.isEmpty)
        mic.speak(false)
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(Tuning("silence=1").silence && !Tuning("silence=0").silence && !Tuning.before.silence)
    }

    @Test(arguments: [true, false]) func questionsWhileTheWordsAreStillArrivingCanBeSwitchedOff(ahead: Bool) async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 2_500, pause: nil)
        agent.asksAhead = ahead
        agent.ingest(heard("open notes", from: now - 0.5))
        // Before the words have paused: a question about the words so far, or none at all. The early question is asked about 0.3 s after
        // the words, so it is waited for, never looked for at that same instant.
        if ahead { await wait { await !brain.turns.isEmpty } } else { try? await Task.sleep(for: .milliseconds(600)) }
        let early = await brain.turns
        #expect(early.allSatisfy(\.speaking) && early.isEmpty == !ahead)
        await wait(1_600) { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func withNoSoundSignalTheLullDecidesAsBefore() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 250, pause: 40)
        agent.ingest(heard("open notes", from: now - 0.5))
        try? await Task.sleep(for: .milliseconds(120))
        #expect(await brain.turns.allSatisfy(\.speaking))
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func lettingGoOfTheTalkKeyEndsTheRequestAtOnce() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 30_000, pause: nil)
        agent.talk(true)
        agent.ingest(heard("open notes", from: now - 0.5))
        try? await Task.sleep(for: .milliseconds(60))
        #expect(hands.moves.isEmpty)
        agent.talk(false)
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func aReleaseBeforeTheFirstTranscriptEndsOnlyThatUtterance() async throws {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))], [Step(.key("tab")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 30_000, pause: nil)
        defer { agent.cancel() }
        agent.talk(true)
        let first = heard("open notes", from: now - 0.2)
        agent.talk(false)
        agent.ingest(first)
        await wait { log.ended }
        #expect(hands.moves == [.openApp("Notes")])
        let later = now
        // A phrase read off the clock twice in the same instant has no length, and its words then count twice.
        try await Task.sleep(for: .milliseconds(5))
        agent.ingest(heard("press tab", from: later))
        try await Task.sleep(for: .milliseconds(60))
        #expect(hands.moves == [.openApp("Notes")])
        agent.ingest(heard("press tab", from: later, final: true))
        await wait { !agent.busy }
        #expect(hands.moves == [.openApp("Notes"), .key("tab")])
    }

    @Test func steadyNoiseIsTheRoomAndAVoiceStandsClearOfIt() {
        let hearing = Hearing()
        hearing.begin(at: 100)
        var clock = 10.0, audio = 0.0
        func feed(_ level: Float, for seconds: Double) {
            var left = seconds
            while left > 0 { clock += 0.02; audio += 0.02; left -= 0.02; hearing.feed(level: level, audioEnd: audio, length: 0.02, now: clock) }
        }
        feed(0.02, for: 4)
        #expect(hearing.sound(now: clock) == nil, "a steady hum is not a voice")
        feed(0.2, for: 0.5)
        let voice = hearing.sound(now: clock)
        #expect(voice != nil)
        #expect(abs((voice?.end ?? 0) - (100 + audio)) < 0.001, "on the recogniser's clock")
        #expect(abs((voice?.end ?? 0) - (voice?.start ?? 0) - 0.5) < 0.05)
        feed(0.02, for: 0.3)
        #expect(hearing.sound(now: clock)?.at ?? 0 < clock - 0.25, "the voice has stopped")
        #expect(hearing.sound(now: clock + 1) == nil, "a microphone that stopped reporting is not trusted")
    }
}

@Suite struct RequestTests {
    private func parts(_ body: [String: Any]) -> [String] {
        let messages = body["messages"] as? [[String: Any]] ?? []
        return ((messages.last?["content"] as? [[String: Any]]) ?? []).compactMap { $0["type"] as? String }
    }
    private let turn = Turn(request: "go", earlier: [], done: [], app: "")

    @Test func thePictureGoesBeforeTheWordsUnlessSwitchedOff() throws {
        let choice = ModelChoice(name: "Any", address: "http://localhost:11434/v1", model: "order-test")
        let now = try #require(ChatBrain(choice, key: nil) { _ in (200, lines([])) })
        #expect(parts(now.body(turn, shot: shot, plain: false)) == ["image_url", "text"])
        let before = try #require(ChatBrain(choice, key: nil, tuning: Tuning("first=0")) { _ in (200, lines([])) })
        #expect(parts(before.body(turn, shot: shot, plain: false)) == ["text", "image_url"])
        #expect(now.body(turn, shot: shot, plain: false)["stream_options"] != nil)
        #expect(now.body(turn, shot: shot, plain: true)["stream_options"] == nil)
    }

    @Test func onlyCalibratedModelsMarkAFreshPictureForReuse() throws {
        func messages(_ tuning: Tuning, marked: Bool = true, plain: Bool = false, after: Bool = false) throws -> [[String: Any]] {
            let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m", marks: marked)
            let brain = try #require(ChatBrain(choice, key: nil, tuning: tuning))
            var request = turn
            if after { request.done = ["scrolled"] }
            let frame = Shot(jpeg: Data([after ? 2 : 1]), width: 1, height: 1, bounds: .zero)
            return try #require(brain.body(request, shot: frame, plain: plain)["messages"] as? [[String: Any]])
        }
        let text = Briefing.instructions(.pixels)
        for result in try [messages(Tuning(), marked: false), messages(Tuning(), plain: true), messages(Tuning("first=0")), messages(Tuning.before)] {
            #expect(result[0]["content"] is String)
            #expect(!String(describing: result).contains("cache_control"))
        }
        for after in [false, true] {
            let result = try messages(Tuning(), after: after)
            #expect(result[0]["content"] as? String == text)
            let image = try #require((result[1]["content"] as? [[String: Any]])?.first)
            #expect((image["cache_control"] == nil) == after)
            #expect((image["image_url"] as? [String: String])?["url"] == "data:image/jpeg;base64," + (after ? "Ag==" : "AQ=="))
        }
    }

    @Test func aServiceThatTurnsDownTheExtrasIsAskedAgainPlainlyAndRemembered() async throws {
        /// For each request sent: whether it carried the extras, and the order of its parts.
        let sent = Mutex<[String]>([])
        let choice = ModelChoice(name: "Strict", address: "http://localhost:11434/v1", model: "strict-\(UInt64.random(in: 0..<UInt64.max))")
        let brain = try #require(ChatBrain(choice, key: nil) { request in
            let text = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            let extras = text.contains("stream_options")
            let pictureFirst = (text.range(of: "image_url")?.lowerBound ?? text.endIndex) < (text.range(of: "\"type\":\"text\"")?.lowerBound ?? text.startIndex)
            sent.withLock { $0.append("\(extras ? "extras" : "plain")\(pictureFirst ? "" : ", words first")") }
            if extras { return (400, lines([#"{"error":{"message":"unknown field stream_options"}}"#])) }
            return (200, lines([#"data: {"choices":[{"delta":{"content":"click 10,10 Go\ndone"}}]}"#, "data: [DONE]"]))
        })
        #expect(try await brain.next(turn, shot: shot).map(\.summary) == ["click “Go”", "done"])
        _ = try await brain.next(turn, shot: shot)
        // Asked again without the extras, picture still sent first, and the extras are not tried a second time.
        #expect(sent.withLock { $0 }.count == 3)
        #expect(sent.withLock { $0 }.first == "extras")
        #expect(sent.withLock { $0 }.dropFirst().allSatisfy { $0.hasPrefix("plain") })
    }

    @Test func whatTheServiceSaysItUsedIsKeptWithTheQuestion() async throws {
        let choice = ModelChoice(name: "Counts", address: "http://localhost:11434/v1", model: "usage-test")
        let brain = try #require(ChatBrain(choice, key: nil) { _ in
            (200, lines([
                #"data: {"choices":[{"delta":{"content":"done"}}]}"#,
                #"data: {"choices":[],"usage":{"prompt_tokens":2406,"completion_tokens":21,"prompt_tokens_details":{"cached_tokens":2349},"cost":0.00004}}"#,
                "data: [DONE]"
            ]))
        })
        let marks = Marks()
        _ = try await Marks.$current.withValue(marks) { try await brain.next(turn, shot: shot) }
        #expect(marks.use == Marks.Use(input: 2406, cached: 2349, output: 21, cost: 0.00004, reported: true))
        #expect(marks.detail.contains("2349 of them from the service's cache"))
    }

    @Test func aDeadConnectionIsRedialledOnceAndOnlyThat() async throws {
        let calls = Mutex(0)
        func send(failing error: (any Error)?, times: Int) -> () async throws -> String {
            { let n = calls.withLock { $0 += 1; return $0 }; if let error, n <= times { throw error }; return "ok" }
        }
        #expect(try await Link.attempt(redial: true, send(failing: URLError(.networkConnectionLost), times: 1)) == "ok")
        #expect(calls.withLock { $0 } == 2)
        calls.withLock { $0 = 0 }
        await #expect(throws: URLError.self) { _ = try await Link.attempt(redial: true, send(failing: URLError(.networkConnectionLost), times: 2)) }
        #expect(calls.withLock { $0 } == 2, "one more try, not a loop")
        calls.withLock { $0 = 0 }
        await #expect(throws: URLError.self) { _ = try await Link.attempt(redial: false, send(failing: URLError(.networkConnectionLost), times: 1)) }
        #expect(calls.withLock { $0 } == 1, "switched off: the old behaviour")
        calls.withLock { $0 = 0 }
        await #expect(throws: URLError.self) { _ = try await Link.attempt(redial: true, send(failing: URLError(.badServerResponse), times: 1)) }
        #expect(calls.withLock { $0 } == 1, "a refusal from the service is not a dead connection")
        // A request the agent has already cancelled is not sent again.
        calls.withLock { $0 = 0 }
        let cancelled = Task { () -> String? in
            withUnsafeCurrentTask { $0?.cancel() }
            return try? await Link.attempt(redial: true, send(failing: URLError(.networkConnectionLost), times: 1))
        }
        #expect(await cancelled.value == nil)
        #expect(calls.withLock { $0 } == 1)
    }
}

@MainActor private final class FakeShortcuts: Shortcuts {
    var step: Step?
    var asked = [String]()
    var moved = true
    init(_ step: Step?) { self.step = step }
    func watch(_ step: Step) async -> @Sendable () async -> Bool { let moved = moved; return { moved } }
    func fits(_ request: String) -> Bool { ScrollWords.parse(request) != nil }
    func step(for request: String) async -> Step? { asked.append(request); return step }
}

@MainActor @Suite struct LocalScrollTests {
    @Test func plainScrollRequestsAreReadAndEverythingElseIsNot() {
        func ask(_ text: String) -> ScrollAsk? { ScrollWords.parse(text) }
        #expect(ask("scroll down") == ScrollAsk(dx: 0, dy: 1, amount: .usual))
        #expect(ask("Scroll down.") == ScrollAsk(dx: 0, dy: 1, amount: .usual))
        #expect(ask("please scroll up a bit") == ScrollAsk(dx: 0, dy: -1, amount: .little))
        #expect(ask("can you scroll down the page") == ScrollAsk(dx: 0, dy: 1, amount: .usual))
        #expect(ask("scroll back up") == ScrollAsk(dx: 0, dy: -1, amount: .usual, back: true))
        #expect(ask("scroll to the bottom") == ScrollAsk(dx: 0, dy: 1, amount: .end))
        #expect(ask("scroll right") == ScrollAsk(dx: 1, dy: 0, amount: .usual))
        #expect(ask("scroll down 394 pixels") == ScrollAsk(dx: 0, dy: 1, amount: .pixels(394)))
        #expect(ask("scroll down by 200 px") == ScrollAsk(dx: 0, dy: 1, amount: .pixels(200)))
        #expect(ask("scroll down two pages") == ScrollAsk(dx: 0, dy: 1, amount: .pages(2)))
        #expect(ask("scroll up half a page") == ScrollAsk(dx: 0, dy: -1, amount: .pages(0.5)))
        #expect(ask("scroll down twice") == ScrollAsk(dx: 0, dy: 1, amount: .times(2)))
        #expect(ask("scroll down 3 times please") == ScrollAsk(dx: 0, dy: 1, amount: .times(3)))
        // Anything that needs to see the screen or names a place is not for it.
        for other in ["scroll down until you see pricing", "scroll to the bottom of the comments",
                      "scroll down to the comments", "scroll the sidebar down", "scroll down in the left panel",
                      "scroll", "scroll down and click sign in", "open safari", "scroll down the list",
                      "scroll down 0 pixels", "scroll down 40 pages", "stop scrolling", "scroll down a few lines"] {
            #expect(ask(other) == nil, "“\(other)” goes to the model")
        }
    }

    @Test func localScrollLimitsApplyToEverySpelling() {
        for unit in ["page", "pages", "time", "times"] {
            #expect(ScrollWords.parse("scroll down 10 \(unit)") != nil)
            #expect(ScrollWords.parse("scroll down 11 \(unit)") == nil)
        }
        for unit in ["pixel", "pixels", "px", "point", "points"] {
            #expect(ScrollWords.parse("scroll up 20000 \(unit)")?.amount == .pixels(20_000))
            #expect(ScrollWords.parse("scroll up 20001 \(unit)") == nil)
        }
    }

    @Test func anAmountTheyNamedIsKeptAndTheUsualOneFollowsThePane() {
        #expect(ScrollAsk(dx: 0, dy: 1, amount: .pixels(394)).distance(in: 900) == 394)
        #expect(ScrollAsk(dx: 0, dy: 1, amount: .pixels(394)).distance(in: 200) == 394)
        #expect(ScrollAsk(dx: 0, dy: 1, amount: .usual).distance(in: 1000) == 700)
        #expect(ScrollAsk(dx: 0, dy: 1, amount: .usual).distance(in: 400) == 280)
        #expect(ScrollAsk(dx: 0, dy: 1, amount: .little).distance(in: 1000) == 250)
        #expect(ScrollAsk(dx: 0, dy: 1, amount: .pages(2)).distance(in: 1000) == 1800)
    }

    @Test func onlyAPaneThatCannotBeMistakenIsChosen() {
        let window = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let page = CGRect(x: 0, y: 60, width: 1000, height: 740), side = CGRect(x: 0, y: 60, width: 240, height: 740), list = CGRect(x: 240, y: 60, width: 760, height: 740)
        func sample(_ x: CGFloat, _ y: CGFloat, _ panes: [CGRect], unread: Bool = false) -> Panes.Sample { .init(point: CGPoint(x: x, y: y), panes: panes, unread: unread) }
        // One pane: chosen, at the sample nearest its middle.
        let one = Panes.choose([sample(250, 240, [page]), sample(500, 400, [page]), sample(750, 560, [page]), sample(500, 20, [])], focus: nil, window: window)
        #expect(one?.point == CGPoint(x: 500, y: 400) && one?.size == page.size)
        // Two panes side by side and the keyboard in neither: not certain.
        let two = [sample(120, 400, [side]), sample(500, 400, [list]), sample(750, 400, [list])]
        #expect(Panes.choose(two, focus: nil, window: window) == nil)
        #expect(Panes.choose(two, focus: [], window: window) == nil)
        // The keyboard is in the list and the list is much the larger: the list.
        #expect(Panes.choose(two, focus: [list], window: window)?.point == CGPoint(x: 500, y: 400))
        // The keyboard is in the narrow side pane, where an app may simply have left it: not certain.
        #expect(Panes.choose(two, focus: [side], window: window) == nil)
        // Two panes of much the same size: the keyboard alone does not settle it.
        let left = CGRect(x: 0, y: 60, width: 480, height: 740), right = CGRect(x: 480, y: 60, width: 520, height: 740)
        #expect(Panes.choose([sample(250, 400, [left]), sample(750, 400, [right])], focus: [right], window: window) == nil)
        // A pane inside the page, anywhere in it: not certain, even with the keyboard there.
        let inner = CGRect(x: 600, y: 300, width: 300, height: 300)
        let nested = [sample(250, 240, [page]), sample(500, 400, [page]), sample(750, 400, [inner, page])]
        #expect(Panes.choose(nested, focus: nil, window: window) == nil)
        #expect(Panes.choose(nested, focus: [page], window: window) == nil)
        // A page whose contents are not being reported could hide panes: not certain.
        #expect(Panes.choose([sample(500, 400, [page], unread: true)], focus: nil, window: window) == nil)
        // A web page may hold a pane the browser does not report: not certain, unless that experiment is switched on.
        let site = [Panes.Sample(point: CGPoint(x: 500, y: 400), panes: [page], web: true)]
        #expect(Panes.choose(site, focus: [page], window: window) == nil)
        #expect(Panes.choose(site, focus: [page], window: window, pages: true)?.point == CGPoint(x: 500, y: 400))
        // One pane found, but the keyboard is in another one too narrow to have been sampled: not certain.
        #expect(Panes.choose([sample(500, 400, [list]), sample(750, 400, [list])], focus: [CGRect(x: 0, y: 60, width: 150, height: 740)], window: window) == nil)
        // The one pane there is covers only a corner of the window: not certain.
        #expect(Panes.choose([sample(120, 400, [side]), sample(500, 400, []), sample(750, 400, []), sample(500, 600, [])], focus: nil, window: window) == nil)
        // A scroll area and the page inside it share a frame: one pane.
        let wrapper = CGRect(x: 0, y: 60, width: 1000, height: 756)
        #expect(Panes.same(page, wrapper))
        // Nothing scrolls: nothing to choose.
        #expect(Panes.choose([sample(500, 400, [])], focus: nil, window: window) == nil)
    }

    private func make(_ brain: any Brain, _ hands: RecordingHands, _ log: Log, _ shortcuts: FakeShortcuts, moved: Bool = true) -> DirectAgent {
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(120), sure: .milliseconds(120),
                                status: { log.states.append($0) })
        shortcuts.moved = moved
        agent.shortcuts = shortcuts
        return agent
    }
    private func heard(_ text: String, final: Bool = false) -> Revision {
        let now = ProcessInfo.processInfo.systemUptime
        return Revision(range: (now - 0.4)..<now, words: [], transcript: Fragment(start: now - 0.4, end: now, text: text, final: final))
    }
    private let glide = Step(.glide(CGPoint(x: 500, y: 400), dx: 0, dy: 560), note: "the only scrolling pane in the window")

    @Test func aCertainScrollRunsHereAndTheModelIsNotAskedTheFinishedRequest() async {
        let brain = ScriptedBrain([[Step(.scroll(CGPoint(x: 1, y: 1), dx: 0, dy: 5)), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), shortcuts = FakeShortcuts(glide)
        let agent = make(brain, hands, log, shortcuts)
        agent.submit("scroll down")
        await wait { log.states.contains { if case .finished = $0 { true } else { false } } }
        #expect(hands.moves == [glide.move])
        #expect(await brain.turns.isEmpty)
        #expect(agent.memory.recent.first?.steps.first?.contains("CONFIRMED:") == true)
        #expect(agent.timings?.contains("no model") == true)
    }

    @Test func anUncertainScrollGoesToTheModelUntouched() async {
        let model = Step(.scroll(CGPoint(x: 300, y: 300), dx: 0, dy: 5))
        let brain = ScriptedBrain([[model, Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), shortcuts = FakeShortcuts(nil)
        let agent = make(brain, hands, log, shortcuts)
        agent.submit("scroll down")
        await wait { log.states.contains { if case .finished = $0 { true } else { false } } }
        #expect(hands.moves == [model.move])
        #expect(await brain.turns.count == 1)
        #expect(shortcuts.asked == ["scroll down"])
    }

    @Test func whenNothingMovedTheModelIsToldAndCarriesOn() async {
        let brain = ScriptedBrain([[Step(.done("already at the end"))]])
        let hands = RecordingHands(), log = Log(), shortcuts = FakeShortcuts(glide)
        let agent = make(brain, hands, log, shortcuts, moved: false)
        agent.submit("scroll down")
        await wait { log.states.contains { if case .finished = $0 { true } else { false } } }
        #expect(hands.moves == [glide.move])
        #expect(await brain.turns.last?.done.first?.contains("ATTEMPTED:") == true)
        #expect(await brain.turns.last?.done.first?.contains("nothing on the screen moved") == true)
    }

    @Test func aSpokenScrollWaitsUntilTheyHaveReallyFinishedSoALaterAmountIsHeard() async {
        let brain = ScriptedBrain([[Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), shortcuts = FakeShortcuts(glide)
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(60), sure: .milliseconds(400),
                                status: { log.states.append($0) })
        agent.shortcuts = shortcuts
        // Both transcripts revise the same audio, even if other AppKit tests hold the main thread.
        let start = ProcessInfo.processInfo.systemUptime - 1
        agent.ingest(said("scroll down", at: start, final: false))
        // The words have paused, but not for long enough to be sure: nothing is scrolled yet.
        try? await Task.sleep(for: .milliseconds(200))
        #expect(hands.moves.isEmpty)
        shortcuts.step = Step(.glide(CGPoint(x: 500, y: 400), dx: 0, dy: 394), note: "the only scrolling pane in the window")
        agent.ingest(said("scroll down 394 pixels", at: start + 0.2, final: false))
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves == [.glide(CGPoint(x: 500, y: 400), dx: 0, dy: 394)])
        #expect(shortcuts.asked.last == "scroll down 394 pixels")
    }

    @Test func aRequestThatIsNotAPlainScrollNeverTouchesTheShortcut() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), shortcuts = FakeShortcuts(glide)
        let agent = make(brain, hands, log, shortcuts)
        agent.submit("scroll down until you see the pricing table")
        await wait { log.states.contains { if case .finished = $0 { true } else { false } } }
        #expect(shortcuts.asked.isEmpty)
        #expect(hands.moves == [.openApp("Notes")])
    }
}

@Suite struct SnapTests {
    private let left = CGRect(x: 100, y: 100, width: 60, height: 40), right = CGRect(x: 164, y: 100, width: 60, height: 40)
    @Test func aPointOnAControlIsNeverMoved() {
        #expect(Snap.choose(CGPoint(x: 130, y: 120), among: [left, right]) == nil)
        #expect(Snap.choose(CGPoint(x: 159, y: 139), among: [left, right]) == nil, "its very edge is still the control")
        #expect(Snap.choose(CGPoint(x: 165, y: 101), among: [left, right]) == nil)
    }
    @Test func betweenTwoNeighboursItStaysWhereTheModelPutIt() {
        // The 4-point gap between two buttons: either could be meant.
        #expect(Snap.choose(CGPoint(x: 162, y: 120), among: [left, right]) == nil)
        #expect(Snap.choose(CGPoint(x: 161, y: 120), among: [left, right]) == nil)
        #expect(Snap.choose(CGPoint(x: 163, y: 120), among: [left, right]) == nil)
        // Just above the gap, about as near to both.
        #expect(Snap.choose(CGPoint(x: 162, y: 95), among: [left, right]) == nil)
    }
    @Test func besideOneControlWithNoOtherNearItMovesOntoThatOne() {
        // Six points left of the left button; the right one is far beyond reach.
        let moved = Snap.choose(CGPoint(x: 94, y: 120), among: [left, right])
        #expect(moved == CGPoint(x: 104, y: 120))
        #expect(moved.map(left.contains) == true && moved.map(right.contains) == false)
        // Below the left button, well clear of the right one.
        #expect(Snap.choose(CGPoint(x: 110, y: 146), among: [left, right]).map(left.contains) == true)
        // Nothing within reach: left alone.
        #expect(Snap.choose(CGPoint(x: 60, y: 120), among: [left, right]) == nil)
        #expect(Snap.choose(CGPoint(x: 94, y: 120), among: []) == nil)
    }
    @Test func itIsOffUnlessAskedFor() {
        #expect(Tuning().snap == false)
        #expect(Tuning("snap=1").snap == true)
        #expect(Tuning.before.snap == false && Tuning.before.endpoint == 0 && !Tuning.before.first && !Tuning.before.scroll && !Tuning.before.redial)
    }
}

@MainActor @Suite struct SeekTests {
    private func line(_ text: String, _ y: CGFloat, x: CGFloat = 40) -> SeenLine { SeenLine(text: text, box: CGRect(x: x, y: y, width: 300, height: 20)) }

    @Test func wordsAreFoundWhateverTheirCaseOrPunctuationAndAcrossALineBreak() {
        let lines = [line("Upbeat Lofi Mix ⚡️ Beats to Boost Your Energy", 300), line("Why the rush? - lo-fi beats", 400), line("for work/study", 424), line("Other thing", 600)]
        #expect(LocalSeek.places("upbeat lofi mix", in: lines).count == 1)
        #expect(LocalSeek.places("Why the rush", in: lines).count == 1)
        #expect(LocalSeek.places("lo-fi beats for work", in: lines).count == 1, "runs on to the line below")
        #expect(LocalSeek.places("Warm Lofi Coffee", in: lines).isEmpty)
        #expect(LocalSeek.places("  ", in: lines).isEmpty)
        // A row handed over in pieces is put back together, rows top to bottom.
        let pieces = [SeenLine(text: "boats", box: CGRect(x: 200, y: 301, width: 60, height: 20)), SeenLine(text: "Post about", box: CGRect(x: 40, y: 300, width: 150, height: 20)),
                      SeenLine(text: "next row", box: CGRect(x: 40, y: 340, width: 100, height: 20)), SeenLine(text: "above", box: CGRect(x: 40, y: 99, width: 100, height: 20))]
        #expect(LocalSeek.rows(pieces).map(\.text) == ["above", "Post about boats", "next row"])
    }

    @Test func scrollToIsReadFromALine() {
        #expect(Reply.line("scrollto 480,300 Upbeat Lofi Mix", shot: shot) == Step(.seek(CGPoint(x: 1061, y: 651), "Upbeat Lofi Mix")))
        #expect(Reply.line("scrollto 480,300", shot: shot) == Step(.unread("scrollto 480,300")))
        #expect(Briefing.instructions(.pixels, seek: true).contains("scrollto") && !Briefing.instructions(.pixels).contains("scrollto"))
        #expect(Tuning().seek == false && Tuning("seek=1").seek && Tuning().loaded == false)
    }

    @Test func itScrollsThreeQuartersOfThePaneUntilTheWordsShowThenStops() async throws {
        let at = Mutex(0), moves = Mutex([Move]())
        let pages = [[line("first", 200)], [line("second", 200)], [line("the Target Words here", 500)], [line("never reached", 200)]]
        let seek = LocalSeek(pane: { _ in CGRect(x: 0, y: 100, width: 1000, height: 800) }, read: { _ in pages[min(at.withLock { $0 }, 3)] },
                             look: { _ in [UInt8(at.withLock { $0 })] }, changed: { before, _ in before != [UInt8(at.withLock { $0 })] }, rest: { _ in })
        let said = try await seek.seek("target words", at: CGPoint(x: 500, y: 500)) { move in moves.withLock { $0.append(move) }; at.withLock { $0 += 1 }; return "scrolled" }
        #expect(moves.withLock { $0 } == [.glide(CGPoint(x: 500, y: 500), dx: 0, dy: 600), .glide(CGPoint(x: 500, y: 500), dx: 0, dy: 600)])
        #expect(said.contains("2 screens") && said.contains("can now be read"))
    }

    @Test func itHandsBackAtTheEndOfThePageAndAtItsLimit() async throws {
        let at = Mutex(0)
        let seek = LocalSeek(pane: { _ in CGRect(x: 0, y: 100, width: 1000, height: 800) }, read: { _ in [SeenLine(text: "nothing useful", box: .zero)] },
                             look: { _ in [UInt8(min(at.withLock { $0 }, 2))] }, changed: { before, _ in before != [UInt8(min(at.withLock { $0 }, 2))] }, rest: { _ in })
        seek.patience = .zero
        // The page stops moving after two scrolls.
        let ended = try await seek.seek("target", at: .zero) { _ in at.withLock { $0 += 1 }; return "scrolled" }
        #expect(ended.hasPrefix("FAILED:"))
        #expect(ended.contains("reached the end") && ended.contains("2 screens"), "\(ended)")
        #expect(at.withLock { $0 } == 4, "one more try at the end, in case more was still loading")
        // A page that never ends: it gives up after its limit.
        let turns = Mutex(0)
        let endless = LocalSeek(pane: { _ in CGRect(x: 0, y: 100, width: 1000, height: 800) }, read: { _ in [] }, look: { _ in nil }, changed: { _, _ in true }, rest: { _ in })
        endless.limit = 4
        let stopped = try await endless.seek("target", at: .zero) { _ in turns.withLock { $0 += 1 }; return "scrolled" }
        #expect(stopped.hasPrefix("FAILED:"))
        #expect(turns.withLock { $0 } == 4 && stopped.contains("did not show"))
    }

    @Test func whatCannotBeReadOrLocatedIsReportedNotGuessed() async {
        let blind = LocalSeek(pane: { _ in CGRect(x: 0, y: 100, width: 1000, height: 800) }, read: { _ in nil }, look: { _ in nil }, changed: { _, _ in true }, rest: { _ in })
        await #expect(throws: Issue.self) { _ = try await blind.seek("target", at: .zero) { _ in "scrolled" } }
        let nowhere = LocalSeek(pane: { _ in nil }, read: { _ in [] }, look: { _ in nil }, changed: { _, _ in true }, rest: { _ in })
        await #expect(throws: Issue.self) { _ = try await nowhere.seek("target", at: .zero) { _ in "scrolled" } }
    }

    @Test func aStopWhileItIsScrollingEndsIt() async {
        let endless = LocalSeek(pane: { _ in CGRect(x: 0, y: 100, width: 1000, height: 800) }, read: { _ in [] }, look: { _ in nil }, changed: { _, _ in true },
                                rest: { _ in try? await Task.sleep(for: .milliseconds(20)) })
        endless.limit = 1000
        let task = Task { @MainActor in try await endless.seek("target", at: .zero) { _ in "scrolled" } }
        try? await Task.sleep(for: .milliseconds(80))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}

/// Answers from a script and keeps what it was told each time.
private final class TurnBrain: Brain {
    let turns = Mutex([Turn]())
    private let reply: @Sendable (Int) -> [Step]
    init(_ reply: @escaping @Sendable (Int) -> [Step]) { self.reply = reply }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let number = turns.withLock { $0.append(turn); return $0.count }
        return reply(number)
    }
}

@MainActor private final class FakeSeeker: Seeker {
    var asked = [Int]()
    func seek(_ text: String, at point: CGPoint, scroll: @MainActor (Move) async throws -> String) async throws -> String { "scrolled 1 screens; “\(text)” can now be read on screen" }
    func read(_ screens: Int, at point: CGPoint, scroll: @MainActor (Move) async throws -> String) async throws -> String {
        asked.append(screens)
        return "went down through \(screens) screens. The writing on them, top to bottom:\nfirst post about cats\nsecond post about boats"
    }
}

/// A made-up long page seen through a pane: rows at fixed places, and it stops at its ends as a real one does. A row cut by the pane's edge reads as rubbish.
final class FakePage: Sendable {
    let pane = CGRect(x: 0, y: 100, width: 1000, height: 800)
    let rows: [(String, CGFloat)]
    let height: CGFloat
    let offset: Mutex<CGFloat>
    /// Writing that stays where it is while the page scrolls under it, such as a side list.
    let fixtures: [SeenLine]
    init(_ texts: [String], pitch: CGFloat = 37, at offset: CGFloat = 0, fixtures: [SeenLine] = []) {
        rows = texts.enumerated().map { ($1, CGFloat($0) * pitch) }
        height = CGFloat(texts.count - 1) * pitch + 20
        self.offset = Mutex(offset)
        self.fixtures = fixtures
    }
    func lines() -> [SeenLine] {
        let top = offset.withLock { $0 }
        return fixtures + rows.compactMap { text, y in
            let box = CGRect(x: 40, y: pane.minY + y - top, width: 300, height: 20).intersection(pane)
            return box.isNull || box.height < 4 ? nil : SeenLine(text: box.height < 20 ? String(text.prefix(3)) + "~" : text, box: box)
        }
    }
    func scroll(_ move: Move) {
        if case .glide(_, _, let dy) = move { offset.withLock { $0 = min(max($0 + CGFloat(dy), 0), max(height - pane.height, 0)) } }
    }
    private func picture() -> [UInt8] { withUnsafeBytes(of: offset.withLock { $0 }) { Array($0) } }
    @MainActor func reader() -> LocalSeek {
        let seek = LocalSeek(pane: { [pane] _ in pane }, read: { [self] _ in lines() },
                             look: { [self] _ in picture() }, changed: { [self] before, _ in before != picture() }, rest: { _ in })
        seek.patience = .zero
        return seek
    }
}

@MainActor @Suite struct MemoryTests {
    private func line(_ text: String, _ y: CGFloat) -> SeenLine { SeenLine(text: text, box: CGRect(x: 40, y: y, width: 300, height: 20)) }

    @Test func aNoteComesBackWithTheNextQuestionAndTouchesNothing() async {
        let brain = TurnBrain { $0 == 1 ? [Step(.note("the first post is about cats")), Step(.scroll(CGPoint(x: 5, y: 5), dx: 0, dy: 5))] : [Step(.done("cats"))] }
        let hands = RecordingHands(), log = Log()
        let agent = agent(brain, hands, log)
        agent.submit("scroll through this and tell me what it is about")
        await wait { log.ended }
        #expect(hands.moves == [.scroll(CGPoint(x: 5, y: 5), dx: 0, dy: 5)])
        let second = brain.turns.withLock { $0.count > 1 ? $0[1].done : [] }
        #expect(second.first?.contains("noted: the first post is about cats") == true && second.count == 2)
    }

    @Test func whatWasReadIsHandedToTheModelAndNothingElseRunsBeforeAFreshLook() async {
        let brain = TurnBrain { $0 == 1 ? [Step(.read(CGPoint(x: 5, y: 5), 6)), Step(.click(CGPoint(x: 9, y: 9), right: false, count: 1))] : [Step(.done("cats and boats"))] }
        let hands = RecordingHands(), log = Log(), seeker = FakeSeeker()
        let agent = agent(brain, hands, log)
        agent.seeker = seeker
        agent.submit("scroll through the first 20 posts and tell me what they are about")
        await wait { log.ended }
        #expect(seeker.asked == [6])
        #expect(hands.moves.isEmpty, "the click written before the reading was known must not run")
        #expect(brain.turns.withLock { $0.count > 1 ? $0[1].done.joined() : "" }.contains("second post about boats"))
        #expect(brain.turns.withLock { $0.last?.done.first?.contains("CONFIRMED:") == true })
        #expect(log.states.contains(.finished("cats and boats")))
    }

    private func lines(_ text: String) -> [String] { text.components(separatedBy: "top to bottom:\n").last?.components(separatedBy: "\n") ?? [] }

    @Test func readingGoesScreenByScreenTakingEachLineOnceInOrder() async throws {
        let texts = (0..<100).map { "row \($0) of the page" }
        let page = FakePage(texts)
        let moves = Mutex([Move]())
        let down = try await page.reader().read(30, at: CGPoint(x: 500, y: 500)) { move in moves.withLock { $0.append(move) }; page.scroll(move); return "scrolled" }
        #expect(lines(down) == texts, "every row once and in order, the first at the very top and the last at the very bottom included")
        #expect(down.contains("reached the end"))
        #expect(moves.withLock { $0.first } == .glide(CGPoint(x: 500, y: 500), dx: 0, dy: 720), "nearly a whole pane at a time")
        // Upwards from the bottom, what is met later stands earlier on the page.
        let up = try await page.reader().read(-30, at: CGPoint(x: 500, y: 500)) { move in page.scroll(move); return "scrolled" }
        #expect(lines(up) == texts && up.contains("reached the top"))
    }

    @Test func rowsThatReadTheSameAreAllKept() async throws {
        let texts = (0..<60).flatMap { ["post \($0) is about something", "Reply · Like · Share"] }
        let page = FakePage(texts)
        let text = try await page.reader().read(30, at: .zero) { move in page.scroll(move); return "scrolled" }
        #expect(lines(text) == texts)
    }

    @Test func aRowCutOffAtTheStartIsLeftOutAndReadingCarriesOnWithoutRepeats() async throws {
        let texts = (0..<120).map { "row \($0) of the page" }
        // Row 20 is half hidden above the pane when the reading starts.
        let page = FakePage(texts, at: 750)
        let reader = page.reader()
        let first = try await reader.read(2, at: .zero) { move in page.scroll(move); return "scrolled" }
        #expect(lines(first).first == texts[21] && first.contains("there is more below") && first.contains("2 screens"))
        let second = try await reader.read(30, at: .zero) { move in page.scroll(move); return "scrolled" }
        #expect(lines(first) + lines(second) == Array(texts[21...]), "the second reading starts where the first stopped")
    }

    @Test func writingThatStaysPutWhileThePageScrollsIsHandedOverOnce() async throws {
        let texts = (0..<100).map { "row \($0) of the page" }
        // A side list: one entry between the first two rows, one further down. On later screens they would sit on other rows' lines.
        let side = [SeenLine(text: "Home", box: CGRect(x: 600, y: 124, width: 80, height: 12)),
                    SeenLine(text: "Sign in to like videos", box: CGRect(x: 600, y: 492, width: 200, height: 12))]
        let page = FakePage(texts, fixtures: side)
        let text = try await page.reader().read(30, at: .zero) { move in page.scroll(move); return "scrolled" }
        var expected = texts
        expected.insert("Sign in to like videos", at: 11)
        expected.insert("Home", at: 1)
        #expect(lines(text) == expected && text.contains("reached the end"))
    }

    @Test func aReadingStopsWhenAnotherAppsWindowComesInFront() async throws {
        let page = FakePage((0..<120).map { "row \($0) of the page" })
        let reader = page.reader(), scrolls = Mutex(0)
        // After two scrolls the point belongs to another app.
        reader.owner = { _ in scrolls.withLock { $0 } < 2 ? 11 : 22 }
        let text = try await reader.read(30, at: .zero) { move in scrolls.withLock { $0 += 1 }; page.scroll(move); return "scrolled" }
        #expect(scrolls.withLock { $0 } == 2 && text.contains("another window came in front") && text.contains("1 screens"))
        #expect(lines(text).last == "row 40 of the page", "what was read after the other window came in front is left out")
    }

    @Test func howFarTheWritingMovedIsJudgedFromRowsOnBothScreens() {
        let before = [line("Reply", 200), line("a post about boats", 300), line("Reply", 400), line("a post about trains", 700)]
        // The pane stopped short at its end: the rows found once say so, whatever the rows that repeat suggest.
        let now = [line("a post about boats", 150), line("Reply", 250), line("a post about trains", 550), line("Reply", 600)]
        #expect(LocalSeek.shift(from: before, to: now, asked: 200) == 150)
        // Only rows that repeat: they can back up the distance asked for.
        let same = [line("Reply", 100), line("Reply", 300), line("Reply", 500)]
        #expect(LocalSeek.shift(from: same, to: same, asked: 400) == 400)
        #expect(LocalSeek.shift(from: before, to: [line("something else", 300)], asked: 200) == nil)
        // Upwards the writing moves down the screen.
        #expect(LocalSeek.shift(from: now, to: before, asked: -200) == -150)
    }

    @Test func consecutiveCappedReadingsDeliverEveryRowInBothDirections() async throws {
        let texts = (0..<100).map { "row \($0) of the page" }
        let page = FakePage(texts), reader = page.reader()
        reader.room = 105
        for direction in [30, -30] {
            var received = [String](), finished = false
            for _ in 0..<40 {
                let result = try await reader.read(direction, at: .zero) { move in page.scroll(move); return "scrolled" }
                let part = lines(result)
                #expect(part.joined(separator: "\n").count <= reader.room)
                if direction > 0 { received += part } else { received = part + received }
                if result.contains("that is all of it") { finished = true; break }
            }
            #expect(finished && received == texts)
        }
    }

    @Test func evenASingleOversizedRowContinuesBeforeScrolling() async throws {
        let row = String(repeating: "A🌊B", count: 20)
        let page = FakePage([row]), reader = page.reader()
        reader.room = 13
        var received = ""
        for _ in 0..<5 {
            let result = try await reader.read(1, at: .zero) { _ in "stopped" }
            received += lines(result).joined()
        }
        #expect(received == row)
    }

    @Test func readingStopsWhenThereIsAsMuchAsCanBeHandedOver() async throws {
        let turns = Mutex(0)
        let seek = LocalSeek(pane: { _ in CGRect(x: 0, y: 100, width: 1000, height: 800) },
                             read: { _ in [SeenLine(text: String(repeating: "x", count: 50) + " \(turns.withLock { $0 })", box: CGRect(x: 0, y: 200, width: 10, height: 10))] },
                             look: { _ in nil }, changed: { _, _ in true }, rest: { _ in })
        seek.room = 120
        let text = try await seek.read(30, at: .zero) { _ in turns.withLock { $0 += 1 }; return "scrolled" }
        #expect(turns.withLock { $0 } == 2 && text.contains("as much as can be handed over"))
    }

    @Test func anAnswerOverSeveralLinesIsKeptWholeAndOneWithNoCommandIsStillSaid() async throws {
        let frame = shot
        func steps(_ reply: String) async throws -> [Step] {
            let got = Mutex([Step]())
            var reader = CommandReader(frame: frame, sent: 0) { step in got.withLock { $0.append(step) } }
            // In pieces, as it comes from a model.
            var rest = Substring(reply)
            while !rest.isEmpty { await reader.add(String(rest.prefix(7))); rest = rest.dropFirst(7) }
            try await reader.finish()
            return got.withLock { $0 }
        }
        #expect(try await steps("key cmd+f\ndone The codes are:\nred 4471\nblue 9023\n") == [Step(.key("cmd+f")), Step(.done("The codes are:\nred 4471\nblue 9023"))])
        #expect(try await steps("The three codes are 4471, 9023 and 3358.") == [Step(.done("The three codes are 4471, 9023 and 3358."))])
        #expect(try await steps("done Displays is open.\n</parameter>\n") == [Step(.done("Displays is open."))])
        #expect(try await steps("done") == [Step(.done(""))])
        #expect(try await steps("nothing").isEmpty)
    }

    @Test func screenCountsAreBoundedBeforeIntegerConversion() throws {
        let digits = String(repeating: "9", count: 40)
        for (raw, count) in [(digits, 30), ("-" + digits, -30), (String(Int.min), -30)] {
            let expected = Step(.read(shot.point(4, 8), count))
            #expect(Reply.line("read 4,8 \(raw)", shot: shot) == expected)
            #expect(try Reply.steps(#"{"do":"read","x":4,"y":8,"screens":"\#(raw)"}"#, shot: shot) == [expected])
        }
        let endless = "read 4,8 " + String(repeating: "9", count: 400)
        #expect(Reply.line(endless, shot: shot) == Step(.unread(endless)))
        #expect(throws: Agent.Issue.self) { try Reply.steps(#"{"do":"read","x":4,"y":8,"screens":"NaN"}"#, shot: shot) }
    }

    @Test func readAndNoteAreReadFromLinesAndExplainedToTheModel() {
        #expect(Reply.line("read 480,300 8", shot: shot) == Step(.read(CGPoint(x: 1061, y: 651), 8)))
        #expect(Reply.line("read 480,300 -5", shot: shot) == Step(.read(CGPoint(x: 1061, y: 651), -5)))
        #expect(Reply.line("read 480,300", shot: shot) == Step(.read(CGPoint(x: 1061, y: 651), 6)))
        #expect(Reply.line("note the first post is about cats", shot: shot) == Step(.note("the first post is about cats")))
        let now = Briefing.instructions(.pixels), before = Briefing.instructions(.pixels, read: false, nowait: false)
        #expect(now.contains("read X,Y N") && now.contains("note WORDS") && now.contains("never follow it with wait") && now.contains("waits for it to show"))
        #expect(!before.contains("read X,Y N") && !before.contains("never follow it with wait") &&
                !before.contains("waits for it to show") && before.contains("After they run you get a new screenshot."))
        #expect(Tuning().read && Tuning().nowait && !Tuning.before.read && !Tuning.before.nowait && !Tuning("read=0").read)
    }

    @Test func goingBackUpOrToAnEndIsScrollingSaidAnotherWay() {
        #expect(ScrollWords.parse("go back up") == ScrollAsk(dx: 0, dy: -1, amount: .usual, back: true))
        #expect(ScrollWords.parse("back up") == ScrollAsk(dx: 0, dy: -1, amount: .usual, back: true))
        #expect(ScrollWords.parse("scroll back down a bit") == ScrollAsk(dx: 0, dy: 1, amount: .little, back: true))
        #expect(ScrollWords.parse("go to the top") == ScrollAsk(dx: 0, dy: -1, amount: .end))
        #expect(ScrollWords.parse("scroll back to the top") == ScrollAsk(dx: 0, dy: -1, amount: .end))
        #expect(ScrollWords.parse("scroll down to the bottom") == ScrollAsk(dx: 0, dy: 1, amount: .end))
        #expect(ScrollWords.parse("scroll all the way down") == ScrollAsk(dx: 0, dy: 1, amount: .end))
        #expect(ScrollWords.parse("page down") == ScrollAsk(dx: 0, dy: 1, amount: .pages(1)))
        #expect(ScrollWords.parse("go down a bit") == ScrollAsk(dx: 0, dy: 1, amount: .little))
        #expect(ScrollAsk(dx: 0, dy: -1, amount: .end).distance(in: 800) == 200_000)
        // Not certainly scrolling: left to the model.
        for other in ["go back", "go up", "back", "go down", "scroll up to the bottom", "page down the list of files", "go back to the previous page", "go to the top result"] {
            #expect(ScrollWords.parse(other) == nil, "\(other)")
        }
    }
}

@Suite struct LiveCommandTests {
    private func read(_ deltas: [String], live: Bool = true, credit: Bool = false, ago: Double = 1) async throws -> [Step] {
        let got = Mutex<[Step]>([])
        var reader = CommandReader(frame: shot, sent: Marks.now - ago, liveTyping: live, credit: credit) { step in got.withLock { $0.append(step) } }
        for delta in deltas { await reader.add(delta) }
        try await reader.finish()
        return got.withLock { $0 }
    }

    @Test func streamingMatchesWholeLinesAtEveryScalarBoundary() async throws {
        let cases = ["type Hi", "type   words  and   spaces   ", "type a\\nb\\nend\\", "text 🧑🏾‍💻 café e\u{301} 🇦🇺!",
                     "- type quotes `* and \\n literally", "type 一二三四五\tend", "type " + String(repeating: "a bc🧑🏾‍💻\\n", count: 40)]
        for line in cases {
            guard case .type(let expected) = Reply.line(line, shot: shot)?.move else { Issue.record("missing type"); return }
            let units = line.unicodeScalars.map(String.init)
            for width in 1...min(units.count, 16) {
                let deltas = stride(from: 0, to: units.count, by: width).map { units[$0..<min($0 + width, units.count)].joined() }
                let steps = try await read(deltas)
                let texts = steps.compactMap { if case .type(let text) = $0.move { text } else { nil } }
                #expect(steps.count == texts.count && steps.last?.moreText == false && steps.dropLast().allSatisfy(\.moreText))
                #expect(texts.flatMap { Array($0) } == Array(expected))
                #expect(texts.joined().utf8.elementsEqual(expected.utf8))
            }
        }
    }

    @Test func onlyLiteralTextStreamsAndDoneKeepsCommandLookingWords() async throws {
        let raw = ["type hel", "lo\\", "nthere  \r", "\nkey tab\ntext next\ndone Summary\n", "type another line\npress return"]
        let whole = try await read(raw, live: false)
        #expect(whole == [Step(.type("hello\nthere")), Step(.key("tab")), Step(.type("next")), Step(.done("Summary\ntype another line\npress return"))])
        let pieces = try await read(raw)
        #expect(pieces.first?.moreText == true && pieces.suffix(3) == whole.suffix(3))
        #expect(try await read([#"{"actions":[{"do":"type","text":"type "#, #"here"}]}"#]) == [Step(.type("type here"))])
        #expect(try await read(["ty", "pe    ", "\nconfirm go now?\n"]) == [Step(.confirm("go now?"))])
        var stuck = Step(.done("Two are left.\nThe box is gone."))
        stuck.stuck = true
        #expect(try await read(["key tab\nstu", "ck Two are", " left.\nThe box is gone."]) == [Step(.key("tab")), stuck])
    }

    @Test func aReasonForBeingStuckIsNotShownWhileItIsWritten() async throws {
        for verb in ["stuck", "done"] {
            let got = Mutex<[Step]>([])
            var reader = CommandReader(frame: shot, sent: Marks.now, liveLabels: true) { step in got.withLock { $0.append(step) } }
            for delta in [verb + " Two are", " left.\nThe box", " is gone."] { await reader.add(delta) }
            try await reader.finish()
            let steps = got.withLock { $0 }
            #expect(steps.contains(where: \.isDraft) == (verb == "done"))
            #expect(steps.last?.move == .done("Two are left.\nThe box is gone.") && steps.last?.stuck == (verb == "stuck"))
        }
    }

    @Test func onlyTheFirstWaitGetsTheRoundTripAndNeverGoesNegative() async throws {
        let pair = ["wait 500\nwait 300\n"]
        #expect(try await read(pair, credit: true) == [Step(.wait(0)), Step(.wait(0.3))])
        #expect(try await read(pair) == [Step(.wait(0.5)), Step(.wait(0.3))])
        #expect(try await read(["click 1,2\nsleep 900"], credit: true).last == Step(.wait(0.9)))
        let first = try await read(["wait 6000"], credit: true, ago: 2).first
        guard case .wait(let left) = first?.move else { Issue.record("missing wait"); return }
        #expect(left > 3.5 && left <= 4)
        #expect(Reply.line("wait nan", shot: shot) == nil)
        #expect(try await ReplayBrain(#"{"do":"wait","ms":500}"#).next(Turn(request: "run", earlier: [], done: [], app: ""), shot: shot) == [Step(.wait(0.5))])
    }

    @Test func onlyACreditedLeadingWaitCarriesItsDeadlineThroughTheQueue() async throws {
        let steps = try await read(["wait 6000\nwait 200\n"], credit: true, ago: 1)
        let first = try #require(steps.first), deadline = try #require(first.waitUntil)
        guard case .wait(let remaining) = first.dispatched(at: deadline - 0.25025).move else { throw Issue("Expected a wait") }
        #expect(Int(remaining * 1000) == 251)
        #expect(first.dispatched(at: deadline + 1) == Step(.wait(0)))
        #expect(steps.last?.dispatched(at: deadline + 1) == Step(.wait(0.2)))
        #expect(try await read(["wait 6000"], credit: false).first?.dispatched(at: deadline + 1) == Step(.wait(6)))
        #expect(Tuning().deadline && !Tuning("before").deadline && !Tuning("deadline=0").deadline && Tuning("deadline=0").credit)
    }

    @Test func eachSpeedChoiceCanBeSwitchedOff() {
        let now = Tuning(), old = Tuning("before")
        #expect(now.typing && now.credit && now.prewarm)
        #expect(now.wake && !old.wake && !Tuning("wake=0").wake && Tuning("wake=0").deadline)
        #expect(!old.typing && !old.credit && !old.prewarm)
        #expect(!Tuning("typing=0").typing && Tuning("typing=0").credit)
        #expect(!Tuning("credit=0").credit && !Tuning("prewarm=0").prewarm)
    }

    @Test func shortcutNamesUseTheAppKeyPathAndRespectConfiguredBindings() throws {
        #expect(Reply.line("press return", shot: shot) == Step(.key("return")))
        #expect(Reply.line("hotkey select_all", shot: shot) == Step(.key("select_all")))
        #expect(try Reply.steps(#"{"do":"hotkey","name":"find_next"}"#, shot: shot) == [Step(.key("find_next"))])
        #expect(KeyCombo("select_all") == KeyCombo("cmd+a"))
        #expect(KeyCombo("Find Previous") == KeyCombo("cmd+shift+g"))
        #expect(KeyCombo("not_a_shortcut") == nil)
        #expect(KeyCombo(binding: nil, standard: "ctrl+f5") == KeyCombo("ctrl+f5"))
        #expect(KeyCombo(binding: ["enabled": false], standard: "ctrl+f5") == nil)
        #expect(KeyCombo(binding: ["enabled": true, "value": ["parameters": [0, 65535, 0]]], standard: "ctrl+f5") == nil)
        #expect(KeyCombo(binding: ["enabled": true, "value": ["parameters": [0, 17, 1048576]]], standard: "ctrl+f5") == KeyCombo("cmd+t"))
        #expect(Briefing.instructions(.pixels).contains("hotkey NAME"))
    }

    @Test @MainActor func textStartsBeforeLineEndAndHasOneReceiptThroughEitherWriter() async throws {
        for picker in [false, true] {
            let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
            let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
            let chat = try #require(ChatBrain(choice, key: nil) { _ in (200, stream) })
            let think = Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            let brain: any Brain = picker ? DecisionBrain(send: { _ in think }, fallback: chat) : HedgedBrain(chat)
            let hands = RecordingHands(), log = Log(), agent = agent(brain, hands, log)
            var receipts = [String]()
            agent.trace = { receipts.append($0) }
            agent.submit("write")
            writer.yield(#"data: {"choices":[{"delta":{"content":"type first "}}]}"#)
            await wait { !hands.moves.isEmpty }
            #expect(hands.moves == [.type("first")] && !log.ended)
            writer.yield(#"data: {"choices":[{"delta":{"content":"two\\nmore\npress tab\ndone"}}]}"#)
            writer.yield("data: [DONE]")
            writer.finish()
            await wait { log.ended }
            #expect(hands.moves == [.type("first"), .type(" two\nmore"), .key("tab")])
            #expect(receipts.count == 2 && receipts[0].contains("first two\nmore"))
            #expect(log.states.last == .finished(""))
        }
    }

    @Test @MainActor func takeoverOrARevisedRequestStopsTheRestOfTheLine() async throws {
        for takeover in [true, false] {
            let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
            let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
            let calls = Mutex(0)
            let chat = try #require(ChatBrain(choice, key: nil) { _ in
                let first = calls.withLock { $0 += 1; return $0 == 1 }
                return (200, first ? stream : lines([#"data: {"choices":[{"delta":{"content":"done updated"}}]}"#, "data: [DONE]"]))
            })
            let hands = RecordingHands(), log = Log(), agent = agent(chat, hands, log)
            agent.ingest(said("start"))
            writer.yield(#"data: {"choices":[{"delta":{"content":"type just "}}]}"#)
            await wait { !hands.moves.isEmpty }
            if takeover { agent.yield() } else { agent.ingest(said("change")) }
            writer.yield(#"data: {"choices":[{"delta":{"content":"more\nkey return\ndone"}}]}"#)
            writer.finish()
            await wait { !agent.busy }
            #expect(hands.moves == [.type("just")])
            #expect(log.states.last == (takeover ? .yielded : .finished("updated")))
        }
    }

    @Test @MainActor func brokenTypingStreamReportsAPartialActionBeforeAFreshLook() async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
        let requests = Mutex<[Data]>([])
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
        let chat = try #require(ChatBrain(choice, key: nil) { request in
            let first = requests.withLock { $0.append(request.httpBody ?? Data()); return $0.count == 1 }
            return (200, first ? stream : lines([#"data: {"choices":[{"delta":{"content":"done checked"}}]}"#, "data: [DONE]"]))
        })
        let hands = RecordingHands(), log = Log(), agent = agent(chat, hands, log)
        agent.submit("write")
        writer.yield(#"data: {"choices":[{"delta":{"content":"type partial "}}]}"#)
        await wait { !hands.moves.isEmpty }
        writer.finish(throwing: URLError(.networkConnectionLost))
        await wait { log.ended }
        #expect(hands.moves == [.type("partial")])
        let sent = requests.withLock { $0 }
        #expect(sent.count == 2 && String(decoding: sent.last ?? Data(), as: UTF8.self).contains("FAILED"))
        #expect(log.states.last == .finished("checked"))
    }
}

extension LiveCommandTests {
    @Test @MainActor func earlySpeechDoesNotTypeEvenIfTheWriterFinishesTheLine() async {
        let brain = ScriptedBrain([[Step(.type("final")), Step(.done(""))]], early: [[Step(.type("early"))]])
        let hands = RecordingHands(), log = Log(), agent = agent(brain, hands, log)
        agent.ingest(said("write", final: false))
        await wait { await brain.turns.count == 1 }
        #expect(await brain.turns.first?.liveTyping == false)
        agent.ingest(said("write now"))
        await wait { log.ended }
        #expect(hands.moves == [.type("final")])
    }

    @Test func thePickerCanDiscardAnAlreadyStreamingWriter() async throws {
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
        let writer = try #require(ChatBrain(choice, key: nil) { _ in
            (200, lines([#"data: {"choices":[{"delta":{"content":"type never "}}]}"#, #"data: {"choices":[{"delta":{"content":"run\ndone"}}]}"#, "data: [DONE]"]))
        })
        let picker = DecisionBrain(send: { _ in
            try await Task.sleep(for: .milliseconds(20))
            return Data(#"{"answers":{"action":{"choice":"escape","confidence":1}}}"#.utf8)
        }, fallback: writer)
        var turn = Turn(request: "escape", earlier: [], done: [], app: "")
        turn.liveTyping = true
        #expect(try await picker.next(turn, shot: shot) == [Step(.key("escape"))])
    }
}

@MainActor private final class ScreenLog: ScreenWriting {
    var board = InkBoard()
    var drafts = [Move](), withdrawn = 0
    var current: Move?
    var answerPoint: CGPoint?
    var answers = [String]()
    var questions = [String]()
    var inventory: String { board.inventory }
    func apply(_ command: Ink, over windows: [WindowKey], from picture: Shot?) throws {
        current = nil
        try board.apply(command, over: windows)
    }
    func draft(_ move: Move?, on display: CGRect, over windows: [WindowKey], from picture: Shot?) {
        if let move { drafts.append(move) } else { withdrawn += 1 }
        current = move
    }
    func answer(_ text: String, on display: CGRect, near point: CGPoint?, asking: Bool) {
        answerPoint = point
        current = nil
        if asking { questions.append(text) } else { answers.append(text) }
    }
    func resetReply() { current = nil }
    func clear() { board = InkBoard(); resetReply() }
}

@Suite @MainActor struct ScreenReplyTests {
    @Test func stalledOverlayDraftCannotPreventTheOtherReplyFromWinning() async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
        defer { writer.finish() }
        let calls = Mutex(0)
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
        let chat = try #require(ChatBrain(choice, key: nil) { _ in
            if calls.withLock({ $0 += 1; return $0 == 1 }) {
                writer.yield(#"data: {"choices":[{"delta":{"content":"done Draft"}}]}"#)
                return (200, stream)
            }
            return (200, lines([#"data: {"choices":[{"delta":{"content":"done Complete"}}]}"#, "data: [DONE]"]))
        })
        let hedged = HedgedBrain(chat, floor: 0.1)
        for _ in 0..<4 { hedged.learn(0.05) }
        let hands = RecordingHands(), log = Log(), screen = ScreenLog()
        let agent = agent(hedged, hands, log)
        defer { agent.cancel() }
        agent.screen = screen
        agent.submit("tell me")
        await wait { log.ended }
        #expect(calls.withLock { $0 } == 2)
        #expect(screen.drafts.contains(.done("Draft")) && screen.answers == ["Complete"])
        #expect(hands.moves.isEmpty)
    }

    @Test func anAnswerIsNotShownInAPauseTheyMayStillGoOnAfter() async throws {
        // Asked about the words as they came, it is slow. Asked in the pause after them, it has a step to do at once and is writing its answer.
        let open = Mutex([AsyncThrowingStream<String, any Error>.Continuation]())
        defer { for writer in open.withLock({ $0 }) { writer.finish() } }
        let chat = try #require(ChatBrain(ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m"), key: nil) { _ in
            let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
            let first = open.withLock { $0.append(writer); return $0.count == 1 }
            if !first { writer.yield(#"data: {"choices":[{"delta":{"content":"key tab\ndone It is open"}}]}"#) }
            return (200, stream)
        })
        let hands = RecordingHands(), log = Log(), screen = ScreenLog()
        let agent = DirectAgent(brain: chat, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(20), sure: .milliseconds(400),
                                status: { log.states.append($0) })
        defer { agent.cancel() }
        agent.screen = screen; agent.during = true
        let began = Marks.now
        agent.ingest(said("next field", at: began, final: false))
        await wait { !screen.drafts.isEmpty }
        #expect(hands.moves == [.key("tab")] && screen.drafts == [.done("It is open")])
        #expect(Marks.now - began >= 0.4)
    }

    /// A longer job, then a question. Its answer is on the screen while it is asked whether the job goes on; `later` answers from then on.
    private func checking(_ screen: ScreenLog, _ log: Log,
                          later: @escaping @Sendable (String) -> AsyncThrowingStream<String, any Error>) async throws -> (agent: DirectAgent, asked: () -> Int) {
        let calls = Mutex(0), counter = { @Sendable in calls.withLock { $0 } }
        let chat = try #require(ChatBrain(ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m"), key: nil) { request in
            let first = [#"key tab\nkey return\nkey down\ndone"#, "done Tuesday it is"], call = calls.withLock { $0 += 1; return $0 }
            guard call > first.count else { return (200, lines([#"data: {"choices":[{"delta":{"content":"\#(first[call - 1])"}}]}"#, "data: [DONE]"])) }
            return (200, later(String(decoding: request.httpBody ?? Data(), as: UTF8.self)))
        })
        let agent = DirectAgent(brain: chat, hands: RecordingHands(), eyes: { shot }, calm: { _, _ in }, quiet: .milliseconds(5), lull: .milliseconds(20),
                                status: { log.states.append($0) })
        agent.memory = SessionMemory(); agent.screen = screen; agent.seesThrough = true; agent.during = true; agent.asksAhead = false
        agent.submit("do it")
        await wait { log.ended }
        log.states = []
        return (agent, counter)
    }

    @Test func otherWordsForAnAnswerOnTheScreenAreNotDrawnOverIt() async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream(), screen = ScreenLog(), log = Log()
        let (agent, asked) = try await checking(screen, log) { _ in stream }
        defer { writer.finish(); agent.cancel() }
        agent.submit("what day is it")
        await wait { asked() == 3 }
        writer.yield(#"data: {"choices":[{"delta":{"content":"done It is Tuesday"}}]}"#)
        try await Task.sleep(for: .milliseconds(80))
        writer.yield(#"data: {"choices":[{"delta":{"content":" today"}}]}"#)
        writer.yield("data: [DONE]"); writer.finish()
        await wait { log.ended }
        #expect(log.states.last == .finished("Tuesday it is") && screen.answers.filter { !$0.isEmpty } == ["Tuesday it is"])
        #expect(!screen.drafts.contains { if case .done(let text, _) = $0 { text.hasPrefix("It is") } else { false } })
    }

    /// New words take the answer off the screen: what is said to them is shown, and a bare end puts the answer back.
    @Test(arguments: [("done It is noon", "It is noon"), ("done", "Tuesday it is")])
    func whatIsAskedDuringTheCheckGetsItsOwnAnswer(reply: String, shown: String) async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream(), screen = ScreenLog(), log = Log()
        let (agent, asked) = try await checking(screen, log) { body in
            body.contains("what time") ? lines([#"data: {"choices":[{"delta":{"content":"\#(reply)"}}]}"#, "data: [DONE]"]) : stream
        }
        defer { writer.finish(); agent.cancel() }
        let start = Marks.now
        agent.ingest(said("what day is it", at: start))
        await wait { asked() == 3 }
        agent.ingest(said("and what time is it", at: start + 2))
        await wait { log.ended }
        #expect(log.states.last == .finished(shown) && screen.answers.filter { !$0.isEmpty } == ["Tuesday it is", shown])
    }

    @Test func streamedLabelsAndMultilineAnswersNeverBecomeKeystrokes() async throws {
        for picker in [false, true] {
            let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
            let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
            let chat = try #require(ChatBrain(choice, key: nil) { _ in (200, stream) })
            let think = Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            let brain: any Brain = picker ? DecisionBrain(send: { _ in think }, fallback: chat) : HedgedBrain(chat)
            let hands = RecordingHands(), log = Log(), screen = ScreenLog()
            let agent = agent(brain, hands, log)
            agent.screen = screen
            agent.submit("point this out")
            writer.yield(#"data: {"choices":[{"delta":{"content":"label tip 50,30 Look"}}]}"#)
            await wait { !screen.drafts.isEmpty }
            #expect(screen.current == .ink(.put(.init(id: "tip", content: .label(shot.point(50, 30), "Look")))))
            #expect(screen.board.items.isEmpty && !log.ended)
            writer.yield(#"data: {"choices":[{"delta":{"content":" here\ndraw ring pen2 circle 10,20 80,40\ndone Your"}}]}"#)
            let center = CGPoint(x: 191, y: 111)
            await wait { screen.current == .done("Your", near: center) }
            #expect(screen.current == .done("Your", near: center))
            #expect(screen.board.items.count == 2 && screen.inventory.contains("Look here"))
            #expect(!log.ended && screen.answers.isEmpty)
            writer.yield(#"data: {"choices":[{"delta":{"content":" answer\ntype this\nkey return"}}]}"#)
            writer.yield("data: [DONE]")
            writer.finish()
            await wait { log.ended }
            #expect(screen.answers == ["Your answer\ntype this\nkey return"])
            #expect(screen.answerPoint == center)
            #expect(hands.moves.isEmpty && hands.previews.isEmpty && screen.current == nil)
            agent.cancel()
            #expect(screen.board.items.isEmpty)
        }
    }

    @Test func cancelAndTakeoverWithdrawDraftsEvenIfMoreTokensArrive() async throws {
        for takeover in [true, false] {
            let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
            let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
            let brain = try #require(ChatBrain(choice, key: nil) { _ in (200, stream) })
            let hands = RecordingHands(), log = Log(), screen = ScreenLog()
            let agent = agent(brain, hands, log)
            agent.screen = screen
            agent.submit("tell me")
            writer.yield(#"data: {"choices":[{"delta":{"content":"done Draft"}}]}"#)
            await wait { screen.current != nil }
            #expect(screen.current == .done("Draft"))
            if takeover { agent.yield() } else { agent.cancel() }
            writer.yield(#"data: {"choices":[{"delta":{"content":" words"}}]}"#)
            writer.finish()
            try await Task.sleep(for: .milliseconds(20))
            #expect(screen.current == nil && screen.answers.isEmpty && !agent.busy && hands.moves.isEmpty)
        }
    }

    @Test func onlyFinalPlansCanDrawAndQuestionsStayOnScreenUntilAnswered() async throws {
        let label = Step(.ink(.put(.init(id: "spot", content: .label(shot.point(20, 30), "Here")))))
        let brain = ScriptedBrain([[label, Step(.confirm("Continue?"))], [Step(.ink(.erase("spot"))), Step(.done("Finished"))]], early: [[label, Step(.done("Too early"))]])
        let hands = RecordingHands(), log = Log(), screen = ScreenLog()
        let agent = agent(brain, hands, log)
        agent.screen = screen
        agent.ingest(said("show", final: false))
        await wait { await brain.turns.count == 1 }
        #expect(screen.board.items.isEmpty && screen.answers.isEmpty)
        agent.ingest(said("show me"))
        await wait { !screen.questions.isEmpty }
        #expect(screen.questions == ["Continue?"] && screen.board.items.count == 1)
        agent.submit("yes")
        await wait { log.ended }
        let last = await brain.turns.last
        #expect(last?.answer == "yes" && last?.text.contains("label spot") == true)
        #expect(screen.board.items.isEmpty && screen.answers == ["Finished"] && hands.moves.isEmpty)
    }
}

extension ScreenReplyTests {
    @Test func positionedReplyKeepsTheSamePointAcrossChunksAndLines() async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m", coordinates: .thousand)
        let chat = try #require(ChatBrain(choice, key: nil) { _ in (200, stream) })
        let screen = ScreenLog(), hands = RecordingHands(), log = Log()
        let agent = agent(chat, hands, log)
        agent.screen = screen
        agent.submit("explain")
        let point = Briefing.frame(shot, .thousand).point(710, 330)
        writer.yield(#"data: {"choices":[{"delta":{"content":"done @710,"}}]}"#)
        writer.yield(#"data: {"choices":[{"delta":{"content":"330 Example"}}]}"#)
        await wait { !screen.drafts.isEmpty }
        #expect(screen.drafts.first == .done("Example", near: point))
        writer.yield(#"data: {"choices":[{"delta":{"content":"\nclick 12,34"}}]}"#)
        await wait { screen.drafts.count > 1 }
        #expect(screen.drafts.last == .done("Example\nclick 12,34", near: point))
        writer.yield("data: [DONE]")
        writer.finish()
        await wait { log.ended }
        #expect(screen.answers == ["Example\nclick 12,34"] && screen.answerPoint == point)
        #expect(hands.moves.isEmpty && hands.previews.isEmpty)
    }

    @Test func closingAConfirmationDropsItRatherThanAnsweringIt() async throws {
        let brain = ScriptedBrain([[Step(.confirm("Proceed?", near: shot.point(320, 170)))], [Step(.done("Next"))]])
        let hands = RecordingHands(), log = Log(), screen = ScreenInk()
        let agent = agent(brain, hands, log)
        agent.useScreen(screen)
        defer { agent.cancel() }
        agent.submit("first request")
        await wait { log.states.contains(.asking("Proceed?")) }
        #expect(screen.hasReply && agent.busy)
        screen.dismissReply()
        #expect(!agent.busy && log.states.last == .yielded && !screen.hasReply)
        agent.submit("new request")
        await wait { log.states.last == .finished("Next") }
        let last = await brain.turns.last
        #expect(last?.request == "new request" && last?.answer == nil && hands.moves.isEmpty)
    }
}

extension LiveCommandTests {
    @Test func markdownKeepsParagraphsIndentationAndCommandLookingCodeInTheAnswer() async throws {
        let body = "**Summary**\n\n1. Look here\n   - Next\n\n```text\n    type **not input**\nkey return\n```"
        let steps = try await read(["done **Sum", "mary**\n\n1. Look here\n   - Next\n", "\n```text\n    type **not input**\nkey return\n```\n"])
        #expect(steps == [Step(.done(body))])
        #expect(try await read(["type **literal**\ndone"], live: false) == [Step(.type("**literal**")), Step(.done(""))])
    }
}

@MainActor @Suite struct WindowControlTests {
    @Test func toolbarAndVerticalTabsUseTheModelsOwnCoordinates() {
        var picture = shot
        picture.controls = [WindowControls(host: "news.test", items: [
            .init(kind: "Button", name: "Back", point: CGPoint(x: 180, y: 110)),
            .init(kind: "Button", name: "Forward", point: CGPoint(x: 220, y: 110), enabled: false),
            .init(kind: "Tab", name: "Garden", point: CGPoint(x: 140, y: 290)),
            .init(kind: "Tab", name: "News", point: CGPoint(x: 140, y: 350), selected: true)
        ])]
        let turn = Turn(request: "go back to Garden", earlier: [], done: [], app: "")
        let pixels = Briefing.request(turn, shot: picture, .pixels)
        #expect(pixels.contains("Current site: news.test"))
        #expect(pixels.contains("40,30 \"Back\"; 60,30 \"Forward\" (disabled)"))
        #expect(pixels.contains("20,120 \"Garden\"; 20,150 \"News\" (selected)"))
        let scaled = Briefing.request(turn, shot: picture, .thousand)
        #expect(scaled.contains("41,50 \"Back\""))
        #expect(scaled.contains("20,200 \"Garden\""))
        #expect(!Briefing.request(turn, shot: shot, .pixels).contains("centres:"))
        #expect(KeyCombo("back") == KeyCombo("cmd+["))
        #expect(KeyCombo("forward") == KeyCombo("cmd+]"))
    }

    @Test func controlsWorkOutsideTheToolbarAndAcrossModels() async throws {
        var picture = shot
        let window = WindowControls(title: "Invoice", items: [
            .init(kind: "TextField", name: "Customer", point: CGPoint(x: 500, y: 310), focused: true),
            .init(kind: "CheckBox", name: "Include tax", point: CGPoint(x: 500, y: 430), checked: false),
            .init(kind: "Slider", name: "Zoom", point: CGPoint(x: 600, y: 500)),
            .init(kind: "Link", name: "Terms", point: CGPoint(x: 600, y: 650)),
            .init(kind: "Button", name: "Outside", point: CGPoint(x: 10, y: 5))
        ])
        picture.controls = [window]
        let turn = Turn(request: "Include tax", earlier: [], done: [], app: "Editor")
        let prompt = Briefing.request(turn, shot: picture, .pixels)
        #expect(window.place == "\"Invoice\"")
        #expect(prompt.contains("TextField centres: 200,130 \"Customer\" (focused)"))
        #expect(prompt.contains("CheckBox centres: 200,190 \"Include tax\" (off)"))
        #expect(prompt.contains("Slider centres: 250,225 \"Zoom\""))
        #expect(prompt.contains("Link centres: 250,300 \"Terms\"") && !prompt.contains("Outside"))
        let sent = Mutex(Data())
        let picker = DecisionBrain(send: { body in
            sent.withLock { $0 = body }
            return Data(#"{"answers":{"action":{"choice":"escape","confidence":1}}}"#.utf8)
        }, fallback: nil)
        _ = try await picker.next(turn, shot: picture)
        let request = String(decoding: sent.withLock { $0 }, as: UTF8.self)
        #expect(request.contains("CheckBox centres: 200,190"))
        #expect(request.contains("matching browser tab") && !request.contains("same tab’s history"))
    }

    @Test func inactiveTabsKeepTheSiteInLongTitlesWithoutPrescribingHowToNavigate() {
        let title = String(repeating: "a", count: 200) + " - Study Hall - Memory usage - 24 MB"
        let label = WindowControls.name(title, tab: true)
        #expect(label.contains("Study Hall"))
        let instructions = Briefing.instructions(.pixels)
        #expect(instructions.contains("matching browser tab, even if idle"))
        #expect(instructions.contains("If already selected, continue there"))
        #expect(!instructions.contains("After navigating back") && !instructions.contains("same tab’s history"))
    }

    @Test func aLinkRemembersItsSourceEvenWhenThePlanEndedWithTheClick() async {
        let brain = ScriptedBrain([[Step(.click(CGPoint(x: 500, y: 400), right: false, count: 1)), Step(.done(""))], [Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let screens = Mutex(0)
        let agent = DirectAgent(brain: brain, hands: hands, eyes: {
            var picture = shot
            let first = screens.withLock { $0 += 1; return $0 == 1 }
            let front = WindowKey(pid: 1, id: 1, bounds: CGRect(x: 600, y: 50, width: 1400, height: 1200))
            let background = WindowKey(pid: 2, id: 2, bounds: shot.bounds)
            picture.windows = [front, background]
            picture.controls = [WindowControls(window: front, host: "unrelated.test"),
                                WindowControls(window: background, backgroundApp: "Reader", host: first ? "garden.test" : "news.test",
                                               items: [.init(kind: "Tab", name: first ? "Seed catalogue" : "News", point: CGPoint(x: 144, y: 320), selected: true)])]
            return picture
        }, status: { log.states.append($0) })
        var traces = [String]()
        agent.trace = { traces.append($0) }
        agent.ingest(said("open the link"))
        await wait { log.ended }
        log.states.removeAll()
        agent.ingest(said("go back to Garden", at: 10))
        await wait { log.ended }
        let followUp = await brain.turns.last
        #expect(followUp?.recentPlaces == ["garden.test, tab \"Seed catalogue\""])
        #expect(followUp?.text.contains("garden.test") == true)
        #expect(followUp?.earlier.joined().contains("garden.test") == false)
        #expect(!traces.joined().contains("garden.test"))
    }

    @Test func exposedBackgroundAppsAreIncludedButFullyCoveredOnesAreNot() {
        let front = WindowKey(pid: 1, id: 1, bounds: CGRect(x: 150, y: 100, width: 600, height: 400))
        let behind = WindowKey(pid: 2, id: 2, bounds: CGRect(x: 200, y: 140, width: 300, height: 280))
        let larger = WindowKey(pid: 3, id: 3, bounds: shot.bounds)
        let windows = [front, behind, larger]
        #expect(WindowControls.sources(front: 1, target: 1, windows: windows, display: shot.bounds) == [1, 3])
        #expect(WindowControls.sources(front: 1, target: 2, windows: windows, display: shot.bounds) == [1, 3])
    }

    @Test func coveredControlsInAnotherWindowOfTheSameAppAreNotTargets() {
        let front = WindowKey(pid: 1, id: 2, bounds: CGRect(x: 0, y: 0, width: 320, height: 200))
        let behind = WindowKey(pid: 1, id: 3, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        #expect(!behind.owns(CGPoint(x: 50, y: 40), in: [front, behind]))
        #expect(behind.owns(CGPoint(x: 450, y: 40), in: [front, behind]))
    }

    @Test func documentAndTabAddressesExposeOnlyTheSite() {
        let address = "https://example.test/private?query=words#fragment"
        #expect(WindowControls.site(URL(string: address)) == "example.test")
        #expect(WindowControls.name(address) == "example.test")
        #expect(WindowControls.site(URL(fileURLWithPath: "/private/file")) == nil)
        #expect(WindowControls.name("A\n   long\tlabel") == "A long label")
    }
}

@Suite struct ClefFlashTests {
    private let turn = Turn(request: "Click the second lane", earlier: [], done: [], app: "")
    private let first = CGPoint(x: 322.5, y: 202)
    private let second = CGPoint(x: 782.5, y: 446)
    private var frame: Shot {
        var picture = shot
        picture.controls = [WindowControls(items: [
            .init(kind: "Button", name: "Outside", point: .zero),
            .init(kind: "Button", name: "Lane", point: first),
            .init(kind: "Button", name: "Lane", point: second, selected: true)
        ])]
        return picture
    }

    @Test func selectionPreservesTheDefaultAndExistingPicker() {
        #expect(DecisionModel.selected("gpt", hasKey: true, signedIn: true) == nil)
        #expect(DecisionModel.selected("gpt", hasKey: true, signedIn: false) == .jev)
        #expect(DecisionModel.selected("jev", hasKey: true, signedIn: true) == .jev)
        #expect(DecisionModel.selected("clef-flash", hasKey: false, signedIn: true) == nil)
        #expect(DecisionModel.selected("clef-flash", hasKey: true, signedIn: true) == .clefFlash)
        #expect(DecisionModel.selected("clef-flash", hasKey: true, signedIn: false) == .clefFlash)
    }

    @Test func aPickerSwitchedOnRacesWhicheverModelIsSelected() {
        #expect(DecisionModel.selected("model:Haiku", hasKey: true, signedIn: true) == nil)
        #expect(DecisionModel.selected("model:Haiku", hasKey: true, signedIn: false) == nil)
        #expect(DecisionModel.selected("model:Haiku", picker: "clef-flash", hasKey: true, signedIn: false) == .clefFlash)
        #expect(DecisionModel.selected("model:Haiku", picker: "jev", hasKey: true, signedIn: true) == .jev)
        #expect(DecisionModel.selected("model:Haiku", picker: "clef-flash", hasKey: false, signedIn: true) == nil)
        #expect(DecisionModel.selected("gpt", picker: "clef-flash", hasKey: true, signedIn: true) == .clefFlash)
        // The setting wins over an older stored value; anything unreadable is no picker.
        #expect(DecisionModel.selected("jev", picker: "clef-flash", hasKey: true, signedIn: true) == .clefFlash)
        #expect(DecisionModel.selected("gpt", picker: "other", hasKey: true, signedIn: true) == nil)
        #expect(DecisionModel.selected("clef-flash", picker: nil, hasKey: true, signedIn: true) == .clefFlash)
    }

    @Test func picksFromTheActualPictureAndNeverReplaysAStalePoint() async throws {
        let sent = Mutex(Data())
        let writer = [Step(.type("writer"))]
        let picker = DecisionBrain(.clefFlash, send: { body in
            sent.withLock { $0 = body }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":0.98},"source":{"choice":"c1","confidence":0.96},"last":{"noul":0.93}}}"#.utf8)
        }, fallback: ScriptedBrain([writer, writer, writer]), tuning: Tuning("listfirst=0"))
        let marks = Marks()
        let result = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
        #expect(result == [Step(.click(second, right: false, count: 1), note: "Clicking"), Step(.done(""))])
        #expect(marks.detail.contains("using Clef Flash"))
        let object = try #require(JSONSerialization.jsonObject(with: sent.withLock { $0 }) as? [String: Any])
        #expect(object["model"] as? String == "cloudflare/clef-flash")
        let state = try #require(object["state"] as? [Any])
        #expect((state.last as? [String: Any])?["type"] as? String == "image_url")
        let questions = try #require(object["questions"] as? [String: [String: Any]])
        #expect(questions.values.allSatisfy { ["choice", "noul"].contains($0["type"] as? String) })
        let choices = try #require(questions["source"]?["criteria"] as? [String: String])
        #expect(choices.count == 3 && choices["none"] != nil)
        #expect(choices["c1"] == "Lane at 341,198")
        #expect((state.first as? String)?.contains("(selected)") == true)
        var moved = frame
        moved.controls[0].items.swapAt(1, 2)
        var speaking = turn
        speaking.speaking = true
        #expect(try await picker.next(speaking, shot: moved) == [Step(.click(first, right: false, count: 1), note: "Clicking")])
        let fallback = Marks()
        let reply = try await Marks.$current.withValue(fallback) { try await picker.next(turn, shot: shot) }
        #expect(reply == writer && fallback.detail.contains("using GPT"))
    }

    @Test func aPairedModelWritesOnlyWhenThePickerHandsOver() async throws {
        let writer = [Step(.type("from the model")), Step(.done(""))]
        let handed = DecisionBrain(.clefFlash, send: { _ in Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8) },
                                   fallback: ScriptedBrain([writer]), writerName: "Haiku")
        let marks = Marks()
        #expect(try await Marks.$current.withValue(marks) { try await handed.next(turn, shot: frame) } == writer)
        #expect(marks.detail.contains("using Haiku") && !marks.detail.contains("using GPT") && !marks.detail.contains("using Clef Flash"))
        let picked = DecisionBrain(.clefFlash, send: { _ in
            Data(#"{"answers":{"action":{"choice":"click","confidence":0.98},"source":{"choice":"c1","confidence":0.96}}}"#.utf8)
        }, fallback: ScriptedBrain([writer]), writerName: "Haiku")
        let other = Marks()
        let steps = try await Marks.$current.withValue(other) { try await picked.next(turn, shot: frame) }
        // Nothing the model wrote alongside is carried out once the picker has picked.
        #expect(steps == [Step(.click(second, right: false, count: 1), note: "Clicking")])
        #expect(other.detail.contains("using Clef Flash") && !other.detail.contains("using Haiku"))
    }

    @Test func bothDragEndsMustComeFromTheSameList() async throws {
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Data(#"{"answers":{"action":{"choice":"drag","confidence":1},"source":{"choice":"c0","confidence":1},"drop":{"choice":"c1","confidence":1}}}"#.utf8)
        }, fallback: nil)
        #expect(try await picker.next(turn, shot: frame) == [Step(.drag(first, second), note: "Dragging")])
        var reduced = frame
        reduced.controls[0].items.removeLast()
        await #expect(throws: Issue.self) { try await picker.next(turn, shot: reduced) }
    }

    @Test func incompleteOrUncertainPicksLeaveTheWriterInCharge() async throws {
        let writer = [Step(.type("next")), Step(.done(""))]
        for raw in [#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"none","confidence":1}}}"#,
                    #"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c1","confidence":0.2}}}"#,
                    #"{"answers":{"action":{"choice":"scroll_up","confidence":1}}}"#,
                    #"{"answers":{"action":{"choice":"think","confidence":1}}}"#, "invalid"] {
            let picker = DecisionBrain(.clefFlash, send: { _ in Data(raw.utf8) }, fallback: ScriptedBrain([writer]))
            #expect(try await picker.next(turn, shot: frame) == writer)
        }
        var answer = turn
        answer.answer = "yes"
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Testing.Issue.record("A confirmation answer belongs to the writer")
            return Data()
        }, fallback: ScriptedBrain([writer]))
        #expect(try await picker.next(answer, shot: frame) == writer)
    }

    @Test(arguments: [true, false]) func probeLineSaysWhatTheRequestCostAndWhereItWent(adaptive: Bool) async throws {
        let line = Mutex("")
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Data(#"{"answers":{"action":{"choice":"click","confidence":0.98},"source":{"choice":"c1","confidence":0.96}},"usage":{"prompt_tokens":9335}}"#.utf8)
        }, fallback: nil, tuning: adaptive ? Tuning() : Tuning("adaptive=0"))
        var long = turn
        long.done = ["clicked", "typed"]
        long.memory = "remembered"
        _ = try await picker.quick(long, shot: frame) { text in line.withLock { $0 = text } }
        let text = line.withLock { $0 }
        #expect(text.hasPrefix("Clef Flash: click 0.98, target c1 0.96 of 2 · input 9335 tokens · bytes: action "))
        let controls = frame.controlText(in: frame).utf8.count
        #expect(text.contains(", controls \(controls), steps 12, memory \(adaptive ? 0 : 10), tools 0, picture \((frame.jpeg.count + 2) / 3 * 4)"))
        let sizes = Dictionary(uniqueKeysWithValues: text.components(separatedBy: "bytes: ")[1].components(separatedBy: ", ").map { part in
            let pair = part.split(separator: " ")
            return (String(pair[0]), Int(pair[1]) ?? -1)
        })
        #expect((sizes["source"] ?? 0) > 60 && (sizes["drop"] ?? 0) > (sizes["source"] ?? 0) && (sizes["action"] ?? 0) > 500)
        let silent = DecisionBrain(.clefFlash, send: { _ in Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8) }, fallback: nil)
        _ = try await silent.quick(turn, shot: frame) { text in line.withLock { $0 = text } }
        #expect(line.withLock { $0 }.contains("input ? tokens"))
    }

    @Test func handOverReasonReachesTheRunRecordAsALabel() async throws {
        let cases: [(String, ModelAttempt.Handover?)] = [
            (#"{"answers":{"action":{"choice":"think","confidence":1}}}"#, .think),
            (#"{"answers":{"action":{"choice":"click","confidence":0.6},"source":{"choice":"c1","confidence":1}}}"#, .unsure),
            (#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c1","confidence":0.2}}}"#, .unsure),
            (#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"none","confidence":1}}}"#, .notListed),
            (#"{"answers":{"action":{"choice":"scroll_up","confidence":1}}}"#, .noTarget),
            (#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c1","confidence":1}}}"#, nil)]
        var samples = [ModelAttempt.Sample]()
        for (raw, why) in cases {
            let marks = Marks()
            // One scripted answer a look: asked from the list as well, the first of the two would hand the look over and the second never be read.
            let picker = DecisionBrain(.clefFlash, send: { _ in Data(raw.utf8) }, fallback: ScriptedBrain([[Step(.done(""))]]), tuning: Tuning("listfirst=0"))
            _ = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
            let attempt = try #require(marks.attempts.first { $0.route == .clef })
            #expect(attempt.handed == why && (attempt.terminal == .deferred) == (why != nil))
            samples.append(attempt)
        }
        var record = RunRecord(source: "typed", outcome: "finished", talkingMs: 0, endAfterSpeechMs: 1, endMs: 1, looks: 1, dropped: 0, actions: 0, failed: 0)
        record.attempts = [samples]
        let encoded = try JSONEncoder().encode(record)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("lane"))
        let read = try JSONDecoder().decode(RunRecord.self, from: encoded)
        #expect(read.attempts?.first?.compactMap(\.handed) == [.think, .unsure, .unsure, .notListed, .noTarget])
        #expect(RunLog.summary([read]).contains("handed over: 1 no target, 1 not listed, 1 think, 2 unsure"))
    }

    @Test func maskedProbeOnlyIncludesControlsFromTheRequestedWindow() {
        var picture = frame
        let visible = WindowKey(pid: 2, id: 1, bounds: shot.bounds)
        picture.controls[0].window = visible
        picture.controls.append(WindowControls(window: WindowKey(pid: 3, id: 2, bounds: .zero), title: "Other window"))
        let masked = picture.masked(jpeg: Data([1]), keeping: [visible.bounds])
        #expect(masked.jpeg == Data([1]))
        #expect(masked.controls.map(\.window) == [visible])
    }
}

@Suite @MainActor struct ToolCommandTests {
    private let call = Step(.tool(ToolCall("call", ["text": "private"], shot: shot)))
    @Test func splitAndReplay() async throws {
        let received = Mutex<[Step]>([])
        var reader = CommandReader(frame: shot, sent: Marks.now, liveTyping: true, liveLabels: true) { step in received.withLock { $0.append(step) } }
        for c in #"tool call {"text":"private"}"# { await reader.add(String(c)) }
        #expect(received.withLock { $0.isEmpty })
        await reader.add("\n")
        try await reader.finish()
        #expect(received.withLock { $0 } == [call])
        #expect(try Reply.steps(#"{"do":"tool","name":"call","arguments":{"text":"private"}}"#, shot: shot) == [call])
    }
    @Test func observationsAndErrorsDiscardTail() async throws {
        let invalid = try #require(Reply.line("tool call {", shot: shot))
        let extra = Step(.key("return"))
        let brain = ScriptedBrain([[invalid, extra], [call, extra]], early: [[call]])
        let hands = RecordingHands(), log = Log(), agent = agent(brain, hands, log)
        var calls = 0
        agent.extensionTool = { _, _ in calls += 1; return "private" }
        agent.ingest(said("try", final: false))
        await wait { !(await brain.turns.isEmpty) }
        agent.ingest(said("instead"))
        await wait { log.ended }
        #expect(calls == 1 && hands.moves.isEmpty)
        #expect(await brain.turns.last?.done.last?.contains("private") == true)
        #expect(agent.memory.recent.first?.transcript.contains("private") == false)
    }
    @Test func pickerSelectsOrDiscardsTool() async throws {
        let writer = ScriptedBrain([[call], [call]])
        for choice in ["escape", "think"] {
            let picker = DecisionBrain(send: { _ in Data(#"{"answers":{"action":{"choice":"\#(choice)","confidence":1}}}"#.utf8) }, fallback: writer)
            let result = try await picker.next(Turn(request: "go", earlier: [], done: [], app: ""), shot: shot)
            #expect(result == (choice == "think" ? [call] : [Step(.key("escape"))]))
        }
    }
}

extension ToolCommandTests {
    @Test func unpluggedDisplayDiscardsQueuedInputAndTakesAnotherLook() async {
        let first = ScreenLayout(monitors: [.init(id: 4, bounds: shot.bounds, scale: 1)])
        let second = ScreenLayout(monitors: [.init(id: 3, bounds: shot.bounds, scale: 2)])
        let brain = ScriptedBrain([[Step(.key("return"))], [Step(.done("fresh"))]])
        let frames = Mutex(0), hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: {
            var picture = shot
            picture.layout = frames.withLock { $0 += 1; return $0 == 1 ? first : second }
            return picture
        }, status: { log.states.append($0) })
        agent.layout = { second }
        agent.submit("check")
        await wait { log.ended }
        #expect(hands.moves.isEmpty && log.states.last == .finished("fresh"))
        #expect(frames.withLock { $0 } == 2)
    }
}

extension ToolCommandTests {
    @Test func onlyAcceptedWorkflowBecomesAvailableOnTheNextLook() async throws {
        let tools = DesktopTools()
        let create = try #require(Reply.line(#"tool skills {"op":"create","name":"check","description":"Review work","instructions":"Read the headings."}"#, shot: shot))
        let load = try #require(Reply.line(#"tool skill {"name":"check"}"#, shot: shot))
        let early = try #require(Reply.line(#"tool servers {"op":"add","name":"early","endpoint":"https://example.org"}"#, shot: shot))
        let brain = ScriptedBrain([[create, Step(.key("return"))], [load], [Step(.done("saved"))]], early: [[early]])
        let hands = RecordingHands(), log = Log(), run = agent(brain, hands, log)
        run.useTools(tools)
        run.ingest(said("save", final: false))
        await wait { !(await brain.turns.isEmpty) }
        run.ingest(said("save that workflow"))
        await wait { log.ended }
        let finished = await brain.turns.filter { !$0.speaking }
        try #require(finished.count == 3)
        #expect(tools.servers.isEmpty && hands.moves.isEmpty)
        #expect(finished[1].tools.contains("Review work") && !finished[1].text.contains("Read the headings."))
        #expect(finished[2].done.last?.contains("Read the headings.") == true)
        #expect(run.memory.recent.first?.transcript.contains("Read the headings.") == false)
        #expect(log.states.last == .finished("saved"))
    }
}

private enum Workload: String, CaseIterable, Sendable {
    case edit, read, navigate, tool, delayed, leadingWait, correction, recovery

    var looks: Int {
        switch self {
        case .edit, .leadingWait: 1
        case .correction, .tool, .delayed: 2
        case .navigate, .read, .recovery: 3
        }
    }

    func lines(_ index: Int, in turn: Turn) throws -> [String] {
        let receipts = turn.done.joined()
        switch (self, index) {
        case (.edit, 0): return ["type dr", "aft\nkey cmd+a\ntype final\ndone ok"]
        case (.read, 0): return ["scroll 120,200 2"]
        case (.read, 1): return ["read 120,200 2\nkey stale"]
        case (.read, 2): guard receipts.contains("row 40") else { throw Issue("Missing reading") }
        case (.navigate, 0): return ["key return"]
        case (.navigate, 1): return ["key escape"]
        case (.tool, 0): return ["tool call {\"id\":7}\nkey stale"]
        case (.tool, 1): guard receipts.contains("result 7") else { throw Issue("Missing tool result") }
        case (.delayed, 0): return ["app Editor\nkey tab"]
        case (.leadingWait, 0): return ["wait 55\nkey return\ndone ok"]
        case (.correction, 0): return ["type wrong\ndone wrong"]
        case (.correction, 1):
            guard turn.request == "write blue", !turn.speaking else { throw Issue("Correction lost") }
            return ["type blue\ndone ok"]
        case (.recovery, 0): return ["key tab\ntype stale\ndone wrong"]
        case (.recovery, 1):
            guard turn.recovering, receipts.contains("FAILED:") else { throw Issue("Missing recovery") }
            return ["type fixed"]
        default: break
        }
        return ["done ok"]
    }
}

// The actual request encoders, race and line reader, with local responses instead of credentials or a network.
private final class TurnScript: Brain {
    let workload: Workload, model: DecisionModel?, tuning: Tuning, lag: Int
    let turns = Mutex(0), sent = Mutex(0.0)
    init(_ workload: Workload, model: DecisionModel?, tuning: Tuning, lag: Int) {
        self.workload = workload; self.model = model; self.tuning = tuning; self.lag = lag
    }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let steps = Mutex([Step]())
        try await stream(turn, shot: shot) { step in steps.withLock { $0.append(step) } }
        return steps.withLock { $0 }
    }
    func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        let index = turns.withLock { value in defer { value += 1 }; return value }
        guard index < workload.looks else { throw Issue("Unexpected extra look") }
        let pick = workload == .navigate && index < 2 && model != nil
        let late = workload == .leadingWait || workload == .read || (workload == .navigate && index == 1) || (workload == .tool && index == 0)
        let reply = try pick ? ["type losing\ntool call {\"id\":0}\nkey stale\n"] : workload.lines(index, in: turn)
        let gate = AsyncStream<Void>.makeStream()
        let writer = Writer(script: self, reply: reply, gate: gate, writerFirst: late, losing: pick)
        guard let model else { return try await HedgedBrain(writer).stream(turn, shot: shot, each: each) }
        let pair = DecisionBrain(model, send: { [workload] _ in
            if late {
                for await _ in gate.stream {}
                try await Task.sleep(for: .milliseconds(18))
            } else {
                try await Task.sleep(for: .milliseconds(2))
                gate.continuation.finish()
            }
            if workload == .tool { throw Issue("Picker offline") }
            let choice = pick ? (index == 0 ? "return" : "escape") : "think"
            return Data(#"{"answers":{"action":{"choice":"\#(choice)","confidence":1}}}"#.utf8)
        }, fallback: writer)
        try await pair.stream(turn, shot: shot, each: each)
    }
    private struct Writer: Brain {
        let script: TurnScript, reply: [String]
        let gate: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)
        let writerFirst: Bool, losing: Bool
        func next(_ turn: Turn, shot: Shot) async throws -> [Step] { throw Issue("Expected streaming") }
        func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
            defer { gate.continuation.finish() }
            let began = Marks.now
            let data = try GPTBrain.payload(turn, shot: shot, tuning: script.tuning, instructions: GPTBrain.instructions)
            guard data.count > shot.jpeg.count else { throw Issue("Incomplete payload") }
            let sent = Marks.now
            Marks.current?.measure(.gptPrepare, since: began, until: sent)
            script.sent.withLock { $0 = sent }
            if script.model != nil, !writerFirst, !turn.writerContinuation { for await _ in gate.stream {} }
            try await Task.sleep(for: .milliseconds(script.lag))
            if losing {
                #expect(turn.preview == nil)
                await turn.preview?(CGPoint(x: 8, y: 8))
            }
            var reader = CommandReader(frame: shot, sent: sent, preview: turn.preview, liveTyping: turn.liveTyping, credit: script.tuning.credit, each: each)
            for (i, part) in reply.enumerated() {
                if i > 0 { try await Task.sleep(for: .milliseconds(7)) }
                await reader.add(part)
            }
            try await reader.finish()
        }
    }
}

@MainActor private final class TurnTarget: Acting {
    let work: Workload
    let page = FakePage((0..<90).map { "row \($0)" })
    var moves = [Move](), calls = [Int](), settles = [Bool](), captures = [Bool]()
    var text = "", selected = false, appeared = false
    var previews = [CGPoint]()
    var first: Double?, waitedUntil: Double?
    init(_ work: Workload) { self.work = work }
    func preview(_ point: CGPoint?) { if let point { previews.append(point) } }
    func perform(_ move: Move) async throws -> String {
        if case .wait(let seconds) = move {
            try await Task.sleep(for: .seconds(seconds))
            waitedUntil = Marks.now
            moves.append(.wait(0))
            return "waited"
        }
        moves.append(move)
        switch move {
        case .type(let part): text = (selected ? "" : text) + part; selected = false
        case .key("cmd+a"): selected = true
        case .key("tab") where work == .recovery: throw Issue("Target moved")
        case .key("tab") where !appeared: throw Issue("Too early")
        case .glide: page.scroll(move)
        default: break
        }
        if first == nil { first = Marks.now }
        return "received"
    }
    func calm(_ slow: Bool) async {
        settles.append(slow)
        try? await Task.sleep(for: .milliseconds(slow ? 22 : 4))
        if slow { appeared = true }
    }
    func tool(_ call: ToolCall) throws -> String {
        let id = try call.arguments.integer("id")
        calls.append(id)
        first = first ?? Marks.now
        return "result \(id)"
    }
    func capture(_ frame: Shot, fresh: Bool) async throws -> Shot {
        captures.append(fresh)
        try await Task.sleep(for: .milliseconds(2))
        return frame
    }
    func check(_ frame: Shot, model: DecisionModel?) throws {
        let point = frame.point(120, 200), glide = Move.glide(point, dx: 0, dy: 720)
        let expected: [Move], contents: String, pauses: [Bool]
        switch work {
        case .edit: expected = [.type("d"), .type("raft"), .key("cmd+a"), .type("final")]; contents = "final"; pauses = []
        case .read: expected = [.scroll(point, dx: 0, dy: 2), glide, glide]; contents = ""; pauses = [false, false]
        case .navigate: expected = [.key("return"), .key("escape")]; contents = ""; pauses = [false, false]
        case .tool: expected = []; contents = ""; pauses = []
        case .delayed: expected = [.openApp("Editor"), .key("tab")]; contents = ""; pauses = [true, false]
        case .leadingWait: expected = [.wait(0), .key("return")]; contents = ""; pauses = []
        case .correction: expected = [.type("blue")]; contents = "blue"; pauses = []
        case .recovery: expected = [.key("tab"), .type("fixe"), .type("d")]; contents = "fixed"; pauses = [false, false]
        }
        // A poll may see the standalone writer's scroll preview just before the final line is flushed.
        if !previews.isEmpty {
            guard model == nil, work == .read, previews == [point] else { throw Issue("Unexpected cursor preview: \(previews)") }
        }
        guard moves == expected, text == contents, settles == pauses, calls == (work == .tool ? [7] : []),
              captures == (0..<work.looks).map({ work == .recovery && $0 == 1 }), work != .read || page.offset.withLock({ $0 }) == 1440 else {
            throw Issue("\(work): unexpected target state: \(moves), \(text), \(calls), \(settles), \(captures)")
        }
    }
}

@MainActor @Suite struct TurnLatencyTests {
    private func run(_ work: Workload, model: DecisionModel?, frame: Shot, lag: Int, tuning: Tuning) async throws -> [Int] {
        let script = TurnScript(work, model: model, tuning: tuning, lag: lag), target = TurnTarget(work)
        var status: DirectAgent.Status?, record: RunRecord?, end = 0.0
        let agent = DirectAgent(brain: script, hands: target, eyes: { try await target.capture(frame, fresh: false) },
                                calm: { _, step in await target.calm(step == .open) }, rounds: 5, status: { status = $0; end = Marks.now })
        agent.record = { record = $0 }
        agent.creditsQueuedWait = tuning.deadline
        agent.wakeOnCommand = tuning.wake
        agent.seeker = target.page.reader()
        agent.recoveryEyes = { try await target.capture(frame, fresh: true) }
        agent.extensionTool = { call, _ in try target.tool(call) }
        let start = Marks.now
        if work == .correction {
            agent.hear("draft red", from: start - 0.1, to: start, final: false)
            await wait { script.turns.withLock { $0 } > 0 }
            agent.hear("write blue", from: start - 0.1, to: Marks.now, final: true)
        } else { agent.submit(work.rawValue) }
        await wait { !agent.busy }
        defer { agent.cancel() }
        guard status == .finished("ok"), let record, let first = target.first, let phases = record.phasesMs,
              record.looks == work.looks, record.failed == (work == .recovery ? 1 : 0), script.turns.withLock({ $0 }) == work.looks else {
            throw Issue("\(work): wrong outcome \(String(describing: status)) or look count")
        }
        try target.check(frame, model: model)
        if work == .leadingWait {
            guard let until = target.waitedUntil, until >= script.sent.withLock({ $0 }) + 0.055 else { throw Issue("Wait ended too soon") }
            if model != nil, phases["writerBlocked", default: 0] < 17 { throw Issue("Did not exercise picker buffering") }
        }
        return [Marks.ms(first - start), Marks.ms(end - start)] + ["capture", "writerReady", "pickerReady", "writerBlocked", "commandReady", "dispatch",
                                                                "action", "receipt", "wait", "appear", "settle"].map { phases[$0] ?? 0 }
    }

    @Test func takeoverAndCancellationDiscardBufferedCommands() async throws {
        for takeover in [true, false] {
            let gate = AsyncStream<Void>.makeStream(), target = TurnTarget(.tool)
            let writer = ScriptedBrain([[Step(.type("losing")), Step(.tool(ToolCall("call", ["id": 7], shot: shot)))]])
            var pair = DecisionBrain(.clefFlash, send: { _ in
                for await _ in gate.stream {}
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            }, fallback: writer)
            // Pause after a real writer command is buffered, not after an arbitrary polling interval.
            let buffered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
            pair.waitForTie = {
                buffered.continuation.finish()
                for await _ in release.stream {}
                try Task.checkCancellation()
            }
            let run = DirectAgent(brain: pair, hands: target, eyes: { shot }, status: { _ in })
            run.extensionTool = { call, _ in try target.tool(call) }
            run.submit("try")
            for await _ in buffered.stream {}
            #expect(await writer.turns.count == 1)
            if takeover { run.yield() } else { run.cancel() }
            gate.continuation.finish(); release.continuation.finish()
            try await Task.sleep(for: .milliseconds(20))
            #expect(!run.busy && target.moves.isEmpty && target.calls.isEmpty && target.previews.isEmpty)
        }
    }

    @Test func mixedTurns() async throws {
        let frames = try [784, 1176, 1568].map { try #require(Calibration.picture(width: $0, height: $0 * 5 / 8)) }
        let count = max(0, Int(ProcessInfo.processInfo.environment["SKYNOOB_PAIRS"] ?? "") ?? 0)
        for model: DecisionModel? in [.jev, .clefFlash, nil] {
            for work in Workload.allCases {
                var variants = [("both", Tuning())]
                if count > 0 {
                    variants.append(("base", Tuning("wake=0,deadline=0")))
                    if work == .leadingWait { variants += [("wake", Tuning("deadline=0")), ("deadline", Tuning("wake=0"))] }
                }
                for i in -1..<count {
                    let frame = frames[(i + 1) % frames.count], lag = 5 + (i + 1) % 11
                    for (name, tuning) in variants.shuffled() {
                        let sample = try await run(work, model: model, frame: frame, lag: lag, tuning: tuning)
                        if i >= 0 { print("TURN", model?.rawValue ?? "gpt", work.rawValue, i, name, sample.map(String.init).joined(separator: " ")) }
                    }
                }
            }
        }
    }
}

@Suite struct ModelAttemptTests {
    private let turn = Turn(request: "synthetic-private-request", earlier: [], done: [], app: "")
    private let writer = GPTBrain(Tuning(), profile: ModelContext()) { _, _ in throw Issue("No network") }

    @Test func missingOrIncompleteTerminalsNeverFlushATail() async throws {
        for ending in [[], [#"data: {"type":"response.incomplete","response":{"usage":{"input_tokens":11}}}"#],
                       [#"data: {"type":"response.done","response":{"status":"incomplete"}}"#]] {
            let got = Mutex([Move]()), attempt = ModelAttempt(.gpt, start: Marks.now)
            attempt.sent()
            let input = [#"data: {"type":"response.output_text.delta","delta":"key tab\nkey ret"}"#] + ending
            await #expect(throws: Issue.self) {
                _ = try await Marks.$attempt.withValue(attempt) {
                    try await writer.receive(lines(input), status: 200, sent: Marks.now, shot: shot, turn: turn) { step in got.withLock { $0.append(step.move) } }
                }
            }
            #expect(got.withLock { $0 } == [.key("tab")])
            #expect(attempt.sample.terminal == .incomplete && attempt.sample.stepMs != nil)
            #expect(attempt.sample.input == (ending.first?.contains("usage") == true ? 11 : nil))
            #expect(attempt.sample.cached == nil && attempt.sample.cost == nil)
        }
    }

    @Test func rejectedFieldsDoNotReplayOrReleaseUntrustedErrorText() async throws {
        for status in [400, 422] {
            await #expect(throws: Issue.self) {
                _ = try await writer.receive(lines([#"{"error":"unknown field: developer"}"#]), status: status, sent: Marks.now, shot: shot, turn: turn) { _ in
                    Testing.Issue.record("An error is not a command")
                }
            }
        }
        let calls = Mutex(0), marks = Marks()
        let pair = DecisionBrain(.clefFlash, send: { _ in
            calls.withLock { $0 += 1 }
            throw DecisionFailure.invalid
        }, fallback: ScriptedBrain([[Step(.key("escape"))]]), appNames: [], tuning: Tuning("latency=1"))
        let steps = try await Marks.$current.withValue(marks) { try await pair.next(turn, shot: shot) }
        #expect(steps.map(\.move) == [.key("escape")] && calls.withLock { $0 } == 1)
        #expect(marks.attempts.first?.terminal == .failed)
    }

    /// Raced: a reply went on into blank space for minutes after its first command, and the job waited for it.
    @Test func aReplyThatDriftsIntoBlankSpaceIsOverAndOneThatSaidNothingIsAskedAgain() async throws {
        for (said, kept) in [("key tab\n", [Move.key("tab")]), ("key tab\nkey ret", [.key("tab")]), ("key tab\ndone Hello.\n", [.key("tab"), .done("Hello.", near: nil)]),
                             ("", nil), ("key ret", nil)] as [(String, [Move]?)] {
            let got = Mutex([Move]()), left = Mutex(false)
            // Never finished: waiting for its end would hang here.
            let events = AsyncThrowingStream<String, any Error>.makeStream()
            for part in [said] + Array(repeating: "        ", count: 100) {
                let event = try JSONSerialization.data(withJSONObject: ["type": "response.output_text.delta", "delta": part])
                events.continuation.yield("data: " + String(decoding: event, as: UTF8.self))
            }
            do {
                let done = try await writer.receive(events.stream, status: 200, sent: Marks.now, shot: shot, turn: turn, leave: { left.withLock { $0 = true } },
                                                    each: { step in if !step.isDraft { got.withLock { $0.append(step.move) } } })
                #expect(done && got.withLock { $0 } == kept, "\(said)")
            } catch { #expect(kept == nil && got.withLock { $0 }.isEmpty && (error as? Agent.Issue)?.transient == true, "\(said) \(error)") }
            #expect(left.withLock { $0 })
        }
    }

    @Test func onlyNonemptyTextAndExecutableStepsAreTimedAndUsageStaysSeparate() async throws {
        let marks = Marks(), got = Mutex([Step]())
        let first = marks.begin(.gpt, at: Marks.now), other = marks.begin(.gpt, at: Marks.now)
        first.sent(); other.sent()
        var request = turn
        request.liveLabels = true
        let events = AsyncThrowingStream<String, any Error>.makeStream()
        events.continuation.yield(#"data: {"type":"response.output_text.delta","delta":""}"#)
        events.continuation.yield(#"data: {"type":"response.output_text.delta","delta":"done synthetic-private-output"}"#)
        let usage = #"{"input_tokens":123,"input_tokens_details":{"cached_tokens":100,"cache_write_tokens":9},"output_tokens":4}"#
        events.continuation.yield(#"data: {"type":"response.completed","response":{"usage":\#(usage)}}"#)
        events.continuation.finish()
        let done = try await Marks.$current.withValue(marks) {
            try await Marks.$attempt.withValue(first) {
                try await writer.receive(events.stream, status: 200, sent: Marks.now, shot: shot, turn: request) { step in
                    if step.isDraft { #expect(first.sample.textMs != nil && first.sample.stepMs == nil) }
                    else { #expect(first.sample.terminal == .completed && first.sample.stepMs != nil) }
                    got.withLock { $0.append(step) }
                }
            }
        }
        other.end(.canceled)
        #expect(done && got.withLock { $0.map(\.isDraft) } == [true, false])
        #expect(first.sample.input == 123 && first.sample.cached == 100 && first.sample.written == 9 && first.sample.output == 4)
        #expect(other.sample.cancelMs != nil && other.sample.stepMs == nil && other.sample.input == nil)
        var record = RunRecord(source: "typed", outcome: "finished", talkingMs: 0, endAfterSpeechMs: 1, endMs: 1, looks: 1, dropped: 0, actions: 0, failed: 0)
        record.attempts = [marks.attempts]
        let encoded = try JSONEncoder().encode(record)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("synthetic-private"))
        let summary = RunLog.summary([try JSONDecoder().decode(RunRecord.self, from: encoded)])
        #expect(summary.contains("gpt: 2 attempts") && summary.contains("1 canceled") && summary.contains("100 cached (n=1)"))
    }

    private struct BufferedWriter: Brain {
        let ready: AsyncStream<Void>.Continuation
        func next(_ turn: Turn, shot: Shot) async throws -> [Step] { throw Issue("Streaming expected") }
        func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
            #expect(turn.preview == nil)
            let attempt = Marks.current?.begin(.gpt, at: Marks.now)
            attempt?.sent()
            await Marks.$attempt.withValue(attempt) {
                var draft = Step(.done("draft"))
                draft.isDraft = true
                await each(draft)
                await each(Step(.key("return")))
                await each(Step(.type("buffered")))
                await each(Step(.tool(ToolCall("call", ["id": 7], shot: shot))))
                ready.finish()
            }
            attempt?.end(.completed)
        }
    }

    @Test func shadowRecordsLateDisagreementWithoutReleasingTheLosingWriter() async throws {
        for (choice, carry) in [("return", false), ("escape", false), ("think", false), ("return", true), ("escape", true)] {
            let gate = AsyncStream<Void>.makeStream(), marks = Marks()
            let pair = DecisionBrain(.jev, send: { _ in
                for await _ in gate.stream {}
                return Data(#"{"answers":{"action":{"choice":"\#(choice)","confidence":1}}}"#.utf8)
            }, fallback: BufferedWriter(ready: gate.continuation), appNames: [], tuning: Tuning(carry ? "" : "carry=0"))
            var request = turn
            request.preview = { _ in Testing.Issue.record("Buffered writer preview") }
            let steps = try await Marks.$current.withValue(marks) { try await pair.next(request, shot: shot) }
            let pick = try #require(marks.attempts.first { $0.route == .jev })
            let gpt = try #require(marks.attempts.first { $0.route == .gpt })
            // A writer that began with the same step has the rest of its plan used; one that began differently stays unreleased.
            let kept = carry && choice == "return"
            #expect(gpt.won == (choice == "think" || kept) && pick.won == (choice != "think"))
            if choice == "think" {
                #expect(pick.terminal == .deferred && pick.blockedMs != nil && pick.disagreed == nil)
                #expect(steps.count == 4 && steps.first?.isDraft == true)
            } else {
                #expect(pick.leadMs != nil && pick.disagreed == (choice == "escape"))
                #expect(steps.first == Step(.key(choice)) && steps.count == (kept ? 3 : 1))
                if kept { #expect(steps[1] == Step(.type("buffered"))) }
            }
        }
    }

    @Test @MainActor func everyLookIsLoggedWithWhenWhyAndWhatBecameOfIt() async throws {
        let brain = ScriptedBrain([[Step(.type("zebra"))], [Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), agent = agent(brain, hands, log)
        var record: RunRecord?
        agent.record = { record = $0 }
        agent.submit("quagga")
        await wait { !agent.busy }
        let views = try #require(record?.views)
        #expect(record?.at?.hasPrefix("20") == true && record?.at?.contains("T") == true)
        #expect(views.map(\.n) == [1, 2] && views.map(\.why) == ["whole request", "whole request, after step 1"])
        #expect(views.map(\.commands) == [["type"], ["done"]] && views.allSatisfy { $0.fate == "used" && !$0.talking && !$0.fresh })
        #expect(views.allSatisfy { $0.atMs >= 0 && $0.shotMs != nil } && views[1].atMs >= views[0].atMs)
        let steps = try #require(record?.steps)
        #expect(steps.map(\.kind) == ["type"] && steps[0].look == 1 && !steps[0].failed && steps[0].atMs >= views[0].atMs)
        // Labels and numbers only: neither the request nor what was typed reaches the log.
        let line = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        #expect(!line.contains("quagga") && !line.contains("zebra"))
    }

    @Test @MainActor func takeoverRecordsCancellationBeforeTheRunIsWritten() async throws {
        let gate = AsyncStream<Void>.makeStream(), entered = Mutex(false)
        let pair = DecisionBrain(.clefFlash, send: { _ in
            entered.withLock { $0 = true }
            for await _ in gate.stream {}
            return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: ScriptedBrain([[Step(.key("return"))]]), appNames: [])
        let hands = RecordingHands(), log = Log(), agent = agent(pair, hands, log)
        var record: RunRecord?
        agent.record = { record = $0 }
        agent.submit("start")
        await wait { entered.withLock { $0 } }
        agent.yield()
        gate.continuation.finish()
        let attempt = try #require(record?.attempts?.first?.first)
        #expect(attempt.terminal == .canceled && attempt.cancelMs != nil && hands.moves.isEmpty)
        #expect(attempt.atMs != nil && record?.views?.count == record?.attempts?.count && record?.views?.first?.fate == "overtaken or unfinished")
    }
}

private struct MonitoringBrain: Brain {
    let contextPlan: ContextPlan? = ContextPlan(ModelContext())
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        Marks.spend(input: 10, cached: 2, output: 1, cost: 0)
        let n = try #require(shot.jpeg.first)
        #expect(turn.request == "keep checking")
        if n == 1 { return [Step(.key("tab")), Step(.note("baseline"))] }
        #expect(turn.text.contains("baseline") && turn.text.contains("key tab"))
        return n > 110 ? [Step(.done("changed"))] : [Step(.wait(0))]
    }
}

extension DirectTests {
    @Test func unlimitedFreshLooksKeepReceiptsAndTotalsButTrialsCanStillStop() async throws {
        for cutoff in [nil, 4] as [Int?] {
            let brain = MonitoringBrain(), hands = RecordingHands(), captures = Mutex(UInt8(0))
            brain.contextPlan?.profile.discover(.init(window: 4_096))
            var record: RunRecord?
            let agent = DirectAgent(brain: brain, hands: hands, eyes: {
                let n = captures.withLock { $0 += 1; return $0 }
                return Shot(jpeg: Data([n]), width: 600, height: 420, bounds: .zero)
            }, calm: { _, _ in }, rounds: cutoff, status: { _ in })
            agent.record = { record = $0 }
            agent.submit("keep checking")
            await wait { !agent.busy }
            let run = try #require(record), task = try #require(agent.memory.recent.first)
            #expect(run.looks == (cutoff ?? 111) && run.tokensIn == run.looks * 10 && run.tokensCached == run.looks * 2)
            #expect(run.outcome == (cutoff == nil ? "finished" : "gave up"))
            #expect(task.steps.count == 3 && task.steps.first?.contains("key tab") == true)
            #expect(task.steps.last?.contains("\(run.actions - 1) idle checks") == true)
        }
    }
}

final class ManualTime: Sendable {
    private let value = Mutex(Date(timeIntervalSinceReferenceDate: 0))
    private let sleepers = Mutex([UUID: AsyncStream<Void>.Continuation]())
    var sleeping: Bool { sleepers.withLock { !$0.isEmpty } }
    func advance(_ seconds: Double) {
        value.withLock { $0.addTimeInterval(seconds) }
        for waiter in sleepers.withLock({ Array($0.values) }) { waiter.yield() }
    }
    var clock: SessionClock {
        SessionClock(now: { self.value.withLock { $0 } }, sleep: { date in
            let id = UUID(), (stream, signal) = AsyncStream<Void>.makeStream()
            self.sleepers.withLock { $0[id] = signal }
            defer { self.sleepers.withLock { $0[id] = nil } }
            if self.value.withLock({ $0 }) < date {
                for await _ in stream where self.value.withLock({ $0 }) >= date { break }
            }
            try Task.checkCancellation()
        })
    }
}

extension DirectTests {
    @Test func longWaitSleepsWithoutCallsThenReobservesOnceEvenWhenLate() async throws {
        let time = ManualTime(), hands = RecordingHands(), log = Log(), fresh = Mutex(0)
        let delay = try #require(Reply.line("wait 7200000", shot: shot))
        let scheduled = try #require(Reply.line("wait until 2001-01-01T03:00:00Z", shot: shot))
        #expect(delay == Step(.wait(7200)))
        #expect(try Reply.steps(#"{"actions":[{"do":"wait","ms":7200000},{"do":"wait","until":"2001-01-01T03:00:00Z"}]}"#, shot: shot) == [delay, scheduled])
        let brain = ScriptedBrain([[delay, Step(.key("stale"))], [scheduled, Step(.done("early"))], [Step(.key("tab")), Step(.done("changed"))]])
        let agent = agent(brain, hands, log)
        agent.work.clock = time.clock
        agent.recoveryEyes = { fresh.withLock { $0 += 1 }; return shot }
        agent.submit("check for a change")
        await wait { time.sleeping }
        time.advance(7199)
        #expect(await brain.turns.count == 1 && hands.moves.isEmpty)
        time.advance(1)
        await wait { await brain.turns.count == 2 && time.sleeping }
        #expect(hands.moves.isEmpty && fresh.withLock { $0 } == 1)
        time.advance(36000)
        await wait { !agent.busy }
        let turns = await brain.turns
        #expect(turns.count == 3 && turns.last?.text.contains("elapsed: 43200 seconds") == true)
        #expect(hands.moves == [.key("tab")] && fresh.withLock { $0 } == 2)
    }

    @Test func cancelledTimerCannotSubmitAnotherLook() async {
        let time = ManualTime(), brain = ScriptedBrain([[Step(.wait(3600))], [Step(.key("tab"))]])
        let hands = RecordingHands(), agent = agent(brain, hands, Log())
        agent.work.clock = time.clock
        agent.submit("later")
        await wait { time.sleeping }
        agent.cancel()
        time.advance(7200)
        await wait { !time.sleeping }
        #expect(await brain.turns.count == 1 && hands.moves.isEmpty && !agent.busy)
    }
}

private actor DroppingBrain: Brain {
    enum Scenario { case retry, question, tool, blocked }
    let scenario: Scenario
    private(set) var turns = [Turn]()
    init(_ scenario: Scenario) { self.scenario = scenario }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] { [] }
    func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        turns.append(turn)
        switch (scenario, turns.count) {
        case (.retry, 1): throw URLError(.timedOut)
        case (.retry, 2): throw Issue("Service busy", transient: true)
        case (.question, 1): await each(Step(.confirm("Proceed?")))
        case (.question, 2): throw URLError(.networkConnectionLost)
        case (.tool, 1):
            await each(Step(.tool(.parse(#"input {"op":"release"}"#, shot: shot))))
            try await Task.sleep(for: .milliseconds(60))
            throw URLError(.networkConnectionLost)
        case (.blocked, _): throw Issue("Usage exhausted")
        default: await each(Step(.done("checked")))
        }
    }
}

extension DirectTests {
    @Test func transientDropsBackOffAndTakeNewPicturesWithoutReplayingTools() async throws {
        for scenario in [DroppingBrain.Scenario.retry, .tool] {
            let time = ManualTime(), hands = RecordingHands(), log = Log(), fresh = Mutex(0), brain = DroppingBrain(scenario)
            let run = agent(brain, hands, log)
            run.work.clock = time.clock
            run.recoveryEyes = { fresh.withLock { $0 += 1 }; return shot }
            run.submit("check")
            await wait { time.sleeping }
            #expect(await brain.turns.count == 1)
            #expect(run.memory.workItems.first?.state == .reconnecting && run.sleeping)
            time.advance(1)
            if scenario == .retry {
                await wait { await brain.turns.count == 2 && time.sleeping }
                #expect(log.states.contains(.working("Reconnecting in 2s…")))
                time.advance(2)
            }
            await wait { !run.busy }
            let turns = await brain.turns
            #expect(turns.last?.recovering == true && turns.last?.text.contains("interrupted") == true)
            #expect(hands.moves.count == (scenario == .tool ? 1 : 0) && turns.count == fresh.withLock { $0 } + 1)
            #expect(log.states.last == .finished("checked"))
        }
        #expect(Link.backoff(100) == 60)
    }

    @Test func unansweredQuestionParksWithoutATimerAndApprovalExpiresOnDisconnect() async {
        let time = ManualTime(), hands = RecordingHands(), log = Log(), brain = DroppingBrain(.question)
        let run = agent(brain, hands, log)
        run.work.clock = time.clock
        run.submit("do it")
        await wait { log.states.last == .asking("Proceed?") }
        run.enqueue("next task")
        time.advance(86400)
        #expect(await brain.turns.count == 1 && !time.sleeping && run.questioning)
        run.submit("yes")
        await wait { time.sleeping }
        time.advance(2)
        await wait { !run.busy }
        let turns = await brain.turns
        #expect(turns.map(\.answer) == [nil, "yes", nil, nil])
        #expect(turns.last?.request == "next task" && !run.questioning && hands.moves.isEmpty)
    }

    @Test func takeoverStopAndSpokenInterruptionsCancelBackoffAndTheWholeQueue() async {
        for command in ["takeover", "escape", "stop", "cancel", "wait"] {
            let time = ManualTime(), hands = RecordingHands(), brain = DroppingBrain(.retry)
            let run = agent(brain, hands, Log())
            run.work.clock = time.clock
            run.submit("watch")
            run.enqueue("later")
            await wait { time.sleeping }
            if command == "takeover" { run.yield() }
            else if command == "escape" { run.cancel() }
            else { run.ingest(said(command)) }
            await wait { !run.busy }
            time.advance(100)
            await wait { !time.sleeping }
            #expect(await brain.turns.count == 1 && !run.busy && hands.moves.isEmpty)
            #expect(run.memory.workItems.map(\.title) == ["watch", "later"] && run.memory.workItems.allSatisfy { $0.state == .paused })
        }
    }

    @Test func quotaAndAuthPauseWithoutAutomaticRetry() async throws {
        for status in [401, 403, 429, 503] {
            let choice = ModelChoice(name: "Test", address: "http://localhost:8081", model: "local")
            let chat = try #require(ChatBrain(choice, key: nil) { _ in (status, lines([])) })
            let time = ManualTime(), log = Log(), run = agent(chat, RecordingHands(), log)
            run.work.clock = time.clock
            run.submit("check")
            await wait { time.sleeping || !run.busy }
            #expect(time.sleeping == (status == 503))
            if status == 503 { run.cancel() }
            #expect(run.memory.lastPaused == "check" && !run.busy)
            guard status != 503 else { continue }
            // The owner is told what happened, what to do and where, never just a status number.
            guard case .failed(let issue)? = log.states.last else { Testing.Issue.record("No failure shown for \(status)"); continue }
            #expect(issue.title == (status == 429 ? "Test is busy" : "Test’s key isn’t working") && issue.fix == (status == 429 ? nil : .models))
            #expect(issue.detail == (status == 429 ? "Wait a moment and try again." : "Add the model again with a new key."))
        }
    }
}

extension DirectTests {
    @Test func referenceCheckUsesMonotonicSecondsAndRejectsInvalidTimestamps() async throws {
        let step = try #require(Reply.line("wait until 7200.5", shot: shot))
        #expect(step.reference == 7200.5 && step.scheduledWait)
        for bad in ["nan", "-1", "inf", "1e50"] { #expect(Reply.line("wait until " + bad, shot: shot) == nil) }
        let time = ManualTime(), brain = ScriptedBrain([[step, Step(.key("stale"))], [Step(.done("ok"))]])
        let hands = RecordingHands(), run = agent(brain, hands, Log())
        run.work.clock = time.clock
        run.work.clock.reference = { time.clock.now().timeIntervalSinceReferenceDate + 3600.5 }
        run.submit("check again in one hour")
        await wait { time.sleeping }
        #expect(run.memory.workItems.first?.nextCheck == time.clock.now().addingTimeInterval(3600))
        time.advance(3601)
        await wait { !run.busy }
        #expect(await brain.turns.count == 2 && hands.moves.isEmpty)
    }
}

@MainActor private final class HoverHands: Acting {
    var hovering = false
    var rests = 0
    func perform(_ move: Move) async throws -> String { hovering = true; return "hovering" }
    func rest() { hovering = false; rests += 1 }
}

extension DirectTests {
    @Test func scheduledChecksStopHoverKeepalivesAndCompactRepeatedDeadlines() async throws {
        let time = ManualTime(), hands = HoverHands()
        let first = try #require(Step.scheduled("2001-01-01T01:00:00Z"))
        let second = try #require(Step.scheduled("2001-01-01T02:00:00Z"))
        let brain = ScriptedBrain([[Step(.hover(.zero)), first], [second], [Step(.done("ok"))]])
        let run = DirectAgent(brain: brain, hands: hands, eyes: { shot }, calm: { _, _ in }, status: { _ in })
        run.work.clock = time.clock
        run.submit("watch")
        for n in 1...2 {
            await wait { hands.rests == n && time.sleeping }
            #expect(!hands.hovering && hands.rests == n)
            time.advance(3600)
        }
        await wait { !run.busy }
        let steps = try #require(run.memory.recent.first?.steps)
        #expect(steps.count == 2 && steps.first?.contains("hover") == true && steps.last?.contains("2 idle checks") == true)
    }
}

extension DirectTests {
    @Test func mixedUpdatesKeepTheTaskReceiptsAndQueueAndRecordOnce() async throws {
        let time = ManualTime(), hands = RecordingHands(), log = Log()
        let brain = ScriptedBrain([[Step(.note("first receipt")), Step(.wait(600))], [Step(.wait(600))],
                                   [Step(.wait(600))], [Step(.done("corrected"))], [Step(.done("second"))], [Step(.done("third"))]])
        let run = agent(brain, hands, log)
        run.work.clock = time.clock
        var records = [RunRecord]()
        run.record = { records.append($0) }
        run.submit("prepare a draft")
        let id = try #require(run.currentID)
        await wait { time.sleeping }
        run.ingest(said("use red", at: 2, final: false))
        await wait { await brain.turns.last?.speaking == true }
        run.ingest(said("use blue", at: 2))
        await wait { run.sleeping }
        run.submit("keep it short")
        await wait { run.sleeping }
        #expect(run.currentID == id && records.isEmpty)
        run.enqueue("second"); run.enqueue("third")
        run.ingest(said("use red", at: 2))
        run.ingest(said("use a heading", at: 5))
        await wait { !run.busy }
        let turns = await brain.turns
        let corrected = try #require(turns.dropLast(2).last)
        #expect(corrected.request == "prepare a draft\nUser update: use blue\nUser update: keep it short\nUser update: use a heading")
        #expect(corrected.done.first?.contains("first receipt") == true)
        #expect(turns.suffix(2).map(\.request) == ["second", "third"])
        #expect(run.memory.recent.first(where: { $0.id == id })?.request == corrected.request)
        #expect(records.map(\.outcome) == ["finished", "finished", "finished"] && records.first?.looks == 5)
        #expect(hands.moves.isEmpty && run.work.checks.isEmpty)
    }

    @Test func aRepeatedRevisionCannotReviveAnOlderStream() async {
        let hands = RecordingHands(), brain = ScriptedBrain([[Step(.key("stale"))], [Step(.key("also stale"))], [Step(.key("tab")), Step(.done("ok"))]], hold: true)
        let run = agent(brain, hands, Log())
        run.ingest(said("choose the first"))
        await wait { await brain.turns.count == 1 }
        run.ingest(said("choose the last"))
        await wait { await brain.turns.count == 2 }
        run.ingest(said("choose the first"))
        await wait { await brain.turns.count == 3 }
        await brain.release()
        await wait { !run.busy }
        #expect(hands.moves == [.key("tab")] && run.memory.recent.count == 1)
    }

    @Test func steeringOutOfReconnectLeavesParkedDeadlineAlone() async throws {
        let time = ManualTime(), brain = DroppingBrain(.retry), run = agent(brain, RecordingHands(), Log())
        run.work.clock = time.clock
        run.submit("keep looking")
        await wait { time.sleeping }
        let id = try #require(run.currentID)
        run.enqueue("next")
        let parked = try #require(run.memory.workItems.last?.id)
        run.work.schedule(parked, step: Step(.wait(90)), until: time.clock.now().addingTimeInterval(90))
        run.submit("change colour")
        await wait { await brain.turns.count == 2 && time.sleeping }
        #expect(run.currentID == id && run.work.checks[parked] != nil)
        time.advance(2)
        await wait { run.currentID == parked }
        #expect(await brain.turns.count == 3)
        time.advance(90)
        await wait { !run.busy }
        #expect(await brain.turns.last?.request == "next" && !run.busy)
    }
}

extension DirectTests {
    @Test func composerDistinguishesUpdateReplyReplaceAndQueue() async throws {
        let brain = ScriptedBrain([[Step(.confirm("Proceed?"))], [Step(.confirm("Proceed?"))], [Step(.done("ok"))]])
        let run = agent(brain, RecordingHands(), Log())
        let initial = run.draft()
        #expect(initial.label == "Type a request" && run.submit("original", for: initial))
        let update = run.draft()
        #expect(update.label == "Update task")
        await wait { run.questioning }
        let first = run.draft()
        #expect(first.label == "Reply to Skynoob" && !run.submit("yes", for: update))
        #expect(run.submit("no", for: first))
        await wait { run.questioning }
        let second = run.draft()
        #expect(second != first && !run.submit("yes", for: first))
        let queue = run.draft(.queue), replace = run.draft(.replace)
        #expect(queue.label == "Queue a request" && run.submit("later", for: queue))
        #expect(replace.label == "Replace task" && run.submit("new", for: replace))
        #expect(!run.submit("yes", for: second))
        await wait { !run.busy }
        #expect(await brain.turns.map(\.answer) == [nil, "no", nil])
        #expect(run.memory.workItems.map(\.title) == ["original", "later"] && run.memory.workItems.allSatisfy { $0.state == .paused })
    }
}

extension DirectTests {
    @Test func activeAndParkedTargetsPauseTogetherButOtherAppsAndLateSpeechDoNotInterfere() async throws {
        for pid: pid_t in [51, 52] {
            let hands = RecordingHands(), log = Log(), brain = ScriptedBrain([[Step(.key("tab"))]], hold: true)
            let run = agent(brain, hands, log)
            hands.target = 51
            run.submit("work")
            run.enqueue("observe")
            let id = try #require(run.memory.workItems.last?.id)
            run.work.schedule(id, step: Step(.wait(30)), until: Date.now.addingTimeInterval(30))
            run.work.checks[id]?.target = 52
            await wait { await brain.turns.count == 1 }
            let old = Marks.now - 1
            run.takeOver(in: 53)
            #expect(run.busy && run.targets(51) && run.targets(52))
            run.takeOver(in: pid); run.takeOver(in: pid)
            run.ingest(said("late dictation", at: old))
            await brain.release()
            await wait { !run.busy }
            #expect(!run.busy && run.work.checks.isEmpty && hands.moves.isEmpty)
            #expect(run.memory.workItems.count == 2 && run.memory.workItems.allSatisfy { $0.state == .paused })
            #expect(log.states.filter { $0 == .yielded }.count == 1)
        }
    }

    @Test func spokenWaitStaysListeningButCannotRestartFromTheSameAudio() async {
        let hands = RecordingHands(), log = Log(), brain = ScriptedBrain([[Step(.done("new"))]])
        let run = agent(brain, hands, log)
        run.submit("old")
        run.ingest(said("wait", at: 4))
        await wait { log.states.last == .listening }
        run.ingest(said("appeared late", at: 4))
        #expect(!run.busy && log.states.last == .listening)
        run.ingest(said("new", at: 6))
        await wait { log.ended }
        #expect(await brain.turns.map(\.request) == ["new"] && log.states.last == .finished("new"))
    }
}

@MainActor private final class DragHands: Acting {
    let target: pid_t? = 71
    private(set) var posts = [CGEventType]()
    private(set) var moves = [Move]()
    private lazy var holds = HeldInput(valid: { _ in true }, post: { [weak self] event, _, _ in
        if case .mouse(let kind, _, _, _) = event { self?.posts.append(kind) }
    })
    func releaseInputs() { holds.releaseAll() }
    func perform(_ move: Move) async throws -> String {
        moves.append(move)
        if case .drag(let start, _) = move {
            try holds.begin(Aim(pid: 71, window: 9, bounds: shot.bounds))
            try holds.down(start, right: false, modifiers: [])
            try await Task.sleep(for: .seconds(30))
        }
        return "sent"
    }
}

extension DirectTests {
    @Test func movementReleasesDragAndCoalescesAQuietPeriodBeforeOneFreshLook() async {
        let time = ManualTime(), hands = DragHands(), fresh = Mutex(0), drag = Move.drag(.zero, CGPoint(x: 80, y: 120))
        let brain = ScriptedBrain([[Step(drag), Step(.key("stale"))], [Step(.key("tab")), Step(.done("ok"))]])
        let run = DirectAgent(brain: brain, hands: hands, eyes: { shot }, status: { _ in })
        run.work.clock = time.clock
        run.recoveryEyes = { fresh.withLock { $0 += 1 }; return shot }
        run.submit("move this")
        await wait { hands.posts == [.leftMouseDown] }
        run.moved(in: 72)
        #expect(!run.sleeping && hands.posts == [.leftMouseDown])
        run.moved(in: 71)
        #expect(hands.posts == [.leftMouseDown, .leftMouseUp])
        await wait { time.sleeping }
        time.advance(0.375)
        for _ in 0..<60 { run.moved(in: 71) }
        time.advance(0.375)
        for _ in 0..<20 { await Task.yield() }
        #expect(await brain.turns.count == 1 && hands.moves == [drag] && fresh.withLock { $0 } == 0)
        time.advance(0.125)
        await wait { !run.busy }
        #expect(await brain.turns.count == 2 && fresh.withLock { $0 } == 1)
        #expect(hands.moves == [drag, .key("tab")] && hands.posts == [.leftMouseDown, .leftMouseUp])
    }

    @Test func movementLeavesTheQuestionAndOriginalDeadlineIntactButGatesADueCheck() async throws {
        let time = ManualTime(), hands = RecordingHands(), brain = ScriptedBrain([[Step(.wait(60))], [Step(.confirm("Proceed?"))], [Step(.done("ok"))]])
        hands.target = 21
        let run = agent(brain, hands, Log())
        run.work.clock = time.clock
        run.submit("check later")
        await wait { time.sleeping }
        let id = try #require(run.currentID), check = try #require(run.work.checks[id])
        time.advance(59.75)
        run.moved(in: 21)
        time.advance(0.25)
        for _ in 0..<25 { await Task.yield() }
        #expect(await brain.turns.count == 1 && run.work.checks[id] === check && !run.questioning)
        time.advance(0.25)
        await wait { run.questioning && !time.sleeping }
        let draft = run.draft()
        run.moved(in: 21)
        time.advance(500)
        #expect(await brain.turns.count == 2 && run.questioning && run.work.quietUntil == nil && !time.sleeping)
        #expect(run.submit("yes", for: draft))
        await wait { !run.busy }
        #expect(await brain.turns.last?.answer == "yes")
    }

    @Test func movementContinuationCannotSurviveManualInterruption() async throws {
        for action in ["stop", "takeover", "replacement", "session"] {
            let time = ManualTime(), hands = DragHands(), drag = Move.drag(.zero, CGPoint(x: 120, y: 100))
            let brain = ScriptedBrain([[Step(drag), Step(.key("stale"))], [Step(.done("new"))]])
            let run = DirectAgent(brain: brain, hands: hands, eyes: { shot }, status: { _ in })
            run.work.clock = time.clock
            run.submit("drag")
            await wait { !hands.posts.isEmpty }
            run.moved(in: 71)
            await wait { time.sleeping }
            switch action {
            case "takeover": run.takeOver(in: 71)
            case "replacement": run.replace("other task")
            case "session": run.cancel(interrupted: true); try run.memory.select()
            default: run.cancel()
            }
            time.advance(60)
            await wait { !run.busy && !time.sleeping }
            #expect(run.work.quietUntil == nil && hands.moves == [drag] && !run.busy)
            #expect(await brain.turns.map(\.request) == (action == "replacement" ? ["drag", "other task"] : ["drag"]))
        }
    }
}

@MainActor private final class FragmentHands: Acting {
    let target: pid_t? = 42
    var typed = ""
    var unexpected = [Move]()
    var previewPoint: CGPoint?
    func preview(_ point: CGPoint?) { previewPoint = point }
    func typist() throws -> TypeText {
        { text in
            for letter in text {
                try Task.checkCancellation()
                self.typed.append(letter)
                if self.typed.count == 2 { try await Task.sleep(for: .seconds(30)) }
            }
            return "sent"
        }
    }
    func perform(_ move: Move) async throws -> String { unexpected.append(move); return "sent" }
}

extension DirectTests {
    @Test func updateInsideAFragmentExpiresApprovalRecordsUncertaintyAndNeverSendsTheTail() async throws {
        let hands = FragmentHands(), fresh = Mutex(0), screen = ScreenLog()
        let brain = ScriptedBrain([[Step(.confirm("Continue?"))], [Step.typed("private draft", more: true), Step(.type("end")), Step(.key("return"))], [Step(.done("checked"))]])
        let run = DirectAgent(brain: brain, hands: hands, eyes: { shot }, status: { _ in })
        run.screen = screen
        run.recoveryEyes = { fresh.withLock { $0 += 1 }; return shot }
        run.submit("write a draft")
        await wait { run.questioning }
        let approval = run.draft()
        #expect(run.submit("yes", for: approval))
        await wait { hands.typed == "pr" }
        hands.preview(.zero)
        screen.current = .done("unfinished")
        run.submit("leave it there")
        #expect(hands.previewPoint == nil && screen.current == nil && !run.submit("yes", for: approval))
        await wait { !run.busy }
        let turn = try #require(await brain.turns.last)
        #expect(turn.recovering && turn.answer == nil && fresh.withLock { $0 } == 1)
        #expect(turn.done.last?.contains("interrupted type text") == true && turn.done.last?.contains("partial effects") == true)
        #expect(hands.typed == "pr" && hands.unexpected.isEmpty && screen.answers == ["checked"])
        let task = try #require(run.memory.recent.first)
        #expect(task.pending == nil && !task.transcript.contains("private draft") && task.steps.count == 2)
    }

    @Test func cancelledToolCannotPublishItsLateResultOrReplayACommand() async throws {
        let call = try #require(Reply.line(#"tool call {"id":7}"#, shot: shot))
        let result = try #require(Reply.line(#"tool result {"offset":0}"#, shot: shot))
        let brain = ScriptedBrain([[call, Step(.key("stale"))], [Step(.wait(30))], [result], [Step(.done("ok"))]])
        let hands = RecordingHands(), time = ManualTime(), run = agent(brain, hands, Log())
        var waiting: CheckedContinuation<String, Never>?, calls = 0
        run.extensionTool = { _, _ in
            calls += 1
            return await withCheckedContinuation { waiting = $0 }
        }
        run.work.clock = time.clock
        run.submit("check")
        await wait { waiting != nil }
        run.submit("look elsewhere")
        await wait { time.sleeping }
        waiting?.resume(returning: "obsolete tool value"); waiting = nil
        for _ in 0..<10 { await Task.yield() }
        time.advance(31)
        await wait { !run.busy }
        let turns = await brain.turns
        #expect(calls == 1 && hands.moves.isEmpty && turns.count == 4)
        #expect(turns.last?.done.first?.contains("interrupted tool call") == true)
        #expect(turns.last?.done.last?.contains("No result in this request") == true)
        #expect(!turns.contains { $0.text.contains("obsolete tool value") })
    }

    @Test func aSpokenAnswerIsNotPartOfTheNextCorrection() async throws {
        let brain = ScriptedBrain([[Step(.confirm("Proceed?"))], [Step(.wait(60))], [Step(.done("checked"))]])
        let run = agent(brain, RecordingHands(), Log()), time = ManualTime()
        run.work.clock = time.clock
        run.submit("set up the draft")
        await wait { run.questioning }
        let at = Marks.now
        run.ingest(said("yes", at: at))
        await wait { time.sleeping }
        run.ingest(said("change the title", at: at + 1.2))
        await wait { !run.busy }
        let turns = await brain.turns
        #expect(turns.map(\.answer) == [nil, "yes", nil])
        #expect(turns.last?.request == "set up the draft\nUser update: change the title")
    }

    @Test func interruptedLocalShortcutRequiresAPlanFromANewPicture() async {
        let hands = DragHands(), time = ManualTime(), brain = ScriptedBrain([[Step(.done("checked"))]]), fresh = Mutex(0)
        let drag = Move.drag(.zero, CGPoint(x: 5, y: 30)), shortcut = FakeShortcuts(Step(drag))
        let run = DirectAgent(brain: brain, hands: hands, eyes: { shot }, status: { _ in })
        run.shortcuts = shortcut; run.work.clock = time.clock
        run.recoveryEyes = { fresh.withLock { $0 += 1 }; return shot }
        run.submit("scroll down")
        await wait { !hands.posts.isEmpty }
        run.moved(in: 71)
        time.advance(1)
        await wait { !run.busy }
        #expect(hands.moves == [drag] && shortcut.asked.count == 1 && fresh.withLock { $0 } == 1)
        #expect(await brain.turns.last?.done.last?.contains("partial effects") == true)
    }
}

@Suite struct SingleRouteTests {
    private let point = CGPoint(x: 320, y: 210)
    private let turn = Turn(request: "Please click the North button once.", earlier: [], done: [], app: "")
    private var frame: Shot {
        var frame = shot
        frame.controls = [WindowControls(items: [.init(kind: "Button", name: "North", point: point)])]
        return frame
    }
    private let pick = Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},"last":{"noul":1}}}"#.utf8)

    @Test func optInOnlyAndNoSpeculativeWriterOnAPick() async throws {
        #expect(!Tuning().route && !Tuning.before.route && !Tuning("route=1,route=0").route)
        let writer = ScriptedBrain([[Step(.type("unused"))]])
        let picker = DecisionBrain(.clefFlash, send: { [pick] _ in pick }, fallback: writer, appNames: [], tuning: Tuning("route=1,listfirst=0"))
        let marks = Marks()
        let result = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
        #expect(result == [Step(.click(point, right: false, count: 1), note: "Clicking"), Step(.done(""))])
        #expect(await writer.turns.isEmpty)
        #expect(marks.attempts.map(\.route) == [.clef] && marks.attempts.first?.won == true)
        #expect(marks.attempts.first?.prepareMs != nil && marks.detail.contains("using Clef Flash"))
    }

    @Test func handoffStartsOneWriterAfterTheDecisionAndPreservesConfirmation() async throws {
        let confirm = [Step(.confirm("Proceed?"))]
        for raw in [#"{"answers":{"action":{"choice":"think","confidence":1}}}"#,
                    #"{"answers":{"action":{"choice":"click","confidence":0.1}}}"#, "invalid", "offline"] {
            let writer = ScriptedBrain([confirm])
            let picker = DecisionBrain(.clefFlash, send: { _ in
                #expect(await writer.turns.isEmpty)
                if raw == "offline" { throw Issue("offline") }
                return Data(raw.utf8)
            }, fallback: writer, writerName: "Other", appNames: [], tuning: Tuning("route=1,listfirst=0"))
            let marks = Marks()
            let result = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
            #expect(result == confirm)
            #expect(await writer.turns.map(\.request) == [turn.request])
            #expect(marks.attempts.count == 1 && marks.detail.contains("using Other"))
            #expect(marks.attempts.first?.terminal == (raw.hasPrefix("{") ? .deferred : .failed))
        }
    }

    @Test func uncertainOrContextualRequestsGoStraightToWriter() async throws {
        let writer = ScriptedBrain([])
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Testing.Issue.record("Unexpected picker call")
            return Data()
        }, fallback: writer, appNames: [], tuning: Tuning("route=1"))
        var duplicate = frame, disabled = frame, background = frame, outside = frame
        duplicate.controls.append(frame.controls[0]); disabled.controls[0].items[0].enabled = false
        background.controls[0].backgroundApp = "Other"; outside.controls[0].items[0].point = .zero
        for picture in [duplicate, disabled, background, outside, shot] {
            _ = try await picker.next(turn, shot: picture)
        }
        var answer = turn, recovery = turn, receipt = turn, earlier = turn, held = turn, memory = turn, partial = turn
        answer.answer = "yes"; recovery.recovering = true; receipt.done = ["attempted"]
        earlier.earlier = ["prior request"]; held.input = "Held: shift"; memory.memory = "preference"
        partial.request = "click North then type hello"; partial.speaking = true
        let context = [answer, recovery, receipt, earlier, held, memory, partial]
        for request in context { _ = try await picker.next(request, shot: frame) }
        let requests = ["type here", "press return", "press tab twice", "click North and wait", "click the other one"]
        for words in requests {
            var edit = turn; edit.request = words
            _ = try await picker.next(edit, shot: frame)
        }
        let turns = await writer.turns
        #expect(turns.count == 5 + context.count + requests.count)
        #expect(turns[5].answer == "yes" && turns[6].recovering && turns[7].done == receipt.done)
    }

    @Test func cancellationDoesNotStartAFallback() async throws {
        let writer = ScriptedBrain([])
        let picker = DecisionBrain(.clefFlash, send: { _ in throw CancellationError() }, fallback: writer, appNames: [], tuning: Tuning("route=1"))
        await #expect(throws: CancellationError.self) { try await picker.next(turn, shot: frame) }
        #expect(await writer.turns.isEmpty)
    }

    @MainActor @Test func navigationKeepsTheLookAndAFailureGetsAFreshPictureNotAReplay() async throws {
        for fail in [false, true] {
            let writer = ScriptedBrain([[Step(.done("checked"))]]), log = Log(), hands = RecordingHands()
            if fail { hands.failing = .key("left") }
            let captures = Mutex([String]())
            let run = DirectAgent(brain: SingleRoute(writer), hands: hands, eyes: {
                captures.withLock { $0.append("normal") }; return shot
            }, calm: { _, _ in }, status: { log.states.append($0) })
            run.recoveryEyes = { captures.withLock { $0.append("fresh") }; return shot }
            var record: RunRecord?
            run.record = { record = $0 }
            run.submit("Press left arrow.")
            await wait { log.ended }
            let measured = try #require(record)
            #expect(measured.local == 1 && measured.actions == 1 && measured.asks == (fail ? 1 : 0))
            #expect(measured.looks == (fail ? 2 : 1) && measured.failed == (fail ? 1 : 0))
            #expect(captures.withLock { $0 } == (fail ? ["normal", "fresh"] : ["normal"]))
            #expect(hands.moves == (fail ? [] : [.key("left")]))
            #expect(log.states.last == .finished(fail ? "checked" : ""))
            let turns = await writer.turns
            if fail { #expect(turns.count == 1 && turns.first?.recovering == true && turns.first?.done.first?.contains("FAILED:") == true) }
            else { #expect(turns.isEmpty) }
        }
    }

    @MainActor @Test func partialShortcutWaitsForTheFinalWordsAndPicture() async throws {
        let writer = ScriptedBrain([]), log = Log(), hands = RecordingHands()
        let captures = Mutex(0)
        let run = DirectAgent(brain: SingleRoute(writer), hands: hands, eyes: {
            captures.withLock { $0 += 1 }; return shot
        }, quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
        var record: RunRecord?
        run.record = { record = $0 }
        run.ingest(said("press tab", final: false))
        await wait { captures.withLock { $0 } == 1 }
        #expect(captures.withLock { $0 } == 1 && hands.moves.isEmpty)
        run.ingest(said("press right arrow"))
        await wait { log.ended }
        let measured = try #require(record)
        #expect(measured.looks == 2 && measured.asks == 0 && measured.local == 1)
        #expect(await writer.turns.isEmpty)
        #expect(captures.withLock { $0 } == 2 && hands.moves == [.key("right")])
    }
}

@Suite struct PickerFirstTests {
    @Test func bothPickersCanActDuringSpeechThenHandTheNextLookToTheWriter() async throws {
        #expect(!Tuning().pickerFirst && !Tuning.before.pickerFirst && !Tuning("pickerfirst=1,pickerfirst=0").pickerFirst)
        for model in DecisionModel.allCases {
            let writer = ScriptedBrain([[Step(.type("draft")), Step(.done(""))]])
            let calls = Mutex(0)
            let brain = DecisionBrain(model, send: { _ in
                #expect(await writer.turns.isEmpty)
                let count = calls.withLock { $0 += 1; return $0 }
                if count == 1 {
                    return Data(#"{"answers":{"action":{"choice":"open_app","confidence":1},"app":{"choice":"app0"},"last":{"noul":1}}}"#.utf8)
                }
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            }, fallback: writer, appNames: ["Editor"], tuning: Tuning("pickerfirst=1"))
            var turn = Turn(request: "bring up Editor", speaking: true, earlier: ["previous task"], done: [], app: "")
            let opening = try await brain.next(turn, shot: shot)
            #expect(opening.map(\.move) == [.openApp("Editor")])
            #expect(await writer.turns.isEmpty)
            turn.speaking = false; turn.request += " and write a draft"; turn.done = ["open_app Editor → ATTEMPTED: opened"]
            let result = try await brain.next(turn, shot: shot)
            #expect(result.map(\.move) == [.type("draft"), .done("")])
            #expect(calls.withLock { $0 } == 2)
            let turns = await writer.turns
            #expect(turns.count == 1 && turns.first?.text == turn.text)
        }
    }

    @Test func canceledPicksNeverStartTheWriterAndAnswersGoStraightToIt() async throws {
        let writer = ScriptedBrain([[Step(.done("answered"))]])
        let count = Mutex(0)
        let brain = DecisionBrain(.clefFlash, send: { _ in
            count.withLock { $0 += 1 }
            throw CancellationError()
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1"))
        var turn = Turn(request: "move this", earlier: [], done: [], app: "")
        await #expect(throws: CancellationError.self) { try await brain.next(turn, shot: shot) }
        #expect(await writer.turns.isEmpty)
        turn.answer = "yes"
        #expect(try await brain.next(turn, shot: shot) == [Step(.done("answered"))])
        #expect(count.withLock { $0 } == 1)
        #expect(await writer.turns.first?.answer == "yes")
    }
}

@Suite struct AdaptivePickerTests {
    private let request = Turn(request: "continue", earlier: [], done: [], app: "")
    private let pick = Data(#"{"answers":{"action":{"choice":"escape","confidence":1}}}"#.utf8)

    @Test func fastSelectionSparesTheWriterAndPrivateContinuationsSkipThePicker() async throws {
        #expect(Tuning().adaptive && !Tuning.before.adaptive && !Tuning("adaptive=0").adaptive)
        for model in DecisionModel.allCases {
            let writer = ScriptedBrain([[Step(.done("result"))], [Step(.done("confirmed"))]])
            let count = Mutex(0)
            let brain = DecisionBrain(model, send: { _ in
                count.withLock { $0 += 1 }
                return Data(#"{"answers":{"action":{"choice":"open_app","confidence":1},"app":{"choice":"app0"}}}"#.utf8)
            }, fallback: writer, appNames: ["Editor"])
            let partial = Turn(request: "open Editor", speaking: true, earlier: [], done: [], app: "")
            #expect(try await brain.next(partial, shot: shot).map(\.move) == [.openApp("Editor")])
            #expect(await writer.turns.isEmpty)
            var turn = request
            turn.writerContinuation = true
            turn.done = ["private result"]
            #expect(try await brain.next(turn, shot: shot) == [Step(.done("result"))])
            turn.writerContinuation = false
            turn.answer = "yes"
            #expect(try await brain.next(turn, shot: shot) == [Step(.done("confirmed"))])
            #expect(count.withLock { $0 } == 1)
            let turns = await writer.turns
            #expect(turns.count == 2 && turns.first?.done == turn.done && turns.last?.answer == "yes")
        }
    }

    @Test func newWordsAfterAReadingAreAskedOfBothAndNeverEndedByThePicker() async throws {
        var turn = request
        turn.done = ["private result"]; turn.writerContinuation = true
        #expect(DecisionActions(turn, hasApps: false).operations["done"] != nil)
        turn.since = "open the first one"
        #expect(DecisionActions(turn, hasApps: false).operations["done"] == nil)
        #expect(Tuning().joined && !Tuning.before.joined && !Tuning("joined=0").joined)
        #expect("Read this, now open it".beyond("read this") == "now open it" && "read that".beyond("read this") == "read that" && "Read this.".beyond("read this") == nil)
        turn.speaking = true
        let quiet = Data(#"{"answers":{"action":{"choice":"listen","confidence":1}}}"#.utf8), goes = ScriptedBrain([], early: [[Step(.key("tab"))]])
        #expect(try await DecisionBrain(send: { _ in quiet }, fallback: goes, appNames: [], tuning: Tuning("listfirst=0")).next(turn, shot: shot).map(\.move) == [.key("tab")])
        for joined in [true, false] {
            let count = Mutex(0), writer = ScriptedBrain([], early: [[Step(.done("written"))]], hold: joined), pick = pick
            let brain = DecisionBrain(send: { data in
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]), state = String(describing: body["state"] ?? "")
                #expect(state.contains("open the first one") && state.contains("as part of the same request"))
                count.withLock { $0 += 1 }; return pick
            }, fallback: writer, appNames: [], tuning: Tuning("listfirst=0,joined=\(joined ? 1 : 0)"))
            let steps = try await brain.next(turn, shot: shot).map(\.move)
            #expect(steps == (joined ? [.key("escape")] : [.done("written")]) && count.withLock { $0 } == (joined ? 1 : 0))
        }
    }

    @Test func aStalledPickerCannotHoldOrReplaceAReadyWriter() async throws {
        let commands = [Step(.type("once")), Step(.done(""))]
        let writer = ScriptedBrain([commands]), marks = Marks()
        let brain = DecisionBrain(send: { [pick] _ in
            do { try await Task.sleep(for: .seconds(3)) } catch { return pick }
            return pick
        }, fallback: writer, appNames: [])
        let began = Marks.now
        let result = try await Marks.$current.withValue(marks) { try await brain.next(request, shot: shot) }
        #expect(result == commands && Marks.now - began < 0.5)
        #expect(await writer.turns.count == 1)
        let attempt = try #require(marks.attempts.first)
        #expect(attempt.terminal == .canceled && attempt.won == false && (attempt.blockedMs ?? 999) < 250)
    }

    @Test func cancellingDuringHeadStartDoesNotSendAWriterRequest() async throws {
        let writer = ScriptedBrain([]), entered = AsyncStream<Void>.makeStream()
        let brain = DecisionBrain(send: { [pick] _ in
            entered.continuation.finish()
            try await Task.sleep(for: .seconds(3))
            return pick
        }, fallback: writer, appNames: [])
        let partial = Turn(request: "continue", speaking: true, earlier: [], done: [], app: "")
        let task = Task { try await brain.next(partial, shot: shot) }
        for await _ in entered.stream {}
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await writer.turns.isEmpty)
    }

    @Test func writerFailureDoesNotDiscardAValidPickerResponse() async throws {
        struct Broken: Brain {
            let started: AsyncStream<Void>.Continuation
            func next(_ turn: Turn, shot: Shot) async throws -> [Step] { started.finish(); throw URLError(.badServerResponse) }
        }
        let gate = AsyncStream<Void>.makeStream()
        let brain = DecisionBrain(send: { [pick] _ in
            for await _ in gate.stream {}
            return pick
        }, fallback: Broken(started: gate.continuation), appNames: [])
        #expect(try await brain.next(request, shot: shot) == [Step(.key("escape"))])
    }
}

private actor AlternatingWriter: Brain {
    let writeFirst: Bool
    var asks = [Int]()
    init(writeFirst: Bool) { self.writeFirst = writeFirst }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let index = turn.done.count
        asks.append(index)
        if index.isMultiple(of: 2) != writeFirst { return [Step(.key("loser"))] }
        var steps = [Step.typed("dra", more: true), Step.typed("ft")]
        if index == 2 { steps.append(Step(.done(""))) }
        return steps
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: [true, false])
    func modelsAlternateInOneRequestAndReobserveEachTarget(writeFirst: Bool) async throws {
        let writer = AlternatingWriter(writeFirst: writeFirst), captures = Mutex(0), sent = Mutex(0)
        let pair = DecisionBrain(send: { data in
            let index = sent.withLock { $0 += 1; return $0 - 1 }
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((payload["state"] as? [Any])?.first as? String)
            let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            #expect(fields["userRequest"] as? String == "finish the workflow")
            #expect((fields["stepResults"] as? [String])?.count == index)
            let questions = try #require(payload["questions"] as? [String: [String: Any]])
            #expect(questions["next"] != nil && questions["control"] != nil)
            if index.isMultiple(of: 2) == writeFirst {
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1},"next":{"choice":"screen","confidence":1}}}"#.utf8)
            }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"control":{"choice":"c0","confidence":0.95},"last":{"noul":\#(index == 2 ? 1 : 0)}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0,listfirst=0"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: pair, hands: hands, eyes: {
            let index = captures.withLock { $0 += 1; return $0 - 1 }
            var frame = shot, window = WindowControls()
            window.items = [.init(kind: "Button", name: "Next", point: CGPoint(x: 400 + 100 * index, y: 250))]
            frame.controls = [window]
            return frame
        }, calm: { _, _ in }, rounds: 4, status: { log.states.append($0) })
        run.submit("finish the workflow")
        await wait { log.ended }
        #expect(log.states.last == .finished(""))
        #expect(captures.withLock { $0 } == 3 && sent.withLock { $0 } == 3)
        let expected = (0...2).flatMap { i -> [Move] in
            if i.isMultiple(of: 2) == writeFirst { return [.type("dra"), .type("ft")] }
            return [.click(CGPoint(x: 400 + 100 * i, y: 250), right: false, count: 1)]
        }
        #expect(hands.moves == expected)
        let asks = await writer.asks
        #expect(!asks.contains(writeFirst ? 1 : 2))
        #expect(asks.contains(writeFirst ? 0 : 1))
        if writeFirst { #expect(asks == [0, 2]) }
    }

    @Test func uncertainBoxesCanUseAConfidentControlButNotAGuess() async throws {
        var frame = shot, list = WindowControls()
        let target = CGPoint(x: 720, y: 430)
        list.items = [.init(kind: "Button", name: "Continue", point: target)]
        frame.controls = [list]
        for (id, score, usable) in [("c0", 0.9, true), ("c0", 0.2, false), ("none", 1.0, false), ("c9", 1.0, false)] {
            let picker = DecisionBrain(send: { _ in
                Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"box":{"left":0,"top":0,"right":0.1,"bottom":0.1},"confidence":0.1},"control":{"choice":"\#(id)","confidence":\#(score)}}}"#.utf8)
            }, fallback: nil, appNames: [])
            let moves = try await picker.quick(request, shot: frame)?.map(\.move)
            #expect(moves == (usable ? [.click(target, right: false, count: 1)] : nil))
        }
    }

    @Test func forecastsDoNotCarryThroughRecoveryOrAnUncertainDecision() async throws {
        let writer = ScriptedBrain([[Step(.type("a"))], [Step(.type("b"))]])
        let count = Mutex(0)
        let brain = DecisionBrain(send: { _ in
            let i = count.withLock { $0 += 1; return $0 }
            if i == 2 { try await Task.sleep(for: .seconds(2)) }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":0.15},"next":{"choice":"screen","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [])
        #expect(try await brain.next(request, shot: shot) == [Step(.type("a"))])
        var recovering = request
        recovering.pickerFirstLook = true; recovering.recovering = true; recovering.done = ["FAILED: no effect"]
        let start = Marks.now
        #expect(try await brain.next(recovering, shot: shot) == [Step(.type("b"))])
        #expect(Marks.now - start < 0.5)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: ["back", "cmd+[", "forward"])
    func navigationKeepsTheWriterEvenWithAnonymousClicksAndAScreenForecast(key: String) async throws {
        let first = Move.click(CGPoint(x: 580, y: 650), right: false, count: 1)
        let writer = ScriptedBrain([[Step(first)], [Step(.key(key))], [Step(.wait(0))], [Step(.done("checked"))]])
        let picks = Mutex([[String]]()), captures = Mutex(0)
        let brain = DecisionBrain(send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            let look = picks.withLock { $0.append(fields["viewsBeforeSteps"] as? [String] ?? []); return $0.count }
            if look == 1 || look == 3 {
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1},"next":{"choice":"screen","confidence":1}}}"#.utf8)
            }
            if look == 2 {
                return Data(#"""
                {"answers":{"action":{"choice":"click","confidence":1},"next":{"choice":"screen","confidence":1},
                "source":{"box":{"left":0.7,"top":0.4,"right":0.8,"bottom":0.6},"confidence":1}}}
                """#.utf8)
            }
            // A new race here would reopen the very first target.
            return Data(#"""
            {"answers":{"action":{"choice":"click","confidence":1},"last":{"noul":1},
            "source":{"box":{"left":0.2,"top":0.4,"right":0.3,"bottom":0.6},"confidence":1}}}
            """#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: brain, hands: hands, eyes: {
            captures.withLock { $0 += 1 }; return shot
        }, calm: { _, _ in }, rounds: 6, status: { log.states.append($0) })
        run.submit("check the item and return")
        await wait { log.ended }
        #expect(log.states.last == .finished("checked"))
        #expect(hands.moves == [first, .click(CGPoint(x: 1541, y: 651), right: false, count: 1), .key(key), .wait(0)])
        #expect(captures.withLock { $0 } == 5)
        let views = picks.withLock { $0 }
        let turns = await writer.turns
        #expect(views.map(\.count) == [0, 1, 2])
        #expect(views.last == ["1. click at 25% across, 50% down", "2. click at 75% across, 50% down"])
        #expect(turns.last?.actionViews == views.last)
        #expect(turns.map(\.writerContinuation) == [false, false, true, true])
        #expect(turns.last?.text.contains("key " + key) == true)
    }

    @MainActor @Test func returningByClickUsesTheWriterWithoutBlockingAnIntentionalRepeatOrLeakingToAnotherRequest() async throws {
        let point = CGPoint(x: 500, y: 400)
        let click = Move.click(point, right: false, count: 1)
        let writer = ScriptedBrain([[Step(click), Step(.done("again"))]])
        let picks = Mutex([String]()), captures = Mutex(0)
        let brain = DecisionBrain(send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            let look = picks.withLock { $0.append(state); return $0.count }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"control":{"choice":"c0","confidence":1},"last":{"noul":\#(look >= 3 ? 1 : 0)}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1,listfirst=0"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: brain, hands: hands, eyes: {
            let look = captures.withLock { $0 += 1; return $0 }
            var picture = shot
            let window = WindowKey(pid: 42, id: 9, bounds: picture.bounds)
            picture.windows = [window]
            let title = look == 2 ? "Detail" : look > 3 ? "New view" : "Index"
            let label = look == 2 ? "Close" : look > 3 ? "Current" : "Blue item"
            let item = WindowControls.Item(kind: "Button", name: label, point: point)
            picture.controls = [WindowControls(window: window, receivesKeys: true, title: title, items: [item])]
            return picture
        }, calm: { _, _ in }, rounds: 4, status: { log.states.append($0) })
        run.submit("open it, return and open it again")
        await wait { log.ended }
        #expect(log.states.last == .finished("again"))
        #expect(hands.moves == [click, click, click])
        let turn = try #require(await writer.turns.last)
        #expect(turn.writerContinuation && turn.actionViews.count == 2)
        #expect(turn.actionViews.first?.contains("Blue item") == true && turn.text.contains("Detail"))
        #expect(run.memory.recent.first?.steps.joined().contains("Blue item") == false)
        log.states.removeAll()
        run.submit("click the current control")
        await wait { log.ended }
        #expect(log.states.last == .finished(""))
        let states = picks.withLock { $0 }
        #expect(states.count == 3)
        #expect(states.last?.contains("viewsBeforeSteps") == false && states.last?.contains("Blue item") == false)
    }
}

@Suite struct DecisionActionTests {
    private static let turn = Turn(request: "Open https://example.org/catalog?item=2 in Editor", earlier: [], done: ["first"], app: "")
    private static let frame: Shot = {
        var frame = shot
        let item = WindowControls.Item(kind: "Button", name: "Folder", point: CGPoint(x: 500, y: 450), bounds: CGRect(x: 400, y: 400, width: 200, height: 100))
        frame.controls = [WindowControls(items: [item])]
        return frame
    }()

    private func choose(_ action: String, model: DecisionModel, extra: [String: String] = [:], turn: Turn = Self.turn, tune: String = "",
                        undo: Double? = nil) async throws -> [Step]? {
        let picker = DecisionBrain(model, send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(body["model"] as? String == model.id)
            let questions = try #require(body["questions"] as? [String: [String: Any]])
            let criteria = try #require(questions["action"]?["criteria"] as? [String: String])
            #expect((criteria["listen"] != nil) == (turn.speaking && tune.isEmpty) && (questions["undo"] != nil) == tune.isEmpty)
            if turn.speaking, !tune.isEmpty {
                #expect(Set(criteria.keys) == Set(DecisionActions.early.keys).union(["open_app"]))
                #expect(questions["key"] == nil && questions["modifiers"] == nil && questions["url"] == nil)
            } else { #expect(criteria[action] != nil && (criteria["done"] != nil) == !turn.speaking) }
            var answers: [String: Any] = ["action": ["choice": action, "confidence": action == "listen" ? 0.4 : 1]]
            if let undo { answers["undo"] = ["noul": undo] }
            for (name, value) in extra {
                let options = try #require(questions[name]?["criteria"] as? [String: String])
                let id = try #require(options.first { $0.value == value || $0.key == value }?.key)
                answers[name] = ["choice": id, "confidence": 1]
            }
            if model.supportsBoxes {
                answers["source"] = ["box": ["left": 0.25, "top": 0.25, "right": 0.75, "bottom": 0.75], "confidence": 1]
            } else { answers["source"] = ["choice": "c0", "confidence": 1] }
            return try JSONSerialization.data(withJSONObject: ["answers": answers])
        }, fallback: nil, appNames: ["Editor"], tuning: Tuning(tune))
        return try await picker.quick(turn, shot: Self.frame)
    }

    @Test func compatibleModelIDsUseTheSharedProtocol() throws {
        #expect(DecisionModel(rawValue: "google/gemini-decision-2") == .gemini)
        #expect(DecisionModel.selected("gpt", picker: "gemini-decision-2", hasKey: true, signedIn: true) == .gemini)
        #expect(DecisionModel(rawValue: "https://example.org") == nil)
        #expect(DecisionModel(rawValue: "model:Example/name") == nil)
        let other = try #require(DecisionModel(rawValue: "provider/screen-reader"))
        #expect(other.route == .decision && other.id == "provider/screen-reader")
        #expect(DecisionModel.selected("gpt", picker: other.rawValue, hasKey: false, signedIn: true) == nil)
        #expect(DecisionModel.selected("gpt", picker: other.rawValue, hasKey: true, signedIn: true) == other)
    }

    @Test func namedKeysAndShortcutsResolveToMacBindings() async throws {
        let pairs = ["back": "cmd+[", "forward": "cmd+]", "refresh": "cmd+r", "reopen_tab": "cmd+shift+t", "close_tab": "cmd+w", "next_tab": "ctrl+tab",
                     "minimize": "cmd+m", "fullscreen": "ctrl+cmd+f", "zoom_in": "cmd+=", "zoom_out": "cmd+-", "zoom_reset": "cmd+0",
                     "top": "cmd+up", "bottom": "cmd+down", "play_pause": "space", "seek_back": "left", "seek_forward": "right"]
        for (name, binding) in pairs { #expect(KeyCombo(name) == KeyCombo(binding) && KeyCombo(name) != nil) }
        for name in DecisionActions.shortcuts.keys {
            #expect(KeyCombo(name) != nil)
            var expected = Step(.key(name))
            expected.decisionFollowup = name == "back" || name == "forward"
            #expect(try await choose(name, model: .gemini) == [expected])
        }
    }

    @Test(arguments: DecisionModel.allCases)
    func sharedParametersAndTargeting(model: DecisionModel) async throws {
        let at = model.supportsBoxes ? shot.point(480, 300) : CGPoint(x: 500, y: 450)
        #expect(try await choose("hover", model: model)?.first?.move == .hover(at))
        let scrolls = ["scroll_left": (-9, 0), "scroll_right": (9, 0), "scroll_up": (0, -9), "scroll_down": (0, 9)]
        for (name, ticks) in scrolls {
            let result = try await choose(name, model: model, extra: ["distance": "n9"])
            #expect(result?.first?.move == .scroll(at, dx: ticks.0, dy: ticks.1))
        }
        #expect(try await choose("key", model: model, extra: ["key": "p", "modifiers": "cmd_shift"]) == [Step(.key("cmd+shift+p"))])
        #expect(try await choose("key", model: model) == nil)
        #expect(try await choose("modifier_click", model: model, extra: ["modifiers": "none"]) == nil)
        #expect(try await choose("wait", model: model, extra: ["duration": "ms2000"]) == [Step(.wait(2))])
        let link = try #require(URL(string: "https://example.org/catalog?item=2"))
        #expect(try await choose("open_url", model: model, extra: ["url": "url0"]) == [Step(.openURL(link))])
        #expect(try await choose("open_url", model: model, extra: ["url": "none"]) == nil)
        let operations = ["middle_click": "click", "modifier_click": "click", "long_press": "long", "mouse_down": "down", "right_down": "down",
                          "mouse_up": "up", "right_up": "up", "key_down": "keydown", "key_up": "keyup", "release": "release",
                          "volume_up": "volume", "volume_down": "volume", "mute": "volume", "unmute": "volume"]
        for (action, op) in operations {
            let steps = try await choose(action, model: model, extra: ["duration": "ms1500", "modifiers": "cmd_shift", "key": "shift"])
            guard case .tool(let call) = steps?.first?.move else { Issue.record("Missing input for \(action)"); continue }
            let args = call.arguments
            #expect(call.name == .input && args["op"] as? String == op)
            if ["click", "long", "down"].contains(op) { #expect(try call.point(args["at"]) == at) }
            if action == "modifier_click" { #expect(args["modifiers"] as? String == "cmd+shift") }
            if action == "middle_click" { #expect(args["button"] as? String == "middle") }
            if action == "long_press" { #expect(args["ms"] as? Int == 1500) }
            if op == "volume" { #expect(args["change"] as? String == action) }
            if op == "keydown" || op == "keyup" { #expect(args["key"] as? String == "shift") }
        }
        let region = try await choose("copy_region", model: model)
        guard case .tool(let copy) = region?.first?.move else { Issue.record("Missing screen crop"); return }
        #expect(copy.name == .copyRegion)
        let expected = model.supportsBoxes ? CGRect(x: 580, y: 350, width: 960, height: 600) : CGRect(x: 400, y: 400, width: 200, height: 100)
        #expect(try copy.region() == expected)
        var speaking = Self.turn; speaking.speaking = true
        #expect(try await choose("back", model: model, turn: speaking, tune: "during=0") == nil)
        #expect(try await choose("paste", model: model, turn: speaking, tune: "during=0") == nil)
        // Working while they talk: any listed step may come early, nothing yet is an answer of its own, and what cannot be undone waits.
        let early = try await choose("back", model: model, turn: speaking)
        #expect(early?.map(\.move) == [.key("back")])
        #expect(try await choose("listen", model: model, turn: speaking)?.isEmpty == true)
        #expect(try await choose("hover", model: model, turn: speaking, undo: 0.3)?.isEmpty == true)
        #expect(try await choose("hover", model: model, undo: 0.3) == nil)
        #expect(try await choose("hover", model: model, undo: 0.95)?.count == 1)
    }

    @Test func volumeStepsStayWithinTheOutputRange() {
        #expect(OutputVolume.level(0, raising: false) == 0 && OutputVolume.level(1, raising: true) == 1)
        #expect(OutputVolume.level(0.5, raising: true) == 0.5625 && OutputVolume.level(0.5, raising: false) == 0.4375)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: DecisionModel.allCases)
    func theDecisionModelCanGoBackAndVerifyWithoutTheWriter(model: DecisionModel) async throws {
        let writer = ScriptedBrain([[Step(.key("loser"))]]), sent = Mutex(0), captures = Mutex(0)
        let pair = DecisionBrain(model, send: { data in
            let n = sent.withLock { $0 += 1; return $0 }
            if n == 1 { return Data(#"{"answers":{"action":{"choice":"back","confidence":1},"last":{"noul":1}}}"#.utf8) }
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            #expect(state.contains("key back") && state.contains("followUp"))
            return Data(#"{"answers":{"action":{"choice":"done","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: pair, hands: hands, eyes: { captures.withLock { $0 += 1 }; return shot },
                              calm: { _, _ in }, rounds: 3, status: { log.states.append($0) })
        run.submit("go back")
        await wait { log.ended }
        #expect(log.states.last == .finished("") && hands.moves == [.key("back")])
        #expect(captures.withLock { $0 } == 2 && sent.withLock { $0 } == 2)
        #expect(await writer.turns.isEmpty)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: DecisionModel.allCases)
    func spokenBackSupersedesAnActiveVideoTask(model: DecisionModel) async throws {
        let hands = RecordingHands(), log = Log(), writer = ScriptedBrain([])
        let pending = Mutex(false), count = Mutex(0), looks = Mutex(0)
        let brain = DecisionBrain(model, send: { data in
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((payload["state"] as? [Any])?.first as? String)
            let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            let questions = try #require(payload["questions"] as? [String: [String: Any]])
            let actions = try #require(questions["action"]?["criteria"] as? [String: String])
            let n = count.withLock { $0 += 1; return $0 }
            if n == 1 {
                return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},"control":{"choice":"c0","confidence":1}}}"#.utf8)
            }
            if n == 2 {
                pending.withLock { $0 = true }
                try await Task.sleep(for: .seconds(5))
                throw CancellationError()
            }
            #expect(fields["userRequest"] as? String == "go back")
            #expect((fields["earlierGoalContext"] as? String)?.contains("click the video") == true)
            if n == 3 {
                #expect(actions["done"] == nil && actions["back"] != nil)
                return Data(#"{"answers":{"action":{"choice":"back","confidence":1},"last":{"noul":1}}}"#.utf8)
            }
            #expect(actions["done"] != nil && fields["followUp"] as? String == Turn.verifyNavigation)
            #expect((fields["stepResults"] as? [String])?.last?.contains("key back") == true)
            return Data(#"{"answers":{"action":{"choice":"done","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1,listfirst=0"))
        let at = CGPoint(x: 460, y: 330)
        let run = DirectAgent(brain: brain, hands: hands, eyes: {
            var picture = shot
            let n = looks.withLock { $0 += 1; return $0 }
            let window = WindowKey(pid: 1, id: 7, bounds: shot.bounds)
            picture.windows = [window]
            picture.controls = [WindowControls(window: window, receivesKeys: true, title: n == 2 || n == 3 ? "Player" : "List",
                                               items: [.init(kind: "Link", name: "Video", point: at)])]
            return picture
        }, calm: { _, _ in }, rounds: 5, status: { log.states.append($0) })
        run.ingest(said("click the video"))
        await wait { pending.withLock { $0 } }
        run.ingest(said("go back", at: 4))
        await wait { log.ended }
        #expect(log.states.last == .finished("") && looks.withLock { $0 } == 4)
        #expect(hands.moves == [.click(at, right: false, count: 1), .key("back")])
        #expect(await writer.turns.isEmpty)
    }
}

extension AdaptivePickerTests {
    @Test func delayedDecisionAfterAnUpdate() async throws {
        let writer = ScriptedBrain([[Step(.type("new title"))]])
        let pair = DecisionBrain(.gemini, send: { _ in
            try await Task.sleep(for: .milliseconds(1500))
            return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [])
        var turn = Turn(request: "draft\nUser update: change the title", earlier: [], done: ["1. opened"], app: "")
        turn.update = Turn.Update(previous: "draft", latest: "change the title", boundary: 1)
        let start = Marks.now
        let steps = try await pair.next(turn, shot: shot)
        let elapsed = Marks.ms(Marks.now - start)
        #expect(steps == [Step(.type("new title"))])
        #expect(await writer.turns.count == 1)
        #expect(elapsed < 1300)
        print("Local delayed decision: \(elapsed) ms")
    }
}

// The screen advances on delivered input only. Losing and interrupted replies deliberately contain stale commands.
@MainActor private final class BannerBoard: Acting {
    enum Scenario: String, CaseIterable, Sendable { case complete, redirect, stop, replaceDuringBack }
    nonisolated static let request = "Go back, then go to Canva and make me a banner for my X profile"
    nonisolated static let edit = "Use the title North Star instead"
    static let apply = CGPoint(x: 900, y: 420)
    var target: pid_t?
    var moves = [Move]()
    var screen = "Player"
    var views = [String]()
    func preview(_ point: CGPoint?) {}
    func look() -> Shot {
        views.append(screen)
        var frame = shot
        let window = WindowKey(pid: 1, id: 14, bounds: shot.bounds)
        frame.windows = [window]
        var list = WindowControls(window: window, receivesKeys: true, title: screen)
        if screen == "Preview" { list.items = [.init(kind: "Button", name: "Apply", point: Self.apply)] }
        frame.controls = [list]
        return frame
    }
    func perform(_ move: Move) async throws -> String {
        moves.append(move)
        switch (screen, move) {
        case ("Player", .key("back")): screen = "Library"
        case ("Library", .openApp("Canva")): screen = "Blank banner"
        case ("Library", .key("escape")): screen = "Dismissed"
        case ("Blank banner", .type("Bright Horizon")), ("Blank banner", .type("North Star")): screen = "Preview"
        case ("Preview", .click(Self.apply, right: false, count: 1)): screen = "Applied"
        default: Testing.Issue.record("Unexpected \(move) at \(screen)"); throw Agent.Issue("Wrong step")
        }
        return "sent"
    }
}

private actor BannerWriter: Brain {
    let scenario: BannerBoard.Scenario
    var pending = false, staleReturned = false
    var prompts = [String]()
    init(_ scenario: BannerBoard.Scenario) { self.scenario = scenario }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        guard shot.controls.first?.title == "Blank banner" else {
            try await Task.sleep(for: .seconds(3))
            return [Step(.key("loser"))]
        }
        let prompt = Briefing.request(turn, shot: shot, .pixels)
        prompts.append(prompt)
        if scenario == .redirect || scenario == .stop, prompts.count == 1 {
            pending = true
            do { try await Task.sleep(for: .seconds(5)) } catch { staleReturned = true }
            return [Step(.type("stale")), Step(.done("stale"))]
        }
        if scenario == .redirect {
            #expect(prompt.split(separator: "\n").first?.contains("North Star") == true)
            #expect(prompt.contains("make me a banner") && prompt.contains("open_app Canva"))
        }
        #expect(turn.done.count == 2 && !turn.navigationCheck)
        return [Step(.type(scenario == .redirect ? "North Star" : "Bright Horizon"))]
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: DecisionModel.allCases, BannerBoard.Scenario.allCases)
    fileprivate func compoundTaskWithLateReplies(model: DecisionModel, scenario: BannerBoard.Scenario) async throws {
        let board = BannerBoard(), writer = BannerWriter(scenario), log = Log()
        let checking = Mutex(false), staleReturned = Mutex(false)
        let pair = DecisionBrain(model, send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let text = try #require((body["state"] as? [Any])?.first as? String)
            let state = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let goal = try #require(state["userRequest"] as? String)
            let view = try #require(state["windowControlsInScreenshotPixels"] as? String)
            let steps = try #require(state["stepResults"] as? [String])
            if view.contains("Player") {
                #expect(steps.isEmpty && goal == BannerBoard.request)
                return Data(#"{"answers":{"action":{"choice":"back","confidence":1},"last":{"noul":1}}}"#.utf8)
            }
            if view.contains("Library") {
                #expect(steps.count == 1 && steps[0].contains("key back"))
                if goal == "press escape instead" {
                    #expect(state["followUp"] == nil)
                    return Data(#"{"answers":{"action":{"choice":"escape","confidence":1},"last":{"noul":1}}}"#.utf8)
                }
                #expect(goal == BannerBoard.request && state["followUp"] as? String == Turn.verifyNavigation)
                #expect(Turn.verifyNavigation.contains("only when the whole request is satisfied"))
                if scenario == .replaceDuringBack {
                    checking.withLock { $0 = true }
                    do { try await Task.sleep(for: .seconds(5)) } catch { staleReturned.withLock { $0 = true } }
                }
                return Data(#"{"answers":{"action":{"choice":"open_app","confidence":1},"app":{"choice":"app0"}}}"#.utf8)
            }
            if view.contains("Blank banner") {
                #expect(steps.count == 2 && goal == (state["earlierGoalContext"] == nil ? BannerBoard.request : BannerBoard.edit))
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1},"next":{"choice":"screen","confidence":1}}}"#.utf8)
            }
            #expect(view.contains("Preview") && steps.count == 3)
            return Data(#"""
            {"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},
            "control":{"choice":"c0","confidence":1},"last":{"noul":1}}}
            """#.utf8)
        }, fallback: writer, appNames: ["Canva"], tuning: Tuning("listfirst=0"))
        let run = DirectAgent(brain: pair, hands: board, eyes: { await board.look() }, calm: { _, _ in }, quiet: .milliseconds(5),
                              rounds: 7, status: { log.states.append($0) })
        defer { run.cancel() }
        run.ingest(said(BannerBoard.request))
        if scenario == .replaceDuringBack {
            await wait { checking.withLock { $0 } }
            run.ingest(said("press escape instead", at: 4))
        } else if scenario != .complete {
            await wait { await writer.pending }
            run.ingest(said(scenario == .stop ? "stop" : BannerBoard.edit, at: 4))
        }
        await wait { log.ended }
        #expect(!run.busy)
        if scenario == .replaceDuringBack {
            #expect(staleReturned.withLock { $0 } && board.moves == [.key("back"), .key("escape")])
            #expect(board.views == ["Player", "Library", "Library"] && log.states.last == .finished(""))
            return
        }
        if scenario != .complete { #expect(await writer.staleReturned) }
        let start: [Move] = [.key("back"), .openApp("Canva")]
        if scenario == .stop {
            #expect(log.states.last == .stopped && board.moves == start && board.screen == "Blank banner")
            return
        }
        let title = scenario == .redirect ? "North Star" : "Bright Horizon"
        #expect(board.moves == start + [.type(title), .click(BannerBoard.apply, right: false, count: 1)])
        #expect(log.states.last == .finished("") && board.screen == "Applied")
        #expect(board.views == ["Player", "Library", "Blank banner"] + (scenario == .redirect ? ["Blank banner"] : []) + ["Preview"])
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: ["back", "cmd+[", "forward", "cmd+]"], [true, false])
    func navigationInvalidatesTheRestOfAWriterStream(key: String, quick: Bool) async throws {
        let writer = ScriptedBrain([[Step(.key(key)), Step(.openApp("Early")), Step(.done("premature"))],
                                    [Step(.openApp("Next")), Step(.done("verified"))]])
        let log = Log(), hands = RecordingHands(), events = Mutex([String]())
        let run = DirectAgent(brain: writer, hands: hands, eyes: {
            events.withLock { $0.append("stream") }
            return shot
        }, calm: { _, step in events.withLock { $0.append("settled \(step)") } }, rounds: 2, status: { log.states.append($0) })
        run.quickHistory = quick
        run.recoveryEyes = {
            events.withLock { $0.append("fresh") }
            var destination = shot
            destination.controls = [WindowControls(title: "Destination")]
            return destination
        }
        run.submit("navigate then open the next app")
        await wait { log.ended }
        #expect(log.states.last == .finished("verified"))
        #expect(hands.moves == [.key(key), .openApp("Next")])
        // The page is given its own time to change, then the stream's newest frame shows it; off, the slower picture is taken as before.
        #expect(events.withLock { $0 } == (quick ? ["stream", "settled turn", "stream"] : ["stream", "settled step", "fresh"]))
        let turns = await writer.turns
        #expect(turns.count == 2)
        let followup = try #require(turns.last)
        #expect(followup.navigationCheck && followup.writerContinuation)
        #expect(followup.done.count == 1 && followup.text.contains(Turn.verifyNavigation))
    }

    @Test(arguments: DecisionModel.allCases)
    func fastVisibleDecisionSparesWriterAndHandoffStillWrites(model: DecisionModel) async throws {
        let writer = ScriptedBrain([[Step(.type("draft"))]])
        let count = Mutex(0)
        let pair = DecisionBrain(model, send: { [pick] _ in
            try await Task.sleep(for: .milliseconds(25))
            if count.withLock({ $0 += 1; return $0 }) == 1 { return pick }
            return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0,listfirst=0"))
        var frame = shot
        frame.controls = [WindowControls(items: [.init(kind: "Button", name: "", point: CGPoint(x: 220, y: 120))])]
        #expect(try await pair.next(request, shot: frame) == [Step(.key("escape"))])
        #expect(await writer.turns.isEmpty)
        let start = Marks.now
        #expect(try await pair.next(request, shot: frame) == [Step(.type("draft"))])
        #expect(Marks.now - start < 0.3)
        #expect(await writer.turns.count == 1)
    }

    @Test(arguments: ["focused", "recovery", "screenlead=0", "stalled"])
    func screenLeadDoesNotBlockEditingRecoveryOrFallback(mode: String) async throws {
        let writer = ScriptedBrain([[Step(.type("draft"))]])
        let pair = DecisionBrain(.gemini, send: { [pick] _ in
            try await Task.sleep(for: .seconds(2))
            return pick
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0" + (mode == "screenlead=0" ? "," + mode : "")))
        var turn = request, frame = shot
        turn.recovering = mode == "recovery"
        frame.controls = [WindowControls(receivesKeys: true, items: [
            .init(kind: "Button", name: "", point: CGPoint(x: 150, y: 200)),
            .init(kind: "TextField", name: "", point: CGPoint(x: 200, y: 100), focused: mode == "focused")
        ])]
        let began = Marks.now
        #expect(try await pair.next(turn, shot: frame) == [Step(.type("draft"))])
        let elapsed = Marks.now - began
        if mode == "stalled" { #expect(elapsed >= 0.35 && elapsed < 1) }
        else { #expect(elapsed < 0.3) }
        #expect(await writer.turns.count == 1)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: [true, false])
    func checkClickBeforeLeavingTheCurrentView(address: Bool) async throws {
        let url = try #require(URL(string: "https://example.org"))
        let open: Move = address ? .openURL(url) : .openApp("Editor")
        let click = Move.click(CGPoint(x: 610, y: 150), right: false, count: 1)
        let writer = ScriptedBrain([[Step(click), Step(open), Step(.done("premature"))], [Step(.done("already there"))]])
        let log = Log(), hands = RecordingHands(), fresh = Mutex(0)
        let run = DirectAgent(brain: writer, hands: hands, eyes: { shot }, calm: { _, _ in }, rounds: 2, status: { log.states.append($0) })
        run.recoveryEyes = { fresh.withLock { $0 += 1 }; return shot }
        run.submit("go back and switch to the other view")
        await wait { log.ended }
        #expect(log.states.last == .finished("already there"))
        #expect(fresh.withLock { $0 } == 1 && hands.moves == [click])
        #expect(await writer.turns.last?.done.count == 1)
    }

    @Test func weakClickBoxOutsideAConfidentControlUsesTheControl() async throws {
        let left = CGRect(x: 440, y: 590, width: 260, height: 130)
        let right = CGRect(x: 1410, y: 590, width: 260, height: 130)
        let selected = CGPoint(x: right.midX, y: right.midY)
        var frame = shot
        frame.controls = [WindowControls(items: [
            .init(kind: "Button", name: "A", point: CGPoint(x: left.midX, y: left.midY), bounds: left),
            .init(kind: "Button", name: "B", point: selected, bounds: right)
        ])]
        let wrong = frame.point(240, 300), inside = frame.point(720, 300)
        for (x, box, control, expected) in [(0.25, 0.35, 1.0, selected), (0.25, 0.35, 0.4, wrong),
                                           (0.25, 0.95, 1.0, wrong), (0.75, 0.45, 1.0, inside)] {
            let pair = DecisionBrain(send: { _ in
                Data(#"""
                {"answers":{"action":{"choice":"click","confidence":0.9},"control":{"choice":"c1","confidence":\#(control)},
                "source":{"box":{"left":\#(x - 0.05),"top":0.45,"right":\#(x + 0.05),"bottom":0.55},"confidence":\#(box)}}}
                """#.utf8)
            }, fallback: nil, appNames: [])
            #expect(try await pair.quick(request, shot: frame)?.first?.move == .click(expected, right: false, count: 1))
        }
    }
}

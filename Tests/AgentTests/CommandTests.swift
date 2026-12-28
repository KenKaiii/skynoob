import Foundation
import Synchronization
import CoreGraphics
import Testing
@testable import Agent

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
        var picker = DecisionBrain(send: { _ in
            try await Task.sleep(for: .milliseconds(20))
            return Data(#"{"answers":{"action":{"choice":"escape","confidence":1}}}"#.utf8)
        }, fallback: writer)
        picker.waitForTie = { try await Task.sleep(for: .seconds(2)) }
        var turn = Turn(request: "escape", earlier: [], done: [], app: "")
        turn.liveTyping = true
        #expect(try await picker.next(turn, shot: shot) == [Step(.key("escape"))])
    }
}

@MainActor final class ScreenLog: ScreenWriting {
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
        let calls = Mutex(0), screen = ScreenLog()
        let choice = ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m")
        let chat = try #require(ChatBrain(choice, key: nil) { _ in
            if calls.withLock({ $0 += 1; return $0 == 1 }) {
                writer.yield(#"data: {"choices":[{"delta":{"content":"done Draft"}}]}"#)
                return (200, stream)
            }
            // The other reply comes once the stalled one is on show.
            await wait { await MainActor.run { screen.drafts.contains(.done("Draft")) } }
            return (200, lines([#"data: {"choices":[{"delta":{"content":"done Complete"}}]}"#, "data: [DONE]"]))
        })
        let hedged = HedgedBrain(chat, floor: 0.1)
        for _ in 0..<4 { hedged.learn(0.05) }
        let hands = RecordingHands(), log = Log()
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

import Foundation
import Synchronization
import CoreGraphics
import Testing
@testable import Agent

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

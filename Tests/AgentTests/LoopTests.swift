import Foundation
import CoreGraphics
import Testing
@testable import Agent

import Synchronization

private actor FeedDriver: Driving {
    var offset = 0
    func observe() -> Screen {
        var screen = Screen("Feed", [Control(1, "scroll", "Posts")], revision: UInt64(offset))
        screen.blocks = [Block(text: "Post \(offset)", bounds: .zero, kind: .article)]
        return screen
    }
    func perform(_ action: Action, on screen: Screen) throws {
        guard action == .scroll(1, "down"), screen.revision == offset else { throw Issue("Duplicate or unexpected action") }
        offset += 1
    }
    func verify(after screen: Screen) -> String { "Moved" }
}
@MainActor private final class Replies: Replying {
    var lines = [String]()
    var hold = false
    var interrupted = false
    func speak(_ text: String) async -> Bool {
        lines.append(text)
        while hold && !Task.isCancelled { await Task.yield() }
        return !Task.isCancelled
    }
    func interrupt() { interrupted = true; hold = false }
}

private actor Sink: Driving {
    var frame: Screen
    var actions = [Action]()
    var uncertain = false
    var outage = false
    var verifying = false
    var delay = false
    init(_ frame: Screen) { self.frame = frame }
    func change(_ value: Screen) { frame = value }
    func offline(_ value: Bool) { outage = value }
    func hold() { delay = true }
    func fail() { uncertain = true }
    func observe() throws -> Screen {
        if outage { throw Issue("Offline") }
        return frame
    }
    func perform(_ action: Action, on screen: Screen) throws {
        try Task.checkCancellation()
        #expect(screen.authorized == action)
        actions.append(action)
    }
    func verify(after screen: Screen) async throws -> String {
        verifying = true
        if delay { try await Task.sleep(for: .seconds(3)) }
        if uncertain { throw Issue("No proof") }
        return "Receipt"
    }
}

@MainActor struct LoopTests {
    let base = Screen("Fixture", [Control(72, "scroll", "West"), Control(81, "scroll", "East"), Control(9, "button", "Submit")])
    func say(_ loop: Loop, _ text: String, at start: Double = 0, final: Bool = true) {
        loop.ingest(Revision(range: start..<(start+1), words: [.init(start: start, end: start+1, text: text, final: final)]))
    }
    func make(_ sink: any Driving, _ probe: ModelProbe, delay: Duration = .zero) -> Loop {
        Loop(driver: sink, planner: Planner(model: probe, inventory: { _ in ControlScene() }), stability: delay,
             clarificationDelay: 0, allowsReview: false, continuous: true) { _ in }
    }
    @Test func partialFinalCorrectionsAndSplitFinals() async {
        let seen = Mutex([String]())
        let sink = Sink(base)
        let loop = make(sink, ModelProbe { c in
            seen.withLock { $0.append(c.goal) }
            return c.completed.isEmpty ? c.decision("down", 2) : c.decision("complete")
        }, delay: .milliseconds(30))
        say(loop, "scroll up", final: false)
        await loop.idle()
        #expect(seen.withLock { $0.isEmpty })
        say(loop, "scroll")
        say(loop, "down then read wait stop and cancel", at: 1)
        await loop.idle()
        #expect(seen.withLock { $0 } == Array(repeating: "scroll down then read wait stop and cancel", count: 2))
        #expect(await sink.actions == [.scroll(81, "down")])
        say(loop, "scroll down then read wait stop and cancel", at: 0)
        await loop.idle()
        #expect(await sink.actions.count == 1)
    }
    @Test(arguments: ["stop", "cancel", "wait", "manual", "revision", "escape"])
    func cancellationCannotReachInput(_ signal: String) async throws {
        let entered = Mutex(false)
        let sink = Sink(base)
        let loop = make(sink, ModelProbe { c in
            if !c.completed.isEmpty { return c.decision("complete") }
            if c.goal == "correction" { return c.decision("up", 2) }
            entered.withLock { $0 = true }
            try? await Task.sleep(for: .milliseconds(120))
            return c.decision("down", 1)
        })
        say(loop, "scroll down")
        for _ in 0..<100 where !entered.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
        #expect(entered.withLock { $0 })
        switch signal {
        case "manual": loop.manualInput()
        case "escape": loop.cancel()
        case "revision": say(loop, "correction")
        default: say(loop, signal, final: false)
        }
        if signal != "revision" { say(loop, "late final") }
        await loop.idle()
        try await Task.sleep(for: .milliseconds(20))
        #expect(await sink.actions == (signal == "revision" ? [.scroll(81, "up")] : []))
    }
    @Test(arguments: ["throw", "unsupported", "clarify", "invalid", "missing", "submit", "complete", "wrongEffect", "inspect"])
    func noFallbackOrReviewQueue(_ mode: String) async {
        let sink = Sink(base)
        let calls = Mutex(0)
        let loop = make(sink, ModelProbe(assessment: mode == "wrongEffect" ? .up : nil) { c in
            calls.withLock { $0 += 1 }
            switch mode {
            case "throw": throw PlanningFailure.unavailable
            case "invalid": return c.decision("down", 999)
            case "missing": return c.decision("navigate")
            case "submit": return c.decision("navigate", 3)
            case "wrongEffect": return c.decision("down", 1)
            default: return c.decision(mode)
            }
        })
        say(loop, "Click Submit")
        await loop.idle()
        #expect(calls.withLock { $0 } == 1)
        #expect(await sink.actions.isEmpty)
        #expect(loop.samples.isEmpty && loop.progress != nil)
    }
    @Test func clarifyInContextAndInterruptPlayback() async throws {
        let reply = Replies(); reply.hold = true
        let sink = Sink(base)
        let loop = make(sink, ModelProbe { c in
            if c.goal == "Scroll" { return c.decision("clarify") }
            #expect(c.memory.turns.contains("Scroll"))
            #expect(c.goal == "right one")
            return c.completed.isEmpty ? c.decision("down", 2) : c.decision("complete")
        })
        loop.setReply(reply)
        say(loop, "Scroll")
        for _ in 0..<100 where !loop.speaking { try await Task.sleep(for: .milliseconds(3)) }
        #expect(loop.speaking)
        say(loop, "right one", at: 2, final: false)
        #expect(reply.interrupted)
        #expect(await sink.actions.isEmpty)
        say(loop, "right one", at: 2)
        await loop.idle()
        #expect(await sink.actions == [.scroll(81, "down")])
        #expect(reply.lines.count == 1)
    }
    @Test func synthesizedSpeechAndDelayedEchoAreNotCommands() {
        let gate = SpeechGate()
        gate.mute(true, now: 10); #expect(!gate.accepts(10..<11))
        gate.mute(false, now: 12); #expect(!gate.accepts(11..<12)); #expect(!gate.accepts(12.1..<12.3)); #expect(gate.accepts(13..<14))
    }
    @Test func verifiedStepIsNotCompletionAndTracesStayBound() async {
        let trace = Mutex([TurnTrace.Event]())
        let sink = Sink(base)
        let loop = make(sink, ModelProbe { c in
            #expect(c.goal == "Scroll the two columns")
            switch c.completed.count {
            case 0: return c.decision("down", 2)
            case 1: return c.decision("up", 1)
            default: return c.decision("complete")
            }
        })
        TurnTrace.$sink.withValue({ e in trace.withLock { $0.append(e) } }, operation: { say(loop, "Scroll the two columns") })
        await loop.idle()
        #expect(await sink.actions == [.scroll(81, "down"), .scroll(72, "up")])
        #expect(loop.samples.count == 1)
        let events = trace.withLock { $0 }
        let phases: [TurnTrace.Stage] = [.observe, .model, .result, .policy, .dispatch, .evidence, .replan]
        #expect(events.map(\.stage) == phases + phases + [.observe, .model, .result, .finish])
        #expect(Set(events.map(\.observation)).count == 3)
        for event in events.filter({ $0.stage == .dispatch }) {
            let group = events.filter { $0.observation == event.observation && $0.version == event.version }
            #expect(group.map(\.stage) == phases)
            #expect(group.dropFirst(2).allSatisfy { $0.target == event.target && event.target != 0 })
        }
    }
    @Test func twentyUniqueItemsAcrossNineteenScrolls() async {
        let feed = FeedDriver()
        let loop = make(feed, ModelProbe { c in
            if c.completed.count == 39 { return c.decision("complete") }
            if c.completed.count % 2 == 0 { return c.decision("read", 0, destination: 20) }
            return c.decision("down", 1)
        })
        say(loop, "Read twenty posts")
        await loop.idle()
        #expect(loop.sources.count == 20)
        #expect(Set(loop.sources.map(\.text)).count == 20)
        #expect(await feed.offset == 19)
        #expect(loop.samples.count == 1)
        loop.cancel()
        #expect(loop.answer == nil && loop.sources.isEmpty)
    }
    @Test func noUncertainRetriesOrDependentSteps() async {
        let sink = Sink(base); await sink.fail()
        let loop = make(sink, ModelProbe { $0.decision("down", 1) })
        say(loop, "Scroll twice")
        await loop.idle(); say(loop, "Scroll twice"); await loop.idle()
        #expect(await sink.actions.count == 1)
        #expect(loop.metrics?.stage == .unverified && loop.samples.isEmpty)
    }
    @Test func takeoverDuringVerification() async throws {
        let sink = Sink(base); await sink.hold()
        let loop = make(sink, ModelProbe { $0.decision("down", 1) })
        say(loop, "Scroll twice")
        for _ in 0..<100 where !(await sink.verifying) { try await Task.sleep(for: .milliseconds(2)) }
        loop.manualInput(); say(loop, "Scroll twice"); await loop.idle()
        #expect(await sink.actions.count == 1)
        #expect(loop.samples.isEmpty)
    }
    @Test func windowReplacementAndOutage() async throws {
        let sink = Sink(base)
        var replacement = base
        replacement.key = WindowKey(pid: 4, id: 21, bounds: .zero)
        let new = replacement
        let loop = make(sink, ModelProbe { c in
            await sink.change(new)
            return c.decision("down", 1)
        })
        say(loop, "Scroll down"); await loop.idle()
        #expect(await sink.actions.isEmpty)
        await sink.offline(true); loop.start()
        try await Task.sleep(for: .milliseconds(130))
        say(loop, "Scroll down", at: 2); await sink.offline(false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(await sink.actions.isEmpty)
        loop.cancel()
    }
}

extension LoopTests {
    @Test func postedMoveIsNotAnUnsentRetry() async throws {
        let fixture = try #require(VisualDesktopTests().screen().sight)
        let events = Mutex([CGEventType]())
        let driver = VisualDesktop(io: .init(read: {
            Sight(key: fixture.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [], image: fixture.image, windows: [fixture.key])
        }, matches: { _, _, _ in events.withLock { $0.isEmpty } }, safe: { _, _ in true },
           post: { event, _ in events.withLock { $0.append(event.type) } }, inventory: { _ in .init() }))
        let loop = make(driver, ModelProbe { context in
            var p = context.decision("navigate"); p.picture = .init(source: .init(x: 30, y: 32, support: "tile")); return p
        })
        defer { loop.cancel() }
        say(loop, "Select the tile"); await loop.idle()
        #expect(events.withLock { $0 } == [.mouseMoved]); #expect(loop.samples.isEmpty)
    }
}

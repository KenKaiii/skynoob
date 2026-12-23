import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import Agent

private let frame: Shot = {
    var shot = Shot(jpeg: Data(), width: 960, height: 600, bounds: CGRect(x: 0, y: 0, width: 960, height: 600))
    var list = WindowControls(receivesKeys: true, title: "Window")
    list.items = [.init(kind: "Button", name: "Next", point: CGPoint(x: 200, y: 100), bounds: CGRect(x: 150, y: 80, width: 100, height: 40)),
                  .init(kind: "Button", name: "Other", point: CGPoint(x: 600, y: 100), bounds: CGRect(x: 550, y: 80, width: 100, height: 40))]
    shot.controls = [list]
    return shot
}()
private let target = CGPoint(x: 200, y: 100)
private let pick = #"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},"control":{"choice":"c0","confidence":1},"last":{"noul":0}}}"#

/// Answers each look in turn after its own delay; the last answer repeats.
private actor Writer: Brain {
    private var script: [(delay: Int, reply: [Step])]
    private(set) var asked = 0
    init(after delay: Int = 0, _ reply: [Step]) { script = [(delay, reply)] }
    init(script: [(delay: Int, reply: [Step])]) { self.script = script }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        asked += 1
        let (delay, reply) = script.count > 1 ? script.removeFirst() : script[0]
        try await Task.sleep(for: .milliseconds(delay))
        return reply
    }
}

@MainActor private final class Hands: Acting {
    var moves = [Move]()
    func perform(_ move: Move) async throws -> String { moves.append(move); return "sent" }
}

/// The writer asked together with the decision model, and its plan carried past a step the decision model took first.
@MainActor @Suite struct CarryTests {
    private func click(_ point: CGPoint, right: Bool = false, count: Int = 1) -> Move { .click(point, right: right, count: count) }

    @Test func theWriterIsAskedAtOnceOnAFinishedRequestAndAfterAHeadStartOtherwise() {
        let writer = Writer([])
        func limit(_ setting: String, speaking: Bool = false, carrying: Bool = false) -> Int {
            let pair = DecisionBrain(.gemini, send: { _ in Data() }, fallback: writer, appNames: [], tuning: Tuning(setting))
            var turn = Turn(request: "press next", speaking: speaking, earlier: [], done: [], app: "")
            turn.awaitsCarry = carrying
            return pair.headStartLimit(turn, shot: frame, priority: false)
        }
        #expect(limit("") == 0)
        let relay = limit("together=0")
        #expect(relay > 0 && relay <= 650)
        // Words still arriving, or a plan from the last look still being written: the short head start, never a long hold.
        #expect(limit("", speaking: true) == 550 && limit("beside=0", carrying: true) == relay)
        // `beside`: that look's writer is asked at once as well. Still never while words are arriving.
        #expect(limit("beside=1", carrying: true) == 0 && limit("beside=1", speaking: true, carrying: true) == 550)
        #expect(Tuning().together && Tuning().carry && Tuning().once && Tuning().beside && !Tuning.before.beside)
        let off = Tuning("together=0,carry=0,once=0")
        #expect(!off.together && !off.carry && !off.once)
    }

    @Test func aPlanBeginsWithAStepWhenItIsTheSameActOnTheSameTarget() {
        #expect(click(target).matches(click(CGPoint(x: 245, y: 118)), in: frame))
        #expect(!click(target).matches(click(CGPoint(x: 600, y: 100)), in: frame))
        #expect(!click(target).matches(click(target, right: true), in: frame) && !click(target).matches(click(target, count: 2), in: frame))
        // Where no control is listed only a point close by is the same target.
        let open = CGPoint(x: 400, y: 400)
        #expect(click(open).matches(click(CGPoint(x: 410, y: 405)), in: frame) && !click(open).matches(click(CGPoint(x: 440, y: 400)), in: frame))
        #expect(Move.key("cmd+shift+a").matches(.key("shift+cmd+a"), in: frame) && !Move.key("tab").matches(.key("return"), in: frame))
        #expect(Move.openApp("Notes").matches(.openApp("notes"), in: frame) && !Move.openApp("Notes").matches(.openApp("Mail"), in: frame))
        #expect(Move.scroll(target, dx: 0, dy: 3).matches(.scroll(target, dx: 0, dy: 3), in: frame))
        #expect(!Move.scroll(target, dx: 0, dy: 3).matches(.scroll(target, dx: 0, dy: -3), in: frame))
        // Typing is never taken as agreed: what was typed cannot be told from the command alone.
        #expect(!Move.type("a").matches(.type("a"), in: frame))
        var marked = Step(.key("tab"))
        marked.carried = true
        #expect(marked == Step(.key("tab")))
    }

    @Test func theRestOfTheWritersPlanIsUsedOnlyWhenItBeginsWithTheDecisionModelsStep() async throws {
        let turn = Turn(request: "press next and say so", earlier: [], done: [], app: "")
        let same = Step(click(CGPoint(x: 230, y: 110))), other = Step(click(CGPoint(x: 600, y: 100)))
        let cases: [(String, [Step], [Move], Bool)] = [
            ("", [same, Step(.type("x")), Step(.done("ok"))], [click(target), .type("x"), .done("ok")], true),
            ("", [other, Step(.done("ok"))], [click(target)], false),
            ("carry=0", [same, Step(.done("ok"))], [click(target)], false)]
        for (setting, plan, expected, kept) in cases {
            let marks = Marks()
            let pair = DecisionBrain(.gemini, send: { _ in Data(pick.utf8) }, fallback: Writer(after: 20, plan), appNames: [], tuning: Tuning(setting + ",listfirst=0"))
            let steps = try await Marks.$current.withValue(marks) { try await pair.next(turn, shot: frame) }
            #expect(steps.map(\.move) == expected, "\(setting) \(plan.count)")
            #expect(steps.first?.carried == setting.isEmpty)
            #expect(marks.detail.contains("writer's plan kept") == kept)
            #expect((marks.attempts.first { $0.route == .gpt }?.won == true) == kept || marks.attempts.count < 2)
        }
        // While words are still arriving nothing is carried: an early step stands alone.
        var early = turn
        early.speaking = true
        let pair = DecisionBrain(.gemini, send: { _ in Data(pick.utf8) }, fallback: Writer(after: 20, [same, Step(.done("ok"))]), appNames: [])
        let steps = try await pair.next(early, shot: frame)
        #expect(steps.map(\.move) == [click(target)] && steps.first?.carried == false)
    }

    @Test(arguments: [true, false]) func afterACarriedStepTheLoopLooksAgainAndTakesWhicheverAnswersFirst(writerFirst: Bool) async throws {
        let writer = Writer(after: writerFirst ? 40 : 5_000, [Step(click(target)), Step(.done("from the plan"))])
        let calls = Mutex(0)
        let pair = DecisionBrain(.gemini, send: { _ in
            if calls.withLock({ $0 += 1; return $0 }) == 1 { return Data(pick.utf8) }
            if writerFirst { try await Task.sleep(for: .seconds(5)) }
            return Data(#"{"answers":{"action":{"choice":"done","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [])
        let hands = Hands()
        var status: DirectAgent.Status?
        let agent = DirectAgent(brain: pair, hands: hands, eyes: { frame }, calm: { _, _ in }, rounds: 4, status: { status = $0 })
        defer { agent.cancel() }
        let began = Marks.now
        agent.submit("press next")
        for _ in 0..<600 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(status == .finished(writerFirst ? "from the plan" : ""))
        // The step both models named runs once.
        #expect(hands.moves == [click(target)])
        #expect(Marks.now - began < 2.5)
    }

    /// The kept plan's “done” was written counting on the click. When nothing on the screen changed the writer is asked again instead.
    @Test(arguments: [true, false]) func aKeptPlanIsNotUsedAfterAClickThatChangedNothing(dead: Bool) async throws {
        let writer = Writer(script: [(60, [Step(click(target)), Step(.done("from the plan"))]), (20, [Step(.key("tab")), Step(.done("looked again"))])])
        let pair = DecisionBrain(.gemini, send: { _ in Data(pick.utf8) }, fallback: writer, appNames: [], tuning: Tuning("beside=0,listfirst=0"))
        let hands = Hands()
        var status: DirectAgent.Status?
        let agent = DirectAgent(brain: pair, hands: hands, eyes: { frame }, calm: { _, _ in }, rounds: 4, status: { status = $0 })
        agent.missed = { dead }
        defer { agent.cancel() }
        agent.submit("press next")
        for _ in 0..<600 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(status == .finished(dead ? "looked again" : "from the plan"))
        #expect(hands.moves == (dead ? [click(target), .key("tab")] : [click(target)]))
    }

    // The plan from the picture that showed the target says what is left; the writer's reply to the next picture waits for it, but not for long.
    @Test(arguments: [300, 5_000]) func aKeptPlanIsHeardBeforeAWritersReplyToTheNextPicture(planAfter: Int) async throws {
        let again = click(CGPoint(x: 600, y: 100))
        let writer = Writer(script: [(planAfter, [Step(click(target)), Step(.done("from the plan"))]), (20, [Step(again), Step(.done("second look"))])])
        let calls = Mutex(0)
        let pair = DecisionBrain(.gemini, send: { _ in
            if calls.withLock({ $0 += 1; return $0 }) == 1 { return Data(pick.utf8) }
            return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [])
        let hands = Hands()
        var status: DirectAgent.Status?
        let agent = DirectAgent(brain: pair, hands: hands, eyes: { frame }, calm: { _, _ in }, rounds: 4, status: { status = $0 })
        defer { agent.cancel() }
        let began = Marks.now
        agent.submit("press next")
        for _ in 0..<900 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        let took = Marks.now - began
        if planAfter < 1_000 {
            #expect(status == .finished("from the plan") && hands.moves == [click(target)])
            #expect(took >= 0.3)
        } else {
            #expect(status == .finished("second look") && hands.moves == [click(target), again])
            #expect(took >= 1.5 && took < 4)
        }
    }

    @Test func theWriterIsToldToFinishInTheReplyThatActsUnlessSwitchedOff() {
        for coordinates in [Briefing.Coordinates.pixels, .thousand] {
            #expect(Briefing.instructions(coordinates).contains("do not spend a turn only to check"))
            #expect(Briefing.instructions(coordinates, once: false).contains("as soon as the requested outcome is clear"))
            #expect(Briefing.instructions(coordinates).contains("If a command is meant to reveal the target, end that reply after the command without done."))
        }
    }
}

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
    private(set) var asked = 0, done = [String]()
    init(after delay: Int = 0, _ reply: [Step]) { script = [(delay, reply)] }
    init(script: [(delay: Int, reply: [Step])]) { self.script = script }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        asked += 1; done = turn.done
        let (delay, reply) = script.count > 1 ? script.removeFirst() : script[0]
        try await Task.sleep(for: .milliseconds(delay))
        return reply
    }
}

/// Plans its first step in the pause and is still writing it when they talk on.
private actor Corrected: Brain {
    let first: Step, then: Step
    private(set) var paused = false
    private var released = false
    init(first: Step, then: Step) { self.first = first; self.then = then }
    func release() { released = true }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        if turn.speaking { return [] }
        if turn.request.contains("Alex") { return [then, Step(.done(""))] }
        if turn.request.contains("oh no") { try await Task.sleep(for: .seconds(20)) }
        paused = true
        while !released { try await Task.sleep(for: .milliseconds(2)) }
        return [first]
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
        }, fallback: writer, appNames: [], tuning: Tuning("listfirst=0"))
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
            // One question a look: with two, either could be the first counted here, and the plan was then waited for from the start.
        }, fallback: writer, appNames: [], tuning: Tuning("listfirst=0"))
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

    /// Raced with the real models: “send this one to Sam”, a pause, “oh no wait”, and Sam had been sent it by then.
    @Test(arguments: [0.05, 0.95], [true, false]) func aSendPlannedInAPauseIsNotPressedOnceTheyTalkOn(undo: Double, keeps: Bool) async throws {
        let sam = click(target), alex = click(CGPoint(x: 600, y: 100)), writer = Corrected(first: Step(sam), then: Step(alex))
        let pair = DecisionBrain(.gemini, send: { _ in Data(#"{"answers":{"action":{"choice":"think","confidence":1},"undo":{"noul":\#(undo)}}}"#.utf8) },
                                 fallback: writer, appNames: [], tuning: Tuning("listfirst=0" + (keeps ? "" : ",keeps=0")))
        let hands = Hands()
        let agent = DirectAgent(brain: pair, hands: hands, eyes: { frame }, calm: { _, _ in }, quiet: .milliseconds(5), lull: .milliseconds(40), rounds: 6, status: { _ in })
        agent.during = true
        defer { agent.cancel() }
        func say(_ text: String, final: Bool = false) {
            agent.ingest(Revision(range: 0..<1, words: [], transcript: Fragment(start: 0, end: 1, text: text, final: final)))
        }
        func wait(_ ready: () async -> Bool) async throws { for _ in 0..<400 where !(await ready()) { try await Task.sleep(for: .milliseconds(5)) } }
        say("send this one to Sam")
        try await wait { await writer.paused }
        say("send this one to Sam oh no")
        await writer.release()
        try await Task.sleep(for: .milliseconds(100))
        #expect(hands.moves == (undo > 0.8 || !keeps ? [sam] : []))
        say("send this one to Sam oh no wait send it to Alex", final: true)
        try await wait { hands.moves.last == alex }
        #expect(hands.moves == (undo > 0.8 || !keeps ? [sam, alex] : [alex]))
    }

    @Test func aWholePatternIsAskedForInOneReplyUnlessSwitchedOff() {
        #expect(Briefing.instructions(.pixels).contains("or a whole pattern on a still view") && !Briefing.instructions(.pixels, batch: false).contains("whole pattern"))
        #expect(Briefing.instructions(.pixels, batch: false).contains("up to 6 in one reply, for example click a field, type, key return. After"))
        #expect(Tuning().batch && !Tuning("batch=0").batch && !Tuning.before.batch)
    }

    @Test func theWriterIsToldToFinishInTheReplyThatActsUnlessSwitchedOff() {
        for coordinates in [Briefing.Coordinates.pixels, .thousand] {
            #expect(Briefing.instructions(coordinates).contains("do not spend a turn only to check"))
            #expect(Briefing.instructions(coordinates, once: false).contains("as soon as the requested outcome is clear"))
            #expect(Briefing.instructions(coordinates).contains("If a command is meant to reveal the target, end that reply after the command without done."))
        }
    }
}

/// A click planned from a picture that no longer holds.
@MainActor @Suite struct StrayClickTests {
    private let aimed = Move.click(target, right: false, count: 1), other = Move.click(CGPoint(x: 600, y: 100), right: false, count: 1)

    private func run(_ replies: [[Step]], gone: @escaping @Sendable (Int) -> Bool, dead: Bool = false) async throws -> (moves: [Move], asked: Int, done: [String]) {
        let writer = Writer(script: replies.map { (5, $0) }), hands = Hands(), checks = Mutex(0)
        let agent = DirectAgent(brain: writer, hands: hands, eyes: { frame }, calm: { _, _ in }, rounds: 8, status: { _ in })
        agent.gone = { point, _, _ in point == target && gone(checks.withLock { $0 += 1; return $0 }) }
        agent.missed = { dead }
        defer { agent.cancel() }
        agent.submit("open the first one")
        for _ in 0..<600 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!agent.busy)
        return (hands.moves, await writer.asked, await writer.done)
    }

    /// Neither the click nor anything planned after it goes out; the next picture shows where the thing is now.
    @Test func aClickWhoseTargetHasGoneWaitsForANewLook() async throws {
        let end = Step(.done(""))
        let moved = try await run([[Step(aimed), Step(.key("return")), end], [Step(other), end]], gone: { _ in true })
        #expect(moved.moves == [other] && moved.asked == 2)
        let there = try await run([[Step(aimed), Step(.key("return")), end]], gone: { _ in false })
        #expect(there.moves == [aimed, .key("return")] && there.asked == 1)
    }

    /// A screen that never rests costs two looks and holds up nothing.
    @Test func aTargetThatNeverStandsStillIsClickedAfterTwoNewLooks() async throws {
        let restless = try await run([[Step(aimed), Step(.done(""))]], gone: { _ in true })
        #expect(restless.moves == [aimed] && restless.asked == 3)
    }

    /// Notes being played light up and go dark again: picked again from the new picture, the place is only asked about in the app and by its page.
    @Test func aPlaceThatOnlyKeepsMovingCostsOneNewLook() async throws {
        let writer = Writer(script: Array(repeating: (5, [Step(aimed), Step(other), Step(.done(""))]), count: 4)), hands = Hands(), asked = Mutex([Bool]())
        let agent = DirectAgent(brain: writer, hands: hands, eyes: { frame }, calm: { _, _ in }, rounds: 8, status: { _ in })
        agent.gone = { _, _, first in asked.withLock { $0.append(first) }; return first }
        defer { agent.cancel() }
        agent.submit("fill both")
        for _ in 0..<600 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves == [aimed, other] && asked.withLock { $0 } == [true, false, false])
        #expect(await writer.asked == 2)
    }

    @Test func aPageThatMakesASoundIsStillThatPage() {
        let page = "Song - Browser", loud = "Song - Audio playing - Browser"
        #expect(WindowControls.samePage(page, page) && WindowControls.samePage(page, loud) && WindowControls.samePage(loud, page))
        #expect(WindowControls.samePage("A - B - Browser - Work", "A - B - Audio playing - Browser - Work"))
        // Another page whose title ends or begins alike.
        #expect(!WindowControls.samePage("Videos - Browser", "Glass Mountains - Videos - Browser") && !WindowControls.samePage(page, "Other - Browser"))
        #expect(!WindowControls.samePage("Song", "Song - Browser") && !WindowControls.samePage(page, "Song - Audio playing - Two - Browser"))
    }

    /// Opening something slow: nothing had changed when the next picture was taken, so the same click is planned again, and by then it would land on what opened.
    @Test func aClickIsNotRepeatedOnWhatItOpened() async throws {
        let late = try await run([[Step(aimed)], [Step(aimed)], [Step(.key("tab")), Step(.done(""))]], gone: { $0 > 1 }, dead: true)
        #expect(late.moves == [aimed, .key("tab")])
        // What was said of the first click by then is put right.
        #expect(late.done.count == 1 && late.done.first?.contains("changed a moment later") == true && late.done.first?.contains("nothing on the screen") == false)
    }

    /// The page came in while the question about the old one was out: it is asked again at once, once for each step, and the old answer is not used.
    @Test func aQuestionAboutAPageThatHasGoneIsAskedAgainAtOnce() async throws {
        let writer = Writer(script: [(5, [Step(aimed)]), (3_000, [Step(aimed)]), (60, [Step(.key("tab")), Step(.done(""))])]), hands = Hands()
        let agent = DirectAgent(brain: writer, hands: hands, eyes: { frame }, calm: { _, _ in }, rounds: 8, status: { _ in })
        agent.turned = { _ in true }
        defer { agent.cancel() }
        let began = Marks.now
        agent.submit("open the first one")
        for _ in 0..<600 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves == [aimed, .key("tab")] && Marks.now - began < 2.5)
        #expect(await writer.asked == 3)
    }

    /// “It did not open” is not said once it has.
    @Test(arguments: [true, false]) func wordsAboutAClickThatDidNothingAreCheckedWhenSomethingCameOfIt(opened: Bool) async throws {
        let writer = Writer(script: [(5, [Step(aimed)]), (60, [Step(.done("It did not open."))]), (5, [Step(.done("Open."))])]), hands = Hands()
        let status = Mutex<DirectAgent.Status?>(nil)
        let agent = DirectAgent(brain: writer, hands: hands, eyes: { frame }, calm: { _, _ in }, rounds: 8, status: { new in status.withLock { $0 = new } })
        agent.seesThrough = false
        // It opens once the second question is out.
        agent.missed = { if opened { await writer.asked < 2 } else { true } }
        defer { agent.cancel() }
        agent.submit("open the first one")
        for _ in 0..<600 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(status.withLock { $0 } == .finished(opened ? "Open." : "It did not open."))
    }

    @Test func aPlaceIsGoneByTheAppsOwnWordOrBecauseThePageIsAnotherOne() {
        func lost(_ held: Bool?, _ share: Double, elsewhere: Bool = false, first: Bool = true, restless: Bool = false) -> Bool {
            Eyes.lost(held: held, share: share, elsewhere: elsewhere, first: first, restless: restless)
        }
        #expect(!lost(true, 1, elsewhere: true) && lost(false, 0.04))
        #expect(lost(nil, 0.5) && !lost(nil, 0.05, elsewhere: true))
        // Pausing a video that is playing goes ahead; the same place on another page does not.
        #expect(!lost(nil, 1, restless: true) && lost(nil, 1, elsewhere: true, restless: true))
        // What an earlier step of the same plan did to the place was counted on.
        #expect(!lost(nil, 1, first: false))
        #expect(Tuning().aim && Tuning().renew && !Tuning("aim=0,renew=0").aim && !Tuning("aim=0,renew=0").renew && !Tuning.before.aim && !Tuning.before.renew)
    }

    @Test func onlyThePlaceAskedAboutIsCompared() {
        let display = CGRect(x: 0, y: 0, width: 400, height: 200), blank = [UInt8](repeating: 240, count: 100 * 50)
        var cells = blank
        for row in 10..<20 { for column in 20..<40 { cells[row * 100 + column] = 20 } }
        let before = Sketch(columns: 100, cells: blank), now = Sketch(columns: 100, cells: cells)
        let whole = before.difference(to: now, in: CGRect(x: 80, y: 40, width: 80, height: 40), of: display)
        #expect(whole?.cells == 200 && whole?.share == 1)
        #expect(before.difference(to: now, in: CGRect(x: 200, y: 40, width: 80, height: 40), of: display)?.cells == 0)
        #expect(before.difference(to: Sketch(columns: 50, cells: blank), in: display, of: display) == nil)
        #expect(before.difference(to: now, in: CGRect(x: 900, y: 0, width: 10, height: 10), of: display) == nil)
    }
}

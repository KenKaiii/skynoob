import AppKit
import Synchronization
import Testing
@testable import Agent

private actor Writer: Brain {
    private(set) var turns = [Turn]()
    private var replies: [[Step]]
    init(_ replies: [[Step]]) { self.replies = replies }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append(turn)
        return replies.isEmpty ? [Step(.done(""))] : replies.removeFirst()
    }
}

/// Writes its answers out as a model does: most of the words first, and the whole of them a moment later.
private struct Drafter: Brain {
    let writer: Writer
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] { try await writer.next(turn, shot: shot) }
    func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        for step in try await next(turn, shot: shot) {
            if case .done(let words, _) = step.move, !words.isEmpty {
                var draft = Step(.done(String(words.dropLast(2)))); draft.isDraft = true
                await each(draft)
                try await Task.sleep(for: .milliseconds(40))
            }
            await each(step)
        }
    }
}

@MainActor private final class Hand: Acting {
    var moves = [Move](), refuse = false, target: pid_t?, stall: Move?
    func perform(_ move: Move) async throws -> String {
        moves.append(move)
        if refuse { throw Issue("Nothing there: “their words”") }
        if move == stall { try await Task.sleep(for: .seconds(30)) }
        return "sent"
    }
}

@MainActor private final class InkRecorder: ScreenWriting {
    var answers = [String](), drafts = [String]()
    var inventory: String { "" }
    func apply(_ command: Ink, over windows: [WindowKey], from picture: Shot?) throws {}
    func draft(_ move: Move?, on display: CGRect, over windows: [WindowKey], from picture: Shot?) { if case .done(let words, _) = move { drafts.append(words) } }
    func answer(_ text: String, on display: CGRect, near point: CGPoint?, asking: Bool) { if !text.isEmpty { answers.append(text) } }
    func resetReply() {}
    func clear() {}
}

@MainActor private final class Reads: Seeker {
    var places = [CGPoint]()
    func seek(_ text: String, at point: CGPoint, scroll: @MainActor (Move) async throws -> String) async throws -> String { "" }
    func read(_ screens: Int, at point: CGPoint, scroll: @MainActor (Move) async throws -> String) async throws -> String {
        places.append(point)
        return "went down through \(screens) screens"
    }
}

@Suite(.serialized) @MainActor final class WholeJobTests {
    private let hands = Hand(), memory = SessionMemory()
    private var answers = [String]()

    private func agent(_ brain: any Brain, whole: Bool = true) -> DirectAgent {
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { Shot(jpeg: Data(), width: 100, height: 100, bounds: .zero) },
                                calm: { _, _ in }, rounds: 12, status: { [self] in if case .finished(let text) = $0 { answers.append(text) } })
        agent.memory = memory
        agent.seesThrough = whole
        return agent
    }
    private func run(_ agent: DirectAgent, _ request: String) async throws {
        agent.submit(request)
        for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!agent.busy)
    }

    @Test func aDoneThatOnlyReportsProgressIsCheckedAndTheWorkGoesOn() async throws {
        let update = Step(.done("I stopped. The review isn’t finished."))
        let brain = Writer([[Step(.key("tab"))], [update], [Step(.key("return"))], [update], [Step(.key("down"))], [Step(.done("All 16 reviewed"))], [Step(.done(""))]])
        try await run(agent(brain), "review them all")
        #expect(hands.moves == [.key("tab"), .key("return"), .key("down")] && answers == ["All 16 reviewed"])
        let turns = await brain.turns
        #expect(turns.count == 7 && turns[2].writerContinuation && turns[2].done.last?.contains("ends the whole job") == true)
        // Off, the first report ended it.
        hands.moves = []; answers = []
        try await run(agent(Writer([[Step(.key("tab"))], [update], [Step(.key("return"))]]), whole: false), "review them all")
        #expect(hands.moves == [.key("tab")] && answers == ["I stopped. The review isn’t finished."])
    }

    /// The owner: “if you stop, it should tell us its confused, like what to do, not just stop”.
    @Test func endingWithNothingDoneOrSaidIsAskedAboutOnce() async throws {
        let lost = "Which page do you mean?"
        for (second, on, answer, looks) in [(lost, true, lost, 2), ("", true, "", 2), (lost, false, "", 1)] {
            let brain = Writer([[Step(.done(""))], [Step(.done(second))]]), agent = agent(brain)
            agent.saysWhy = on; agent.memory = SessionMemory(); answers = []
            try await run(agent, "fix that one")
            let turns = await brain.turns
            #expect(turns.count == looks && answers == [answer])
            #expect(turns.last?.done.last?.contains("you just stopped") == (on ? true : nil))
        }
    }

    private func stuck(_ words: String) -> Step { var step = Step(.done(words)); step.stuck = true; return step }

    /// A job is closed as finished, or it stays open with what is left and why.
    @Test func aStuckJobSaysWhyStaysOpenAndIsTakenUpAgain() async throws {
        let why = "2 replies are left: the reply box would not open."
        let brain = Writer([[Step(.key("tab"))], [stuck(why)], [Step(.done(""))], [Step(.resume(""))], [Step(.key("return")), Step(.done(""))], [Step(.done(""))]])
        let agent = agent(brain)
        var ends = [String]()
        agent.record = { ends.append($0.outcome) }
        try await run(agent, "reply to all of them")
        // It is asked for another way once, and a bare done after that does not swallow the reason.
        #expect(await brain.turns.last?.done.last?.contains("if there is another way") == true)
        let job = try #require(memory.recent.first)
        #expect(answers == [why] && ends == ["stuck"] && job.outcome == "stuck" && job.reply == why && memory.workItems.map(\.state) == [.paused])
        try await run(agent, "go on then")
        #expect(hands.moves == [.key("tab"), .key("return")] && memory.recent.first?.id == job.id && memory.workItems.isEmpty && ends.last == "finished")
    }

    @Test func stuckFindsAnotherWayOrGivesAReason() async throws {
        let other = Writer([[Step(.key("tab"))], [stuck("The menu is gone.")], [Step(.key("return"))], [Step(.done("Sent"))], [Step(.done(""))]])
        try await run(agent(other), "send it")
        #expect(hands.moves == [.key("tab"), .key("return")] && answers == ["Sent"] && memory.workItems.isEmpty)
        // Without a reason it is asked for one, once; they are told something either way.
        for (second, told) in [("I can’t tell which file you mean.", "I can’t tell which file you mean."), ("", "I got stuck and couldn’t finish this.")] {
            answers = []
            let bare = Writer([[stuck("")], [stuck(second)], [stuck(second)]]), agent = agent(bare)
            agent.memory = SessionMemory()
            try await run(agent, "open that file")
            #expect(answers == [told] && agent.memory.recent.first?.outcome == "stuck")
            #expect(await bare.turns[1].done.last?.contains("what is left and why") == true)
        }
    }

    @Test func stuckIsReadLikeDoneWithItsReason() async throws {
        let shot = Shot(jpeg: Data(), width: 100, height: 100, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let line = try #require(Reply.line("stuck @20,30 The page is gone", shot: shot))
        #expect(line.stuck && line.move == .done("The page is gone", near: shot.point(20, 30)) && line.kind == "stuck")
        #expect(try Reply.steps(#"{"actions":[{"do":"stuck","say":"No access"}]}"#, shot: shot).map(\.stuck) == [true])
        #expect(Reply.line("done All sent", shot: shot)?.stuck == false && Reply.draft("stuck It is go", shot: shot) == nil)
    }

    @Test func endingInSilenceAfterAFailedStepIsAskedAboutOnce() async throws {
        hands.refuse = true
        let brain = Writer([[Step(.key("tab"))], [Step(.done(""))], [Step(.done("The menu would not open."))]])
        try await run(agent(brain), "open the menu")
        #expect(answers == ["The menu would not open."])
        #expect(await brain.turns.last?.done.last?.contains("say what is left and why") == true)
    }

    /// The owner's log: asked what makes an account worth following, answered, and asked the same again two steps later.
    @Test func anAnswerStaysBesideItsQuestionForTheRestOfTheJob() async throws {
        for on in [true, false] {
            let brain = Writer([[Step(.confirm("Whom should I unfollow?"))], [Step(.key("tab"))], [Step(.confirm("Unfollow Bo?"))], [Step(.key("down"))], [Step(.done("ok"))]])
            let agent = agent(brain)
            agent.saysWhy = on; agent.memory = SessionMemory()
            agent.submit("go through them")
            for reply in ["the inactive ones", "yes"] {
                for _ in 0..<400 where !agent.questioning { try await Task.sleep(for: .milliseconds(5)) }
                agent.submit(reply)
            }
            for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
            let turns = await brain.turns
            #expect(turns[1].answer == "the inactive ones" && turns[2].answer == nil && turns[3].answer == "yes")
            #expect(turns[2].done.first?.contains("Whom should I unfollow?” → they answered “the inactive ones”") == on)
            #expect(turns.last?.done.contains { $0.contains("Unfollow Bo?” → they answered “yes”") } == on)
            #expect(agent.memory.recent.first?.steps.first?.contains("the inactive ones") == on)
        }
    }

    /// Four of the owner's requests ended because they used the app while a question about it was on show.
    @Test func aQuestionStaysOpenWhileTheyUseTheAppThemselves() async throws {
        for keeps in [true, false] {
            hands.moves = []; hands.target = 51
            let brain = Writer([[Step(.key("tab"))], [Step(.confirm("Which Sam?"))], [Step(.key("down"))], [Step(.done("ok"))]]), agent = agent(brain)
            agent.keepsWork = keeps; agent.memory = SessionMemory()
            agent.submit("write to Sam")
            for _ in 0..<400 where !agent.questioning { try await Task.sleep(for: .milliseconds(5)) }
            agent.takeOver(in: 51)
            #expect(agent.questioning == keeps && agent.busy == keeps)
            guard keeps else { continue }
            agent.submit("Sam Lee")
            for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
            #expect(await brain.turns[2].answer == "Sam Lee" && hands.moves == [.key("tab"), .key("down")])
            // With its hands in the app it still lets go at once.
            let busy = self.agent(Writer([[Step(.key("tab")), Step(.wait(60))]]))
            busy.submit("press tab")
            for _ in 0..<400 where !busy.sleeping { try await Task.sleep(for: .milliseconds(5)) }
            busy.takeOver(in: 51)
            #expect(!busy.busy)
        }
    }

    /// Stopped in the middle of a plan: taken up again, it knows what it had not begun and what they had told it.
    @Test func aJobTakenUpAgainKnowsWhatWasStillToDoAndWhatTheyAnswered() async throws {
        let brain = Writer([[Step(.confirm("Whom?"))], [Step(.key("tab")), Step(.type("hello there")), Step(.key("return")), Step(.done(""))],
                            [Step(.resume(""))], [Step(.key("down"))], [Step(.done("ok"))]])
        let agent = agent(brain)
        agent.submit("write to them")
        for _ in 0..<400 where !agent.questioning { try await Task.sleep(for: .milliseconds(5)) }
        agent.submit("Bo Lindt")
        hands.stall = .key("tab")
        for _ in 0..<400 where hands.moves.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        agent.pauseQueue()
        #expect(memory.recent.contains { $0.left == "type text, then key return" })
        try await run(agent, "go on")
        let turn = try #require(await brain.turns.dropFirst(3).first)
        #expect(turn.done.contains { $0.contains("key tab") })
        #expect(turn.done.contains { $0.contains("Whom?” → they answered “Bo Lindt”") })
        let last = turn.done.last ?? ""
        #expect(last.contains("What they answered above still stands") && last.contains("Planned and never begun: type text, then key return."))
        #expect(hands.moves == [.key("tab"), .key("down")] && !memory.recent.contains { $0.left != nil })
    }

    /// The owner's log, 25 December, 01:05: Send was clicked, nothing had changed yet in the next picture, and it planned to click Send again.
    @Test func theSameClickAgainLooksFirstWhenTheFirstDidSomethingAfterAll() async throws {
        let send = Step(.click(CGPoint(x: 10, y: 5), right: false, count: 1))
        for late in [true, false] {
            hands.moves = []
            var looks = 0, record: RunRecord?
            let brain = Writer([[send], [send], [Step(.done("Sent"))], [Step(.done(""))]]), agent = agent(brain)
            agent.record = { record = $0 }
            // Nothing by the next look; by the time the second click is due it has been sent, or it really has done nothing.
            agent.missed = { @MainActor in looks += 1; return !late || looks == 1 }
            try await run(agent, "send it")
            #expect(hands.moves == (late ? [send.move] : [send.move, send.move]))
            #expect(record?.steps?.first?.changed == false)
        }
    }

    @Test func aFailedStepIsLoggedWithItsReasonAndNothingFromTheScreen() async throws {
        var record: RunRecord?
        let agent = agent(Writer([[Step(.key("tab"))], [Step(.done("No"))], [Step(.done(""))]]))
        agent.record = { record = $0 }
        hands.refuse = true
        try await run(agent, "press tab")
        #expect(record?.steps?.first?.failed == true && record?.steps?.first?.why == "Nothing there: …")
        let steps = [Step(.type("a")), Step(.key("tab"))]
        #expect(DirectAgent.outline(steps) == "type “a”, then key tab" && DirectAgent.outline(steps, archived: true) == "type text, then key tab")
        #expect(Tuning().keeps && !Tuning.before.keeps && !Tuning("keeps=0").keeps)
    }

    @Test func aRowSaysWhetherItIsChosen() {
        #expect(Reach.change(from: false, to: true, row: true) == "; it is now selected" && Reach.change(from: true, to: true, row: true) == "; it was selected already")
        #expect(Reach.change(from: false, to: false, row: true) == "; it does not read as selected" && Reach.change(from: false, to: nil, row: true).isEmpty)
        // A link in a web page's table: its row never reads as selected, however well the click went.
        #expect(Reach.change(from: false, to: false, row: true, picks: false).isEmpty)
        #expect(Reach.change(from: false, to: true, row: true, picks: false) == "; it is now selected")
    }

    @Test func shortRequestsAndPlainAnswersStillEndInOneReply() async throws {
        for (reply, answer) in [([Step(.done("Pine"))], "Pine"), ([Step(.key("tab")), Step(.done(""))], ""), ([Step(.key("tab")), Step(.done("Opened"))], "Opened")] {
            let brain = Writer([reply])
            answers = []
            try await run(agent(brain), "one thing")
            #expect(await brain.turns.count == 1 && answers == [answer])
        }
    }

    /// The owner's log: “I couldn’t open the profile editor” was written in the same reply as the click that opened it.
    @Test func givingUpInTheSameReplyAsAnActionLooksAtItsResultFirst() async throws {
        let brain = Writer([[Step(.key("tab"))], [Step(.key("return")), Step(.done("I couldn’t open the editor."))], [Step(.key("down"))], [Step(.done(""))]])
        try await run(agent(brain), "upload it")
        #expect(hands.moves == [.key("tab"), .key("return"), .key("down")] && answers == [""])
        #expect(await brain.turns[2].done.last?.contains("I couldn’t open the editor.") == true)
    }

    /// The owner's log: “it already is open” got one click and an end, with the job it was about still undone.
    @Test func wordsRightAfterAJobThatFellShortLeadBackIntoIt() async throws {
        let agent = agent(Writer([[Step(.key("tab"))], [Step(.done("I couldn’t upload it."))], [Step(.done(""))],
                                  [Step(.key("return"))], [Step(.done(""))], [Step(.resume(""))], [Step(.key("down")), Step(.done(""))], [Step(.done(""))]]))
        try await run(agent, "upload it")
        let job = try #require(memory.recent.first?.id)
        try await run(agent, "it already is open")
        #expect(hands.moves == [.key("tab"), .key("return"), .key("down")] && memory.recent.first?.id == job)
        // Carried on by hand, it is not taken up a second time.
        let busy = Writer([[Step(.key("tab"))], [Step(.done("I couldn’t upload it."))], [Step(.done(""))],
                           [Step(.key("tab"))], [Step(.key("return"))], [Step(.key("down"))], [Step(.done(""))]])
        let third = self.agent(busy)
        try await run(third, "upload it"); try await run(third, "continue")
        #expect(await busy.turns.count == 7)
        // After a job that ended without words, a quick follow-up still ends at once.
        let brain = Writer([[Step(.key("tab"))], [Step(.done(""))], [Step(.key("return"))], [Step(.done(""))]])
        let other = self.agent(brain)
        try await run(other, "one thing"); try await run(other, "another")
        #expect(await brain.turns.count == 4)
    }

    /// The owner's log: two tabs were clicked in turn for about 50 seconds.
    @Test func goingBackAndForthIsPointedOutAndNothingIsRefused() async throws {
        let one = Step(.click(CGPoint(x: 10, y: 5), right: false, count: 1)), two = Step(.click(CGPoint(x: 60, y: 5), right: false, count: 1))
        let brain = Writer([[one, Step(.wait(0))], [two], [one], [two, Step(.wait(0))], [one], [two], [Step(.key("tab"))], [Step(.done(""))]])
        try await run(agent(brain), "put both in")
        #expect(hands.moves.count { $0 == one.move || $0 == two.move } == 6 && hands.moves.last == .key("tab"))
        let turns = await brain.turns
        #expect(!turns[4].done.contains { $0.contains("back and forth") } && turns[5].done.last?.contains("back and forth") == true && turns[5].writerContinuation)
        var circling = Circling()
        #expect([one, two, one, Step(.key("cmd+v")), two, one, two].allSatisfy { circling.noticed($0.move) == nil })
    }

    /// Raced: a job pressed one dead place seven times, a look and a click each time.
    @Test func theSamePlaceOverAndOverIsPointedOutUnlessThePressesWerePlannedTogether() async throws {
        let one = Step(.click(CGPoint(x: 10, y: 5), right: false, count: 1))
        let brain = Writer([[one], [one], [one], [Step(.key("tab"))], [Step(.done(""))]])
        try await run(agent(brain), "follow Bo")
        #expect(hands.moves == [one.move, one.move, one.move, .key("tab")])
        let turns = await brain.turns
        #expect(!turns[2].done.contains(Circling.again) && turns[3].done.last?.contains(Circling.again) == true && turns[3].writerContinuation)
        // A click that fails each time counts too, and the failure still stands.
        let stuck = Writer([[one], [one], [one], [Step(.done("It does not respond."))], [Step(.done(""))]])
        let failing = agent(stuck)
        hands.refuse = true
        try await run(failing, "follow Bo")
        hands.refuse = false
        let last = await stuck.turns[3]
        #expect(last.done.last?.contains(Circling.again) == true && last.recovering)
        var stepper = Circling(), broken = Circling()
        #expect((0..<8).allSatisfy { stepper.noticed(one.move, looked: $0 == 0) == nil })
        #expect([one, one, Step(.key("down")), one, one].allSatisfy { broken.noticed($0.move) == nil })
    }

    /// It is said on the click's own line: no step is added, nothing is refused, and a click that did something is left as it was.
    @Test func aClickThatChangedNothingIsPointedOutOnItsOwnLine() async throws {
        let click = Step(.click(CGPoint(x: 10, y: 5), right: false, count: 1))
        let brain = Writer([[click], [click], [Step(.key("tab"))], [Step(.done(""))]])
        let missing = agent(brain)
        missing.missed = { [hands] in await hands.moves.count == 1 }
        try await run(missing, "follow Bo")
        #expect(hands.moves == [click.move, click.move, .key("tab")])
        let turns = await brain.turns
        #expect(turns[1].done.count == 1 && turns[1].done[0].hasSuffix(DirectAgent.unmoved) && turns[1].writerContinuation && !turns[1].recovering)
        #expect(turns[2].done.count == 2 && !turns[2].writerContinuation && !turns[2].done[1].contains(DirectAgent.unmoved) && !turns[3].done[2].contains(DirectAgent.unmoved))
    }

    /// The click missed and the same reply said done. One more look, and only one: what is said then ends the job.
    @Test func anEndRightAfterAClickThatChangedNothingGetsOneMoreLook() async throws {
        let click = Step(.click(CGPoint(x: 10, y: 5), right: false, count: 1)), end = Step(.done(""))
        for (second, moves) in [([click, end], [click.move, click.move]), ([end], [click.move])] {
            hands.moves = []
            let brain = Writer([[click, end], second])
            let missing = agent(brain)
            missing.missed = { true }
            try await run(missing, "follow Bo")
            #expect(hands.moves == moves)
            let turns = await brain.turns
            #expect(turns.count == 2 && turns[1].done.count == 1 && turns[1].done[0].hasSuffix(DirectAgent.unmoved))
        }
        // Something changed: it ends there and then.
        hands.moves = []
        let brain = Writer([[click, end]]), fine = agent(brain)
        fine.missed = { false }
        try await run(fine, "follow Bo")
        #expect(await brain.turns.count == 1)
    }

    /// A decision model is shown no readings and no notes, so its word that a job built on them is finished is checked with the writer.
    @Test func afterNotesEveryDoneIsCheckedAndAnEmptyReplyDoesNotEndTheJob() async throws {
        var quick = Step(.done(""))
        quick.quick = true
        for early in [[quick], []] {
            hands.moves = []
            let brain = Writer([[Step(.note("three left")), Step(.key("tab"))], early, [Step(.key("return"))]])
            try await run(agent(brain), "review them all")
            #expect(hands.moves == [.key("tab"), .key("return")])
            #expect(await brain.turns.count == 5)
        }
    }

    @Test func continuingReopensTheSameJobWithItsStepsAndNotes() async throws {
        let brain = Writer([[Step(.note("Bo goes")), Step(.key("tab"))], [Step(.done("Not finished yet"))], [Step(.done(""))],
                            [Step(.resume("")), Step(.key("stale"))], [Step(.key("return"))]])
        let agent = agent(brain)
        try await run(agent, "review them all")
        let job = try #require(memory.recent.first)
        try await run(agent, "continue")
        let turns = await brain.turns
        #expect(turns[3].request == "continue" && turns[3].earlier.first?.contains("#\(job.id) ended by you") == true)
        #expect(turns[4].request == "review them all\nUser update: continue" && turns[4].writerContinuation)
        #expect(turns[4].done.contains { $0.contains("Bo goes") } && turns[4].done.last?.contains("Not finished yet") == true)
        #expect(hands.moves == [.key("tab"), .key("return")])
        let after = try #require(memory.recent.first)
        #expect(after.id == job.id && after.outcome == "finished" && after.notes == job.notes && after.steps.count > job.steps.count)
        #expect(memory.workItems.isEmpty)
        // Asked a second time, it is still the same job and not the word “continue”.
        #expect(memory.earlier("", than: "")?.id == job.id)
    }

    /// The owner's log: asked why it had stopped, it said sorry and stopped again.
    @Test func anApologyForStoppingLeadsBackIntoTheJobAndAnUnrelatedAnswerEnds() async throws {
        let agent = agent(Writer([[Step(.key("tab")), Step(.done(""))], [Step(.recall(""))], [Step(.done("I stopped again, sorry."))], [Step(.resume(""))],
                                  [Step(.key("return")), Step(.done(""))], [Step(.done(""))], [Step(.done("It is Tuesday"))], [Step(.done(""))]]))
        try await run(agent, "review them all")
        let job = try #require(memory.recent.first?.id)
        try await run(agent, "why did you stop?")
        #expect(memory.recent.first?.steps.contains { $0.contains("asked you to go on") } == true)
        #expect(hands.moves == [.key("tab"), .key("return")] && memory.recent.first?.id == job)
        try await run(agent, "what day is it?")
        #expect(answers == ["", "", "It is Tuesday"] && hands.moves.count == 2 && memory.recent.first?.id != job)
    }

    /// The owner's log: an answer was put up, checked, and put up again in other words.
    @Test func anAnswerStaysAsFirstShownAndOnlyOneAfterALongerJobIsChecked() async throws {
        let long = [Step(.key("tab")), Step(.key("return")), Step(.key("down")), Step(.done(""))], short = [Step(.key("tab")), Step(.done(""))]
        let day = [Step(.done("Tuesday"))], reworded = [Step(.done("It is Tuesday"))], time = [Step(.done("Noon"))], late = [Step(.done("It is noon"))]
        // The model's replies in turn, and what was put on the screen. The last is how it was.
        for (stands, replies, shown) in [(true, [long, day, reworded, time], ["Tuesday", "Noon"]), (true, [short, day, time], ["Tuesday", "Noon"]),
                                         (false, [short, day, reworded, time, late], ["Tuesday", "It is Tuesday", "Noon", "It is noon"])] {
            let brain = Writer(replies), screen = InkRecorder(), agent = agent(brain)
            agent.memory = SessionMemory(); agent.screen = screen; agent.answersStand = stands
            for request in ["do it", "what day is it?", "what time is it?"] { try await run(agent, request) }
            #expect(await brain.turns.count == replies.count)
            #expect(screen.answers == shown)
        }
    }

    @Test func theSameAnswerAfterASecondLookIsNotWrittenOutAgain() async throws {
        for (second, drafts) in [("Tuesday", ["Tuesd"]), ("It is Tuesday", ["Tuesd", "It is Tuesd"])] {
            let brain = Writer([[Step(.key("tab")), Step(.done(""))], [Step(.done("Tuesday"))], [Step(.done(second))]])
            let screen = InkRecorder(), agent = agent(Drafter(writer: brain))
            agent.memory = SessionMemory(); agent.screen = screen; agent.answersStand = false
            for request in ["do it", "what day is it?"] { try await run(agent, request) }
            #expect(await brain.turns.count == 3)
            #expect(screen.drafts == drafts && screen.answers.last == second)
        }
    }

    /// What was read out waited about two seconds for a check that has never found anything missing.
    @Test func whatWasReadIsShownAtOnceAndStillChecked() async throws {
        let read = [Step(.read(CGPoint(x: 20, y: 70), 2))], answer = [Step(.done("Three are new"))]
        for (stands, rest, shown) in [(true, [[Step(.done("There are three new ones"))]], ["Three are new"]),
                                      (true, [[Step(.key("tab"))], [Step(.done("Opened it too"))], [Step(.done(""))]], ["Three are new", "Opened it too"]),
                                      (false, [[Step(.done("There are three new ones"))]], ["There are three new ones"])] {
            let brain = Writer([read, answer] + rest), screen = InkRecorder(), agent = agent(brain)
            agent.memory = SessionMemory(); agent.screen = screen; agent.seeker = Reads(); agent.answersStand = stands
            try await run(agent, "what is new?")
            #expect(await brain.turns.count == 2 + rest.count)
            #expect(screen.answers == shown)
        }
        // Words written before the reading could be seen, and being stuck, still wait.
        for (replies, shown) in [([read + answer, [Step(.done("None are new"))]], ["None are new"]),
                                 ([read, try await reply("stuck It wants a password"), [Step(.done("None are new"))]], ["None are new"])] {
            let screen = InkRecorder(), agent = agent(Writer(replies))
            agent.memory = SessionMemory(); agent.screen = screen; agent.seeker = Reads()
            try await run(agent, "what is new?")
            #expect(screen.answers == shown)
        }
    }

    private func reply(_ text: String) async throws -> [Step] {
        let got = Mutex([Step]()), shot = Shot(jpeg: Data(), width: 100, height: 100, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        var reader = CommandReader(frame: shot, sent: 0) { step in got.withLock { $0.append(step) } }
        await reader.add(text)
        try await reader.finish()
        return got.withLock { $0 }
    }

    /// The owner's log: after a reading the writer wrote “read 3”, which was shown as its answer and ended the job.
    @Test func aCommandWithAPartLeftOutIsNeverTheAnswer() async throws {
        for text in ["read 3", "done read 3", "done @40,40 read 3", "done\nread 3", "Let me keep reading.\nread 3"] {
            let steps = try await reply(text)
            #expect(steps.count == 1 && steps.first?.placed == false && steps.first?.summary == "read 3 screens down", "\(text)")
        }
        for (text, line) in [("scroll 5", "scroll 5"), ("click Search", "click Search"), ("done scroll 5", "scroll 5"), ("done\nclick 12,34 Delete", "click 12,34 Delete")] {
            #expect(try await reply(text).map(\.move) == [.unread(line)], "\(text)")
        }
        for answer in ["Right now it is raining", "right now it is raining in most of the city", "Read 3 of the posts", "It says read 3", "9 people"] {
            #expect(try await reply(answer).map(\.move) == [.done(answer)], "\(answer)")
            #expect(try await reply("done " + answer).map(\.move) == [.done(answer)], "\(answer)")
        }
        // Text in an answer that looks like a click stays text.
        #expect(try await reply("done Example\nclick 12,34").map(\.move) == [.done("Example\nclick 12,34")])
        #expect(try await reply("read 40,60 3").first?.placed == true)
    }

    @Test func aReadingWithoutAPlaceGoesOnWhereTheLastOneWasAndTheJobGoesOn() async throws {
        let reads = Reads(), place = CGPoint(x: 20, y: 70)
        var more = Step(.read(CGPoint(x: 50, y: 50), 3))
        more.placed = false
        let brain = Writer([[Step(.read(place, 2))], [more], [Step(.unread("scroll 5"))], [Step(.key("tab"))], [Step(.done("All read"))]])
        let agent = agent(brain)
        agent.seeker = reads
        try await run(agent, "read it all")
        #expect(reads.places == [place, place] && hands.moves == [.key("tab")] && answers == ["All read"])
        #expect(await brain.turns[3].done.last?.contains("“scroll 5” → FAILED: that is not a whole command") == true)
    }

    @Test func onlyAnswersAreShownAndNeverWhatItIsDoing() async throws {
        let screen = InkRecorder()
        let brain = Writer([[Step(.key("tab"))], [Step(.done("Still going through them"))], [Step(.wait(60))], [Step(.done("It looked off topic"))], [Step(.key("return"))],
                            [Step(.done("All 16 reviewed"))], [Step(.done(""))]])
        let agent = agent(brain)
        agent.screen = screen
        agent.submit("review them all and tell me how many")
        for _ in 0..<400 where !agent.sleeping { try await Task.sleep(for: .milliseconds(5)) }
        #expect(screen.answers.isEmpty)
        agent.submit("why that one?")
        for _ in 0..<400 where screen.answers.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        #expect(screen.answers.first == "It looked off topic")
        for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(screen.answers == ["It looked off topic", "All 16 reviewed"] && hands.moves == [.key("tab"), .key("return")])
    }

    /// The owner's log: a remark made while it worked turned the job into background, and it ended.
    @Test func wordsSaidWhileItWorksDoNotEndTheJob() async throws {
        for whole in [true, false] {
            hands.moves = []
            let brain = Writer([[Step(.key("tab")), Step(.wait(60))], [Step(.done(""))], [Step(.key("return"))], [Step(.done(""))], [Step(.done(""))]])
            let agent = agent(brain, whole: whole)
            agent.submit("review them all")
            for _ in 0..<400 where !agent.sleeping { try await Task.sleep(for: .milliseconds(5)) }
            try await run(agent, "why that one?")
            let turn = await brain.turns[1]
            #expect(turn.goal == "why that one?" && turn.text.contains("still has to be finished too") == whole)
            #expect(hands.moves == (whole ? [.key("tab"), .key("return")] : [.key("tab")]))
        }
    }

    /// Raced with the real models: asked something halfway, it wrote its answer as “stuck” and ended the job with nobody unfollowed.
    @Test(arguments: [true, false]) func aQuestionHalfwayIsAnsweredOnceAndTheJobGoesOn(keeps: Bool) async throws {
        var why = Step(.done("It looked off topic")); why.stuck = true
        let brain = Writer([[Step(.key("tab")), Step(.wait(60))], [Step(.resume("#nothere"))], [why], [Step(.key("return"))], [Step(.done(""))], [Step(.done(""))]])
        let agent = agent(brain), screen = InkRecorder()
        agent.screen = screen; agent.keepsWork = keeps
        agent.submit("review them all")
        for _ in 0..<400 where !agent.sleeping { try await Task.sleep(for: .milliseconds(5)) }
        try await run(agent, "why that one?")
        let turns = await brain.turns
        #expect(hands.moves == [.key("tab"), .key("return")])
        #expect(turns.first { $0.update != nil }?.update?.answered == nil)
        #expect(turns.last?.update?.answered == (keeps ? "It looked off topic" : nil))
        #expect(turns.last?.text.contains("Never answer them again") == keeps && turns.last?.text.contains("review them all") == true)
        #expect(screen.answers.contains("It looked off topic") == keeps)
    }

    @Test func aJobTheUserStoppedCanBeTakenUpByItsNumber() async throws {
        var stopped = MemoryTask("sort the list", source: "voice"), other = MemoryTask("open the notes", source: "voice")
        stopped.steps = ["1. key tab → ATTEMPTED: sent"]; stopped.pending = "key return"; stopped.outcome = "the user took over"; stopped.state = .paused
        memory.checkpoint(&stopped)
        other.outcome = "finished"
        memory.checkpoint(&other)
        let brain = Writer([[Step(.resume("#\(stopped.id)"))], [Step(.key("down"))]])
        try await run(agent(brain), "go on with the sorting")
        let turn = await brain.turns[1]
        #expect(turn.request.hasPrefix("sort the list\n") && turn.done.last?.contains("No receipt for key return") == true)
        #expect(hands.moves == [.key("down")] && memory.workItems.isEmpty)
        let lost = Writer([[Step(.resume("#nothere"))], [Step(.done(""))]])
        try await run(agent(lost), "continue")
        #expect(await lost.turns[1].done.last?.contains("FAILED: no earlier request") == true)
    }

    @Test func theCommandsAreReadAndExplainedUnlessSwitchedOff() throws {
        let shot = Shot(jpeg: Data(), width: 100, height: 100, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(Reply.line("resume", shot: shot)?.move == .resume(""))
        #expect(Reply.line("resume #ab12", shot: shot)?.move == .resume("#ab12"))
        #expect(try Reply.steps(#"{"actions":[{"do":"resume","id":"ab12"}]}"#, shot: shot).map(\.move) == [.resume("ab12")])
        let on = Briefing.instructions(.pixels), off = Briefing.instructions(.pixels, whole: false)
        let lines = ["resume #ID", "done ends the whole job", "never what you are doing", "only for a detail you cannot go on without"]
        for line in lines { #expect(on.contains(line) && !off.contains(line)) }
        #expect(Tuning().whole && !Tuning("whole=0").whole && !Tuning.before.whole)
    }

    @Test func beingStuckIsSaidAndNotLeftSilent() {
        let on = Briefing.instructions(.pixels), off = Briefing.instructions(.pixels, stuck: false)
        #expect(on.contains("or are confused, ask or write stuck") && on.contains("stuck @X,Y WHY"))
        #expect(!off.contains("stuck @X,Y") && off.contains("If something cannot be done, end with done"))
        #expect(on.utf8.count <= off.utf8.count)
        #expect(Tuning().stuck && !Tuning("stuck=0").stuck && !Tuning.before.stuck)
    }

    @Test func aPlainOrderIsItsOwnYesAndTheRestIsAskedOnce() {
        let on = Briefing.instructions(.pixels), off = Briefing.instructions(.pixels, ordered: false)
        let lines = ["unless they clearly ordered it: that is their yes", "then ask once for all of it", "A yes covers all it named"]
        for line in lines { #expect(on.contains(line) && !off.contains(line)) }
        for line in ["cannot be undone", "deleting for good", "the single command confirm"] { #expect(on.contains(line) && off.contains(line)) }
        #expect(Tuning().ordered && !Tuning("ordered=0").ordered && !Tuning.before.ordered)
    }
}

/// Questions about a long job that is over.
@MainActor struct DeedsTests {
    private func asked(_ jobs: [MemoryTask], bytes: Int = 300_000, deeds: Bool = true) -> Turn {
        let question = MemoryTask("How many did you unfollow?", source: "voice")
        var turn = Turn(request: question.request, earlier: [], done: [], app: "")
        MemoryContext(bytes: bytes).apply(to: &turn, task: question, recent: jobs, shared: [], temporary: false, deeds: deeds)
        return turn
    }
    private let handles = Race.unfollowed.map { "“Following @" + Race.names[$0].lowercased().replacingOccurrences(of: " ", with: "") + "”" }

    @Test func aQuestionAfterALongJobComesWithEverythingItDidAndNothingItRead() throws {
        let job = Race.longJob(), seen = try #require(asked([job]).earlier.first)
        #expect(handles.allSatisfy(seen.contains) && seen.contains("Everything it did:") && seen.contains("@zoequill: only adverts"))
        #expect(!seen.contains("posted about the week") && !seen.contains("wait 800ms") && seen.utf8.count < job.transcript.utf8.count / 5)
        let before = try #require(asked([job], deeds: false).earlier.first)
        #expect(!handles.contains(where: before.contains))
    }

    @Test func itStaysCompleteAfterOtherRequestsAndAShortJobIsShownAsBefore() {
        var short = MemoryTask("Open Notes.", source: "voice")
        short.steps = ["1. open_app Notes → ATTEMPTED: opened"]; short.outcome = "finished"
        let job = Race.longJob(), seen = asked([short, short, job]).earlier
        #expect(seen.count == 3 && handles.allSatisfy(seen[0].contains))
        #expect(seen[2] == asked([short], deeds: false).earlier[0])
    }

    @Test func beingStuckIsNoDeed() {
        var job = MemoryTask("Send it.", source: "voice")
        job.steps = ["1. click “Send” → ATTEMPTED: clicked", "2. stuck → FAILED: stuck needs a few words: what is left and why",
                     "3. You wrote stuck with “The page is gone”, which the user has not been shown."]
        #expect(job.deeds == ["1. click “Send” → clicked"])
    }

    @Test func whenItDoesNotFitItSaysHowMuchIsMissing() throws {
        let job = Race.longJob(), turn = asked([job], bytes: 9_000), seen = try #require(turn.earlier.first)
        #expect(seen.contains("steps are not here, so recall #\(job.id)") && seen.contains("@zoequill: only adverts"))
        #expect(turn.earlier.joined().utf8.count < 9_000)
    }

    @Test func lookingBackStartsWithWhatWasDoneAndStillHoldsEverything() async throws {
        let memory = SessionMemory()
        var job = Race.longJob()
        memory.checkpoint(&job)
        let first = try await memory.recall("#\(job.id)", bytes: 16_000, deedsFirst: true)
        #expect(handles.allSatisfy(first.contains))
        var text = "", next = "#\(job.id)"
        for _ in 0..<30 {
            let parts = try await memory.recall(next, bytes: 16_000, deedsFirst: true).components(separatedBy: "\nMore: recall ")
            text += parts[0]
            guard parts.count == 2 else { break }
            next = parts[1]
        }
        #expect(text == job.record && job.steps.allSatisfy(text.contains))
    }

    @Test func aSwitchSaysWhatThePressDidToIt() {
        #expect(Reach.change(from: false, to: true) == "; it was off and now reads on")
        #expect(Reach.change(from: false, to: false).contains("still reads off") && Reach.change(from: false, to: false).contains("may undo"))
        #expect(Reach.change(from: nil, to: nil).isEmpty && Reach.change(from: true, to: nil).isEmpty)
    }

    /// Only waiting keeps the last click in mind: after anything else, or for a new request, clicking there again is a new step.
    @Test func theLastClickIsRememberedUntilSomethingElseIsDone() async throws {
        let at = CGPoint(x: 50, y: 60), press = Step(.click(at, right: false, count: 1))
        let writer = Writer([[press], [Step(.wait(0.01))], [Step(.key("tab"))], [Step(.done(""))], [Step(.done(""))]])
        let agent = DirectAgent(brain: writer, hands: Hand(), eyes: { Shot(jpeg: Data(), width: 100, height: 100, bounds: .zero) },
                                calm: { _, _ in }, rounds: 8, status: { _ in })
        for request in ["press it", "and now?"] {
            agent.submit(request)
            for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(await writer.turns.map { $0.lastClick?.point } == [nil, at, at, nil, nil])
    }

    @Test func theCursorIsDrawnAboveWhatDropsDownFromTheMenuBar() {
        #expect(AgentPointer.level.rawValue > NSWindow.Level.popUpMenu.rawValue)
    }
}

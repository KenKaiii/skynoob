import AppKit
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

@MainActor private final class Scene {
    var looks: [[WindowKey]], id: CGWindowID = 10
    init(_ looks: [[WindowKey]]) { self.looks = looks }
    func shot() -> Shot {
        var shot = Shot(jpeg: Data(), width: 100, height: 100, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        shot.windows = looks.count > 1 ? looks.removeFirst() : looks.first ?? []
        return shot
    }
    func restless() -> [WindowKey] { id += 1; return [WindowKey(pid: 9, id: id, bounds: CGRect(x: 0, y: 0, width: Double(id), height: 40))] }
}

@MainActor private final class Hand: Acting {
    var moves = [Move](), field: (String) -> String? = { _ in nil }
    func perform(_ move: Move) async throws -> String { moves.append(move); return "typed into Notes" }
    func misread(_ text: String) async -> String? { field(text) }
}

/// What was typed is read back, and a click goes to the window that was in the picture.
@MainActor @Suite struct ProofTests {
    private let hands = Hand()
    private let page = WindowKey(pid: 7, id: 1, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
    private let alert = WindowKey(pid: 8, id: 2, bounds: CGRect(x: 0, y: 0, width: 40, height: 40), level: 8)
    private let click = Step(.click(CGPoint(x: 10, y: 5), right: false, count: 1)), end = Step(.done(""))

    private func run(_ brain: Writer, seen: [[WindowKey]] = [], set: (DirectAgent) -> Void = { _ in }) async throws {
        let scene = Scene(seen)
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { await scene.shot() }, calm: { _, _ in }, rounds: 8, status: { _ in })
        set(agent)
        agent.submit("do it")
        for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!agent.busy)
    }

    @Test func onlyTheWordsAreCompared() {
        for (text, reading) in [("don't -- stop", "Don’t — stop"), ("5551234567", "(555) 123-4567"), ("exam", "example.com"), ("ok 🙂", "ok "), ("", "")] {
            #expect(Proof.compare(text, reading) == .same)
        }
        #expect(Proof.compare("meet at ten", "meet a") == .arriving && Proof.compare("meet", "") == .arriving)
        #expect(Proof.compare("teh cat", "the cat") == .differs && Proof.compare("lighthouse", "lighthose") == .differs)
    }

    /// The rest of the reply was planned on the text being right: it is not sent, and the end is not believed.
    @Test func textTheFieldChangedIsReportedOnceAndTheRestOfTheReplyWaits() async throws {
        hands.field = { $0 == "teh cat" ? "the cat" : nil }
        let text = Step(.type("teh cat")), send = Step(.key("return"))
        let brain = Writer([[text, send, end], [text, send, end]])
        try await run(brain)
        #expect(hands.moves == [text.move, text.move, send.move])
        let turns = await brain.turns
        #expect(turns.count == 2 && turns[1].recovering && turns[1].done.last?.contains("now reads “the cat”") == true)
        // Text that arrived as it was typed ends in one reply, as before.
        hands.moves = []
        let fine = Writer([[Step(.type("a cat")), send, end]])
        try await run(fine)
        #expect(await fine.turns.count == 1 && hands.moves.count == 2)
    }

    /// The owner's message to a chat app was sent with 43 letters of hundreds in: the page was still taking them in when Send was clicked.
    @Test func textStillComingInIsWaitedFor() async {
        let text = "keep the filters people have already chosen", began = Marks.now
        func after(_ seconds: Double, _ rate: Double = 80, most: Int = 99) -> String? {
            let count = min(Int((Marks.now - began - seconds) * rate), most)
            return count > 0 ? String(text.prefix(count)) : nil
        }
        #expect(await Proof.settle(text) { after(0) } == nil)
        #expect(after(0) == text && Marks.now - began >= 0.5)
        // An app too busy to answer for a moment has not lost anything.
        var asked = 0, whole = false, start = Marks.now
        #expect(await Proof.settle("two words") {
            asked += 1; whole = asked > 1 && Marks.now - start >= 0.12
            return asked == 1 ? "two" : whole ? "two words" : nil
        } == nil)
        #expect(whole)
        // Several lines come in the same way; what a return did with them is not judged.
        start = Marks.now
        #expect(await Proof.settle("two\nlines") { whole = Marks.now - start >= 0.06; return whole ? "two\nlines" : "two" } == nil)
        #expect(whole)
        #expect(await Proof.settle("two\nlines") { "something else" } == nil)
    }

    @Test func textThatStopsShortOrChangesIsGivenBackAndASilentFieldCostsLittle() async {
        #expect(await Proof.settle("two words", rest: 0.1) { "two w" } == "two w")
        // Brave named the first two of 502 letters for over a second while it was busy with the rest: that is not text gone missing.
        let long = String(repeating: "word ", count: 60), start = Marks.now
        #expect(await Proof.settle(long) { Marks.now - start < 1.4 ? "wo" : long } == nil)
        #expect(await Proof.settle("teh cat") { "the cat" } == "the cat")
        let began = Marks.now
        #expect(await Proof.settle("two words") { nil } == nil)
        #expect(Marks.now - began < 0.6)
    }

    @Test func textWithItsEndMissingIsNotSent() async throws {
        let text = Step(.type("two words")), more = Step(.type("ords")), send = click
        var short = true
        hands.field = { _ in defer { short = false }; return short ? "two w" : nil }
        let brain = Writer([[text, send, end], [more, send, end]])
        try await run(brain)
        #expect(hands.moves == [text.move, more.move, send.move])
        #expect(await brain.turns.last?.done.last?.contains("only its beginning is in the field, up to “two w”") == true)
    }

    /// The slip was past the 300 letters the model was shown, so a message that looked right was sent.
    @Test func aSlipLateInALongMessageIsTheWordsShown() async throws {
        let start = String(repeating: "All of this is right. ", count: 20)
        let text = start + "Then test a fix, and report the findings with a note.", reads = start + "Then test aix, and report th fe findings with a note."
        let said = Proof.slip(text, reads)
        #expect(said.contains("test aix, and report th fe findings") && said.contains("test a fix, and report the findings") && said.count < 320)
        #expect(Proof.slip("a fix", "aix f") == "the field now reads “aix f” where “a fix” was typed")
        let typed = Step(.type(text))
        hands.field = { _ in reads }
        let brain = Writer([[typed, end], [end]])
        try await run(brain)
        #expect(await brain.turns.last?.done.last?.contains("report th fe findings") == true)
    }

    /// A word of one letter goes in with the next one, so that it keeps its space, and nothing is lost at the end.
    @Test func streamedWordsReachTheFieldWholeAndWithTheirSpaces() async throws {
        let words = ["Please", " implement", " a", " safeguard", " so", " I", " a", " b"]
        let steps = words.enumerated().map { Step.typed(Substring($1), more: $0 < words.count - 1) }
        try await run(Writer([steps + [end], [end]]))
        let typed = hands.moves.compactMap { if case .type(let text) = $0 { text } else { nil } }
        #expect(typed == ["Please", " implement", " a safeguard", " so", " I a", " b"])
    }

    /// Short text goes letter by letter, for boxes that take one each and lists that search as one types.
    @Test func longTextGoesAFewLettersAtATime() {
        let text = String(repeating: "Trains to York ", count: 12) + "\n" + "🙂 end", pieces = Hands.pieces(text)
        let bunches = Hands.bunches(pieces, typed: 0)
        #expect(bunches.joined() == text && bunches.count < 60 && bunches.prefix(30) == pieces.prefix(30))
        #expect(bunches.allSatisfy { $0.utf16.count <= 16 && ($0 == "\n" || !$0.contains("\n")) && $0.contains { $0 != " " } })
        #expect(Hands.bunches(Hands.pieces("Trains to York"), typed: 0).count == 12 && Hands.bunches(Hands.pieces("Trains to York"), typed: 200).count == 1)
        #expect(Tuning().bunch && !Tuning.before.bunch && !Tuning("bunch=0").bunch)
    }

    @Test func theSameWindowInTheSamePlaceIsTheOneInThePicture() {
        let at = CGPoint(x: 10, y: 5)
        func same(_ then: [WindowKey], _ now: [WindowKey]) -> Bool { WindowKey.same(at: at, in: then, as: now) }
        let grown = WindowKey(pid: 7, id: 1, bounds: CGRect(x: 0, y: 0, width: 100, height: 160))
        let moved = WindowKey(pid: 7, id: 1, bounds: CGRect(x: 0, y: 4, width: 100, height: 100))
        let again = WindowKey(pid: 7, id: 9, bounds: page.bounds), aside = WindowKey(pid: 8, id: 3, bounds: CGRect(x: 60, y: 60, width: 30, height: 30))
        #expect(same([page], [page]) && same([page], [grown]) && same([page], [again]) && same([page], [aside, page]) && same([], []))
        #expect(!same([page], [alert, page]) && !same([alert, page], [page]) && !same([page], [moved]) && !same([page], []))
    }

    /// A window came up after the picture was taken: one new look, then the click is made, whatever lies there by then.
    @Test func aWindowThatCameBetweenGetsOneNewLookAndNothingIsRefused() async throws {
        let brain = Writer([[click, end], [click, end]])
        try await run(brain, seen: [[page], [alert, page]]) { [page, alert] in $0.windows = { [alert, page] } }
        let turns = await brain.turns
        #expect(hands.moves == [click.move] && turns.count == 2 && turns[1].done.isEmpty && !turns[1].recovering)
        // Windows that never keep still cost one look, not the click.
        hands.moves = []
        let scene = Scene([]), restless = Writer([[click, end], [click, end]])
        try await run(restless, seen: [[page]]) { $0.windows = { scene.restless() } }
        #expect(await restless.turns.count == 2 && hands.moves == [click.move])
        // Unchanged, or switched off, it clicks at once.
        for on in [true, false] {
            hands.moves = []
            let plain = Writer([[click, end]])
            try await run(plain, seen: [[page]]) { [page] in if on { $0.windows = { [page] } } }
            #expect(await plain.turns.count == 1 && hands.moves == [click.move])
        }
    }

    @Test func theNewChecksAreSwitches() {
        #expect(Tuning().window && Tuning().proof && Tuning().facts && !Tuning.before.window && !Tuning.before.proof && !Tuning.before.facts)
        let off = Tuning("window=0,proof=0,facts=0")
        #expect(!off.window && !off.proof && !off.facts)
        #expect(Briefing.instructions(.pixels).contains("note exactly what a later step needs"))
        #expect(!Briefing.instructions(.pixels, facts: false).contains("note exactly what a later step needs"))
    }

    @Test func aQuestionIsNotDoneBeforeItIsAnswered() {
        let turn = Turn(request: "What does it say?", earlier: [], done: ["1. click “Open” → clicked"], app: "")
        #expect(DecisionActions(turn, hasApps: false).operations["done"]?.contains("Never for a question") == true)
        #expect(DecisionActions(turn, hasApps: false, told: false).operations["done"] == "Everything requested is already finished")
    }
}

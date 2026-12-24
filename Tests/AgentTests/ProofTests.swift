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

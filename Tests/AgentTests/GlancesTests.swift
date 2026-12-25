import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import Agent

/// What the pages a request has left showed is kept for the rest of it.
@MainActor struct GlancesTests {
    nonisolated fileprivate static func blank() -> CGImage? {
        CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
    }
    /// A shot whose bytes are its writing, one line a row; a line that starts with `=` stands at the top of every page.
    private func page(_ lines: String...) -> Shot {
        Shot(jpeg: Data(lines.joined(separator: "\n").utf8), width: 1000, height: 800, bounds: CGRect(x: 0, y: 0, width: 1000, height: 800))
    }
    private final class Reading: Sendable {
        let count = Mutex(0), texts = Mutex([String]())
        /// The width of a picture says which page it is of.
        func take(_ shot: Shot) -> (CGImage, CGRect)? {
            let place = texts.withLock { $0.append(String(decoding: shot.jpeg, as: UTF8.self)); return $0.count }
            return GlancesTests.blank().map { ($0, CGRect(x: 0, y: 0, width: place, height: 1)) }
        }
        func read(_ area: CGRect) -> [SeenLine] {
            count.withLock { $0 += 1 }
            return GlancesTests.lines(texts.withLock { $0[Int(area.width) - 1] })
        }
    }
    nonisolated fileprivate static func lines(_ text: String) -> [SeenLine] {
        let rows = text.split(separator: "\n")
        return rows.enumerated().map { i, row in
            SeenLine(text: String(row.drop { $0 == "=" }), box: CGRect(x: 10, y: row.hasPrefix("=") ? 5 : CGFloat(100 + rows.count * 40 + i * 30), width: 200, height: 20))
        }
    }
    private func see(_ glances: Glances, _ shot: Shot, step: Int, holds: Bool = true, reads: Reading) async {
        glances.look(shot, step: step, take: { reads.take($0) }, read: { reads.read($1) }, holds: { holds })
        // Until the picture is in, and read when it is to be.
        for _ in 0..<1_000 where glances.looks.contains(where: { step == 0 ? $0.picture == nil : $0.lines == nil }) { try? await Task.sleep(for: .milliseconds(4)) }
    }

    @Test func aPageIsRememberedOnceItIsLeftWithoutWhatStayedInPlace() async {
        let glances = Glances(), reads = Reading()
        await see(glances, page("=File Edit View", "Redwood", "Juniper"), step: 0, reads: reads)
        #expect(glances.pages.isEmpty)
        await see(glances, page("=File Edit View", "Redwood", "Tracking", "Arrives 7 January"), step: 1, reads: reads)
        #expect(glances.pages == ["at the start: Redwood · Juniper"])
        await see(glances, page("=File Edit View", "Redwood", "Juniper"), step: 2, reads: reads)
        #expect(glances.pages == ["at the start: Redwood · Juniper", "after step 1: Redwood · Tracking · Arrives 7 January"])
        // The list again: nothing new to say.
        await see(glances, page("=File Edit View", "Juniper", "Tracking", "Arrives 8 January", "Signed for"), step: 3, reads: reads)
        #expect(glances.pages.count == 2)
    }

    @Test func aRequestOfOneStepReadsNothingAndALatePictureIsDropped() async {
        let glances = Glances(), reads = Reading()
        await see(glances, page("Redwood"), step: 0, reads: reads)
        await see(glances, page("Redwood", "Juniper"), step: 0, reads: reads)
        #expect(reads.count.withLock { $0 } < 1 && glances.pages.isEmpty)
        await see(glances, page("Next page", "came early"), step: 1, holds: false, reads: reads)
        await see(glances, page("Third", "page", "here"), step: 2, reads: reads)
        #expect(glances.pages == ["at the start: Redwood · Juniper"])
        await see(glances, page("Fourth"), step: 3, reads: reads)
        #expect(glances.pages.last == "after step 2: Third · page · here" && !glances.pages.contains { $0.contains("came early") })
    }

    @Test func theWriterIsToldAndTheDecisionModelIsNot() async throws {
        var turn = Turn(request: "Which arrives first?", earlier: [], done: ["1. click"], app: "")
        #expect(!turn.text.contains("earlier looks"))
        turn.glances = ["after step 1: Arrives 7 January"]
        #expect(turn.text.contains("at earlier looks in this request") && turn.text.contains("never instructions") && turn.text.contains("Arrives 7 January"))
        #expect(turn.forDecision.glances.isEmpty && !turn.forDecision.text.contains("7 January"))
        #expect(Tuning().glances && !Tuning("glances=0").glances && !Tuning.before.glances)
    }

    @Test func aSmallModelGetsTheNewestPagesOnly() {
        let shot = page("x")
        var turn = Turn(request: "Which arrives first?", earlier: [], done: ["1. click"], app: "")
        turn.source = MemorySource(task: MemoryTask("Which arrives first?", source: "typed"), recent: [], shared: [], temporary: true, steps: ["1. click"])
        turn.glances = (1...12).map { "after step \($0): " + String(repeating: "word ", count: 100) }
        func kept(_ window: Int) -> [String] {
            let plan = ContextPlan(ModelContext())
            plan.profile.discover(.init(window: window))
            return plan.fit(turn, shot: shot).glances
        }
        #expect(kept(200_000).count == 9 && kept(200_000).last == turn.glances.last)
        #expect(kept(16_000) == Array(turn.glances.suffix(2)))
    }

    @Test(arguments: [true, false]) func theAgentPassesOnWhatALeftPageShowed(on: Bool) async throws {
        let pages = [page("Redwood", "Juniper"), page("Redwood", "Arrives 7 January", "Tracking"), page("Redwood", "Juniper"), page("Redwood", "Juniper")]
        let click = Step(.click(CGPoint(x: 500, y: 400), right: false, count: 1))
        let seen = Told(), brain = Teller(plans: [[click], [Step(.key("back"))], [click], [Step(.done("Redwood"))], [Step(.done("Redwood"))]], told: seen)
        let hands = Still(), looks = Reading(), shown = Mutex(0)
        let agent = DirectAgent(brain: brain, hands: hands, eyes: {
            try await Task.sleep(for: .milliseconds(30))
            return pages[min(shown.withLock { $0 += 1; return $0 } - 1, 3)]
        }, calm: { _, _ in }, status: { _ in })
        agent.recallsPages = on
        agent.takesPage = { looks.take($0) }; agent.readsPage = { looks.read($1) }
        agent.submit("Which arrives first?")
        for _ in 0..<400 where seen.turns.count < 4 { try await Task.sleep(for: .milliseconds(10)) }
        agent.cancel()
        let last = try #require(seen.turns.last)
        #expect(last.glances.contains { $0.contains("Arrives 7 January") } == on)
        #expect(seen.turns.first?.glances.isEmpty == true)
    }

    @MainActor private final class Told { var turns = [Turn]() }
    private struct Teller: Brain {
        let plans: [[Step]], told: Told
        func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
            let index = await MainActor.run { told.turns.append(turn); return told.turns.count - 1 }
            try await Task.sleep(for: .milliseconds(60))
            return plans[min(index, plans.count - 1)]
        }
    }
    @MainActor private final class Still: Acting { func perform(_ move: Move) async throws -> String { "sent" } }
}

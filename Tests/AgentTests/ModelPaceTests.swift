import Foundation
import Synchronization
import Testing
@testable import Agent

struct ModelPaceTests {
    @Test func deadlinesFollowBothSpeedsAndExpire() {
        let picker = ModelPace(), writer = ModelPace()
        func lead(_ limit: Int = 400, time: Double = 10) -> Int { picker.lead(limit: limit, writer: writer, at: time) }
        #expect(lead() == 400)
        picker.observe(.command(110), at: 1)
        #expect(lead(550) == 550)
        picker.observe(.command(130), at: 2)
        #expect(lead() == 150)
        #expect(lead(0) == 0)
        writer.observe(.command(100), at: 3)
        #expect(lead() == 40)
        writer.observe(.command(30), at: 4)
        #expect(lead() == 0)
        for _ in 0..<3 { writer.observe(.command(1200), at: 5) }
        #expect(lead() == 150)
        picker.observe(.command(9000), at: 6)
        #expect(lead() == 162)
        for _ in 0..<3 { picker.observe(.command(500), at: 7) }
        #expect(lead() == 400 && lead(550) == 550 && lead(650) == 625)
        for _ in 0..<3 { picker.observe(.command(40), at: 8) }
        #expect(lead() == 65)
        #expect(lead(time: 609) == 400)
    }

    @Test func lossesDoNotInventResponseTimesAndFastPicksCanRecover() {
        let picker = ModelPace(), writer = ModelPace()
        func lead() -> Int { picker.lead(limit: 650, writer: writer) }
        picker.observe(.command(160))
        picker.observe(.outrun)
        #expect(lead() == 200)
        picker.observe(.outrun)
        #expect(lead() == 0)
        picker.observe(.command(160))
        #expect(lead() == 200)
        picker.observe(.handoff(150))
        picker.observe(.handoff(150))
        #expect(lead() == 0)
        picker.observe(.command(150))
        #expect(lead() == 187)
    }

    @Test func switchingModelsRestoresOnlyTheirOwnTimings() throws {
        let service = try #require(URL(string: "https://one.example.invalid/v1"))
        let other = try #require(URL(string: "https://two.example.invalid/v1"))
        let model = UUID().uuidString
        let initial = ModelContext.profile(service, model: model)
        initial.decisions.observe(.command(80))
        initial.decisions.observe(.command(80))
        let writer = ModelContext.profile(service, model: model + "-writer").writing
        writer.observe(.command(20))
        let restored = ModelContext.profile(service, model: model)
        #expect(restored.decisions.lead(limit: 400, writer: restored.writing) == 105)
        #expect(restored.decisions.lead(limit: 400, writer: writer) == 0)
        #expect(ModelContext.profile(other, model: model).decisions.lead(limit: 400, writer: writer) == 400)
        #expect(ModelContext.profile(service, model: model + "-other").decisions.lead(limit: 400, writer: writer) == 400)
    }

    private struct Writer: Brain {
        let profile = ModelContext()
        var contextPlan: ContextPlan? { ContextPlan(profile) }
        func next(_ turn: Turn, shot: Shot) async throws -> [Step] { [Step(.type("draft"))] }
    }
    private let turn = Turn(request: "continue", earlier: [], done: [], app: "")
    private let frame = Shot(jpeg: Data(), width: 120, height: 120, bounds: CGRect(x: 0, y: 0, width: 120, height: 120))

    @Test(arguments: ["", "dynamic=1", "dynamic=0", "adaptive=0,dynamic=1"])
    func onlyAdaptiveRacesLearnFromHandoffs(setting: String) async throws {
        let writer = Writer(), tuning = Tuning(setting)
        let model = try #require(DecisionModel(rawValue: "test/any-model"))
        let pair = DecisionBrain(model, send: { _ in
            Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: tuning)
        for _ in 0..<2 { #expect(try await pair.next(turn, shot: frame) == [Step(.type("draft"))]) }
        let enabled = setting == "dynamic=1"
        #expect(!Tuning().dynamic && !Tuning.before.dynamic)
        #expect(pair.picker.profile.decisions.lead(limit: 400, writer: writer.profile.writing) == (enabled ? 0 : 400))
        let slower = ModelPace()
        slower.observe(.command(1000)); slower.observe(.command(1000))
        #expect(slower.lead(limit: 400, writer: writer.profile.writing) == (enabled ? 0 : 400))
    }

    @Test func failuresAndInterruptedRequestsDoNotCountAsHandoffs() async throws {
        let writer = Writer(), entered = AsyncStream<Void>.makeStream(), count = Mutex(0)
        let pair = DecisionBrain(.gemini, send: { _ in
            if count.withLock({ $0 += 1; return $0 }) == 1 { throw URLError(.cannotConnectToHost) }
            entered.continuation.finish()
            try await Task.sleep(for: .seconds(3))
            throw CancellationError()
        }, fallback: writer, appNames: [], tuning: Tuning("dynamic=1"))
        #expect(try await pair.next(turn, shot: frame) == [Step(.type("draft"))])
        var partial = turn
        partial.speaking = true
        let task = Task { try await pair.next(partial, shot: frame) }
        for await _ in entered.stream {}
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        let decisions = pair.picker.profile.decisions
        decisions.observe(.handoff(100))
        #expect(decisions.lead(limit: 550, writer: writer.profile.writing) == 550)
    }
}

extension ModelPaceTests {
    private struct DraftOnly: Brain {
        let profile = ModelContext()
        let draft: AsyncStream<Void>.Continuation
        var contextPlan: ContextPlan? { ContextPlan(profile) }
        func next(_ turn: Turn, shot: Shot) async throws -> [Step] { throw Issue("Expected streaming") }
        func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
            var preview = Step(.done("uncommitted"))
            preview.isDraft = true
            await each(preview)
            draft.finish()
            try await Task.sleep(for: .seconds(3))
        }
    }

    @Test func canceledDraftIsNotAWriterSpeedSample() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let writer = DraftOnly(draft: gate.continuation)
        let pair = DecisionBrain(.clefFlash, send: { _ in
            for await _ in gate.stream {}
            return Data(#"{"answers":{"action":{"choice":"escape","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("dynamic=1"))
        #expect(try await pair.next(turn, shot: frame) == [Step(.key("escape"))])
        let slow = ModelPace()
        slow.observe(.command(1500)); slow.observe(.command(1500))
        #expect(slow.lead(limit: 650, writer: writer.profile.writing) == 650)
    }
}

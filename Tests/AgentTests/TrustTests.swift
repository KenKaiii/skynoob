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
private let target = Move.click(CGPoint(x: 200, y: 100), right: false, count: 1)
private let other = Move.click(CGPoint(x: 600, y: 100), right: false, count: 1)

private struct Writer: Brain {
    let reply: [Step]
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] { reply }
}

/// How weak a decision model's answer is acted on, learnt from whether the writer names the same step.
@Suite struct TrustTests {
    private func click(_ sure: Double) -> String {
        #"{"answers":{"action":{"choice":"click","confidence":\#(sure)},"source":{"choice":"c0","confidence":1},"control":{"choice":"c0","confidence":1},"last":{"noul":0}}}"#
    }
    private func ask(_ reply: String, writer: [Step], setting: String = "", trust: Trust? = nil,
                     after done: [String] = []) async throws -> (steps: [Move], decision: ModelAttempt.Sample) {
        let marks = Marks(), turn = Turn(request: "press next", earlier: [], done: done, app: "")
        let pair = DecisionBrain(.gemini, send: { _ in Data(reply.utf8) }, fallback: Writer(reply: writer), appNames: [], tuning: Tuning(setting + ",listfirst=0"), trust: trust)
        let steps = try await Marks.$current.withValue(marks) { try await pair.next(turn, shot: frame) }
        return (steps.map(\.move), try #require(marks.attempts.first { $0.route == .gemini }))
    }

    @Test func actingStartsLowerIsLostAfterTwoMissesAndAnythingLowerIsEarned() {
        let trust = Trust()
        #expect(trust.floor("m") == 0.6 && trust.floor("m", done: true) == 0.7)
        // One miss is allowed; a second takes that step back, and the one above it stands until it misses twice too.
        trust.record("m", sure: 0.62, agreed: false)
        #expect(trust.floor("m") == 0.6)
        trust.record("m", sure: 0.63, agreed: false)
        #expect(trust.floor("m") == 0.65 && trust.floor("another") == 0.6)
        for sure in [0.66, 0.69] { trust.record("m", sure: sure, agreed: false) }
        #expect(trust.floor("m") == 0.7)
        // Below the start a step is earned: twenty answers there with nineteen in twenty agreeing.
        let earned = Trust()
        for _ in 0..<19 { earned.record("m", sure: 0.56, agreed: true) }
        #expect(earned.floor("m") == 0.6)
        earned.record("m", sure: 0.59, agreed: true)
        #expect(earned.floor("m") == 0.55)
        earned.record("m", sure: 0.57, agreed: false)
        #expect(earned.floor("m") == 0.55)
        earned.record("m", sure: 0.57, agreed: false)
        #expect(earned.floor("m") == 0.6)
        // A lower step is never believed past one above it that has not earned its place, and nothing at 0.7 or over is counted.
        let gap = Trust()
        for _ in 0..<30 { gap.record("m", sure: 0.52, agreed: true); gap.record("m", sure: 0.9, agreed: false); gap.record("m", sure: 0.3, agreed: true) }
        #expect(gap.floor("m") == 0.6 && gap.summary().contains("0.50 and up: the writer agreed 30 of 30"))
        for _ in 0..<20 { gap.record("m", sure: 0.55, agreed: true) }
        #expect(gap.floor("m") == 0.5)
        #expect(Trust().summary().contains("nothing learnt"))
        // Saying a request is finished starts at the usual mark and is learnt apart from acting.
        let apart = Trust()
        for _ in 0..<19 { apart.record("m", done: true, sure: 0.66, agreed: true) }
        #expect(apart.floor("m", done: true) == 0.7)
        apart.record("m", done: true, sure: 0.66, agreed: true)
        #expect(apart.floor("m") == 0.6 && apart.floor("m", done: true) == 0.65)
        #expect(apart.summary().contains("m is believed when it says a request is finished from 0.65 sure"))
    }

    @Test func whatWasLearntIsKeptAsYesAndNoAlone() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("skynoob-trust-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = Trust(file: file)
        for _ in 0..<20 { first.record("vendor/model", sure: 0.58, agreed: true) }
        #expect(Trust(file: file).floor("vendor/model") == 0.55)
        let kept = try String(contentsOf: file, encoding: .utf8)
        #expect(!kept.contains("press") && !kept.contains("Next"))
        let saved = try JSONDecoder().decode([String: [[Bool]]].self, from: Data(kept.utf8))
        #expect(saved["vendor/model"]?.map(\.count) == [0, 20, 0, 0])
    }

    @Test func anAnswerNotSureEnoughGoesToTheWriterAndIsHeldAgainstWhatTheWriterDid() async throws {
        let trust = Trust()
        var result = try await ask(click(0.57), writer: [Step(target), Step(.done(""))], trust: trust)
        #expect(result.steps == [target, .done("")])
        #expect(result.decision.handed == .unsure && result.decision.weak == "action" && result.decision.low == 0.57 && result.decision.agreed == true)
        result = try await ask(click(0.57), writer: [Step(other), Step(.done(""))], trust: trust)
        #expect(result.steps == [other, .done("")] && result.decision.agreed == false)
        #expect(trust.summary().contains("0.55 and up: the writer agreed 1 of 2"))
        // Too weak to have been taken at any mark: nothing to hold against the writer.
        result = try await ask(click(0.4), writer: [Step(target)], trust: trust)
        #expect(result.decision.handed == .unsure && result.decision.low == nil && result.decision.agreed == nil)
        // A bare done is the same only as a done with nothing to say.
        let done = #"{"answers":{"action":{"choice":"done","confidence":0.6}}}"#
        let acted = ["1. click “Next”"]
        #expect(try await ask(done, writer: [Step(.done(""))], trust: trust, after: acted).decision.agreed == true)
        #expect(try await ask(done, writer: [Step(.done("It is 4 pm."))], trust: trust, after: acted).decision.agreed == false)
        #expect(trust.summary().contains("0.55 and up: the writer agreed 1 of 2") && trust.floor("google/gemini-decision-2", done: true) == 0.7)
    }

    @Test func aWeakerAnswerIsActedOnFromTheStartOnceLearntOrWhenSetByHand() async throws {
        let plan = [Step(target), Step(.done("from the writer"))]
        // From the start 0.62 is acted on and 0.57 is not; with the learning off the mark is the usual 0.7.
        #expect(try await ask(click(0.62), writer: plan, trust: Trust()).decision.handed == nil)
        #expect(try await ask(click(0.57), writer: plan, trust: Trust()).decision.handed == .unsure)
        #expect(try await ask(click(0.62), writer: plan, setting: "trust=0").decision.handed == .unsure)
        let learnt = Trust()
        for _ in 0..<20 { learnt.record("google/gemini-decision-2", sure: 0.56, agreed: true) }
        for (setting, trust) in [("", learnt), ("floor=0.55", nil), ("floor=0.55,trust=0", Trust())] as [(String, Trust?)] {
            let result = try await ask(click(0.57), writer: plan, setting: setting, trust: trust)
            #expect(result.steps.first == target && result.decision.handed == nil && result.decision.low == 0.57, "\(setting)")
        }
        // What was learnt about acting says nothing about when a request is finished.
        let done = #"{"answers":{"action":{"choice":"done","confidence":0.62}}}"#
        #expect(try await ask(done, writer: plan, trust: learnt, after: ["1. click “Next”"]).decision.handed == .unsure)
        // Still under the mark that was reached.
        #expect(try await ask(click(0.52), writer: plan, trust: learnt).decision.handed == .unsure)
        #expect(Tuning("floor=0.6").floor == 0.6 && Tuning("floor=0.2").floor == 0.5 && Tuning("floor=0").floor == 0 && Tuning().floor == 0)
        #expect(Tuning().backup && Tuning().trust && !Tuning("backup=0").backup && !Tuning("trust=0").trust)
    }

    @Test func aScrollItIsSureOfGoesTheUsualDistanceWhenItIsNotSureHowFar() async throws {
        let answers = #""action":{"choice":"scroll_down","confidence":1},"source":{"choice":"c0","confidence":1},"control":{"choice":"c0","confidence":1}"#
        func reply(_ sure: Double) -> String { "{\"answers\":{\(answers),\"distance\":{\"choice\":\"n3\",\"confidence\":\(sure)},\"last\":{\"noul\":0}}}" }
        let at = CGPoint(x: 200, y: 100)
        let writer = [Step(.scroll(at, dx: 0, dy: 3)), Step(.done(""))]
        let usual = try await ask(reply(0.4), writer: writer)
        #expect(usual.steps.first == .scroll(at, dx: 0, dy: 5) && usual.decision.handed == nil)
        // As it was: the whole step went to the writer, and the log now says which answer was the weak one.
        let before = try await ask(reply(0.4), writer: writer, setting: "distance=0")
        #expect(before.steps == writer.map(\.move) && before.decision.handed == .unsure && before.decision.weak == "distance")
        // A distance it is sure of is still the one used.
        #expect(try await ask(reply(0.9), writer: writer).steps.first == .scroll(at, dx: 0, dy: 3))
        #expect(Tuning().distance && !Tuning.before.distance && !Tuning("distance=0").distance)
    }
}

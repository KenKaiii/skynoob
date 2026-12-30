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

private actor Writer: Brain {
    private let delay: Int, reply: [Step]
    init(after delay: Int, _ reply: [Step]) { self.delay = delay; self.reply = reply }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        try await Task.sleep(for: .milliseconds(delay))
        return reply
    }
}

/// The decision model asked twice at once, with the picture and from the list of controls alone (`listfirst`).
@Suite struct ListFirstTests {
    private func click(_ point: CGPoint) -> Move { .click(point, right: false, count: 1) }
    private func answer(_ action: String, last: Int = 0) -> Data {
        Data(#"{"answers":{"action":{"choice":"\#(action)","confidence":1},"source":{"choice":"c0","confidence":1},"control":{"choice":"c0","confidence":1},"last":{"noul":\#(last)}}}"#.utf8)
    }
    private func pictured(_ body: Data) -> Bool { String(decoding: body, as: UTF8.self).contains("image_url") }

    @Test func aStepFromTheListGoesAheadAndTheAnswerThatSawThePictureEndsTheRequest() async throws {
        let asked = Mutex([Bool]())
        let pair = DecisionBrain(.gemini, send: { body in
            let seen = pictured(body)
            asked.withLock { $0.append(seen) }
            // From the list it also says the request ends here, which is not believed without the picture.
            guard seen else { return answer("click", last: 1) }
            try await Task.sleep(for: .milliseconds(80))
            return answer("click", last: 1)
        }, fallback: Writer(after: 3_000, [Step(click(target)), Step(.done("late"))]), appNames: [], tuning: Tuning("listfirst=1"))
        let marks = Marks(), began = Marks.now
        let steps = try await Marks.$current.withValue(marks) {
            try await pair.next(Turn(request: "press next", earlier: [], done: [], app: ""), shot: frame)
        }
        #expect(steps.map(\.move) == [click(target), .done("")])
        #expect(marks.detail.contains("from the list") && marks.detail.contains("picture agreed"))
        #expect(asked.withLock { $0.sorted { !$0 && $1 } } == [false, true] && Marks.now - began < 2)
    }

    /// Repeating a click either does it again or undoes it, so the second one is the writer's to decide.
    @Test(arguments: [true, false]) func aClickItWouldRepeatOnTheSameThingIsLeftToTheWriter(on: Bool) async throws {
        let pair = DecisionBrain(.gemini, send: { _ in answer("click") }, fallback: Writer(after: 150, [Step(.wait(2))]), appNames: [],
                                 tuning: Tuning("again=\(on ? 1 : 0)"))
        var turn = Turn(request: "join the network", earlier: [], done: ["1. click → ATTEMPTED: pressed"], app: "")
        turn.lastClick = .init(point: CGPoint(x: target.x + 3, y: target.y), label: nil)
        #expect(try await pair.next(turn, shot: frame).map(\.move) == [on ? .wait(2) : click(target)])
        // Somewhere else, or something else in that place by now, is a new step.
        for other in [Turn.Click(point: CGPoint(x: 600, y: 100), label: nil), .init(point: target, label: "Close")] {
            turn.lastClick = other
            #expect(try await pair.next(turn, shot: frame).map(\.move) == [click(target)])
        }
    }

    @Test func aSecondClickElsewhereOnTheSameWideControlIsLeftToTheWriterToo() async throws {
        var shot = frame
        let window = WindowKey(pid: 4242, id: 7, bounds: shot.bounds)
        shot.windows = [window]; shot.controls[0].window = window
        let pair = DecisionBrain(.gemini, send: { _ in answer("click") }, fallback: Writer(after: 150, [Step(.wait(2))]), appNames: [], tuning: Tuning())
        var turn = Turn(request: "press next", earlier: [], done: ["1. click → ATTEMPTED: clicked"], app: "")
        turn.lastClick = .init(point: CGPoint(x: target.x + 40, y: target.y), label: "Next")
        #expect(try await pair.next(turn, shot: shot).map(\.move) == [.wait(2)])
        for other in [Turn.Click(point: CGPoint(x: 600, y: 100), label: "Next"), .init(point: CGPoint(x: target.x + 40, y: target.y), label: "Other")] {
            turn.lastClick = other
            #expect(try await pair.next(turn, shot: shot).map(\.move) == [click(target)])
        }
    }

    @Test func finishedIsNeverBelievedFromTheListAlone() async throws {
        let pair = DecisionBrain(.gemini, send: { body in
            guard pictured(body) else { return answer("done") }
            try await Task.sleep(for: .milliseconds(80))
            return answer("click")
        }, fallback: Writer(after: 400, [Step(click(CGPoint(x: 600, y: 100)))]), appNames: [], tuning: Tuning("listfirst=1"))
        let marks = Marks()
        let steps = try await Marks.$current.withValue(marks) {
            try await pair.next(Turn(request: "press next", earlier: [], done: [], app: ""), shot: frame)
        }
        #expect(steps.map(\.move) == [click(target)] && !marks.detail.contains("from the list"))
    }

    /// Something drawn over a control is not on the list. When the control a list step names is not what lies at that point in its window,
    /// the step waits for the answer that saw the picture, and that answer's own step is the one taken.
    @Test(arguments: [true, false]) func aListedControlWithSomethingOverItIsLeftToThePicture(covered: Bool) async throws {
        var shot = frame
        shot.controls[0].window = WindowKey(pid: 4242, id: 7, bounds: shot.bounds)
        let asked = Mutex([CGPoint]())
        var pair = DecisionBrain(.gemini, send: { body in
            guard pictured(body) else { return answer("click") }
            try await Task.sleep(for: .milliseconds(120))
            // With the picture it points at the other control: what is really there to press.
            let other = #"{"choice":"c1","confidence":1}"#
            return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":\#(other),"control":\#(other),"last":{"noul":0}}}"#.utf8)
        }, fallback: Writer(after: 3_000, []), appNames: [], tuning: Tuning("listfirst=1"))
        pair.onTop = { place, point, pid in
            #expect(Thread.isMainThread)
            asked.withLock { $0.append(point) }
            return !covered && pid == 4242 && place.contains(point)
        }
        let marks = Marks()
        let steps = try await Marks.$current.withValue(marks) {
            try await pair.next(Turn(request: "press next", earlier: [], done: [], app: ""), shot: shot)
        }
        #expect(asked.withLock { $0 } == [target])
        #expect(steps.first?.move == click(covered ? CGPoint(x: 600, y: 100) : target))
        #expect(marks.detail.contains("covered, left to the picture") == covered && marks.detail.contains("from the list") == !covered)
        // The run log says so with a yes on the attempt that asked from the list, and nothing else about it.
        #expect(marks.attempts.contains { $0.covered == true } == covered)
    }

    /// `glance`: the decision model is sent the same look with fewer pixels. Positions in its question are in that smaller picture, and the
    /// step it names is still the same place on the screen.
    @Test func aSmallerPictureForTheDecisionModelIsTheSameScreen() async throws {
        var look = try Race.picture(.library, title: "", grain: 9)
        let item = try #require(look.controls.first?.items.first)
        look.controls[0].items = [item]
        let sent = Mutex([Data]())
        let pair = DecisionBrain(.gemini, send: { body in
            sent.withLock { $0.append(body) }
            return answer("click", last: 1)
        }, fallback: Writer(after: 3_000, []), appNames: [], tuning: Tuning("glance=588,listfirst=0"))
        let steps = try await pair.next(Turn(request: "press it", earlier: [], done: [], app: ""), shot: look)
        #expect(steps.first?.move == click(item.point))
        let body = String(decoding: try #require(sent.withLock { $0.first }), as: UTF8.self)
        let start = try #require(body.range(of: "base64,")?.upperBound), end = try #require(body[start...].firstIndex(of: "\""))
        let picture = try #require(Data(base64Encoded: String(body[start..<end]).replacingOccurrences(of: "\\/", with: "/")))
        let small = try #require(look.scaled(to: 588, quality: Tuning().quality))
        #expect(picture == small.jpeg && small.width == 588 && small.height == 368 && small.bounds == look.bounds && picture.count < look.jpeg.count / 2)
        // The control's position is written in the smaller picture's own pixels.
        #expect(body.contains("\(Int(item.point.x * 0.5)),\(Int(item.point.y * 0.5))"))
        #expect(Tuning().glance == 0 && Tuning("glance=588").glance == 588 && Tuning("glance=0").glance == 0 && look.scaled(to: 2_000, quality: 0.7) == nil)
    }

    @Test func leftOffTheDecisionModelIsAskedOnceAndWithThePicture() async throws {
        #expect(Tuning().listFirst && !Tuning("listfirst=0").listFirst && !Tuning.before.listFirst)
        let asked = Mutex([Bool]())
        let pair = DecisionBrain(.gemini, send: { body in
            asked.withLock { $0.append(pictured(body)) }
            return answer("click", last: 1)
        }, fallback: Writer(after: 3_000, []), appNames: [], tuning: Tuning("listfirst=0"))
        let steps = try await pair.next(Turn(request: "press next", earlier: [], done: [], app: ""), shot: frame)
        #expect(steps.map(\.move) == [click(target), .done("")] && asked.withLock { $0 } == [true])
    }
}

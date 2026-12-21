import CoreText
import Foundation
import ImageIO
import Synchronization
import Testing
@testable import Agent

private enum Workflow: String, CaseIterable, Sendable {
    case compare, recover, draft, popup

    var request: String {
        switch self {
        case .compare, .recover: "Select the cheapest space with at least seven seats"
        case .draft: "Open the caption field and write a short headline about the coast"
        case .popup: "Open the project and pin the outline"
        }
    }
}

// Only delivered input changes the generated screen. A successful click can still select the wrong row.
@MainActor private final class Workspace: Acting {
    let work: Workflow
    var effects = [String](), fresh = [Int](), looks = 0
    init(_ work: Workflow) { self.work = work }

    var rows: [String] {
        switch work {
        case .compare, .recover:
            let offers = ["Pine: 6 seats, $98", "Oak: 9 seats, $155", "Dune: 7 seats, $144"]
            return effects.isEmpty ? offers : [offers[2], offers[0], offers[1]]
        case .draft: return effects.isEmpty ? ["Add caption"] : ["Caption: " + effects.dropFirst().joined()]
        case .popup: return [["Project"], ["Welcome tour"], ["Outline", "Pin outline"], ["Pinned"]][min(3, effects.count)]
        }
    }

    func look(fresh check: Bool = false) throws -> Shot {
        if check { fresh.append(looks) }
        looks += 1
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 300)
        let canvas = try #require(CGContext(data: nil, width: 600, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        canvas.setFillColor(gray: 1, alpha: 1); canvas.fill(bounds)
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        var controls = WindowControls(receivesKeys: true, title: "Workspace")
        for (index, label) in rows.enumerated() {
            let point = CGPoint(x: 300, y: 50 + index * 100), selected = effects.last == label
            controls.items.append(.init(kind: "Button", name: label, point: point, selected: selected))
            let line = NSAttributedString(string: (selected ? "Selected: " : "") + label, attributes: [.init(kCTFontAttributeName as String): font])
            canvas.textPosition = CGPoint(x: 32, y: 290 - point.y)
            CTLineDraw(CTLineCreateWithAttributedString(line), canvas)
        }
        let data = NSMutableData(), image = try #require(canvas.makeImage())
        let output = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, nil)
        try #require(CGImageDestinationFinalize(output))
        var shot = Shot(jpeg: data as Data, width: 600, height: 300, bounds: bounds)
        shot.controls = [controls]
        return shot
    }

    func perform(_ move: Move) async throws -> String {
        switch move {
        case .click(let point, false, 1):
            let row = try #require(rows.indices.first { point == CGPoint(x: 300, y: 50 + 100 * $0) })
            effects.append(rows[row])
        case .type(let part) where work == .draft && effects.first == "Add caption": effects.append(part)
        case .key("tab") where work == .draft: effects.append("Tab")
        case .key("escape") where rows == ["Welcome tour"]: effects.append("Dismissed")
        default: throw Agent.Issue("Unexpected input")
        }
        return "sent"
    }
}

private actor WorkflowWriter: Brain {
    let work: Workflow
    var checks = [Bool]()
    init(_ work: Workflow) { self.work = work }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        checks.append(turn.writerContinuation)
        let items = try #require(shot.controls.first?.items)
        if work == .draft {
            #expect(turn.done.count == 1 && items.first?.name == "Caption: ")
            return [Step.typed("Coast", more: true), Step.typed(" at dawn"), Step(.done(""))]
        }
        if turn.done.isEmpty {
            let target = items[work == .recover ? 1 : 2]
            return [Step(.click(target.point, right: false, count: 1))]
        }
        #expect(turn.done.last?.contains("ATTEMPTED") == true)
        let selected = items.first { $0.selected }
        let actual = try #require(selected)
        #expect(actual.name == (work == .recover ? "Oak: 9 seats, $155" : "Dune: 7 seats, $144"))
        if work == .recover { return [Step(.click(items[0].point, right: false, count: 1))] }
        return [Step(.done(""))]
    }
}

private actor DelayedWriter: Brain {
    var started = false, cancelled = false
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        #expect(turn.writerContinuation)
        started = true
        do { try await Task.sleep(for: .seconds(5)) } catch { cancelled = true }
        return [Step(.type("stale caption")), Step(.done(""))]
    }
}

// The relay these check (the writer asked only once the decision model hands over) is what `together=0,carry=0` keeps, and their
// decision model is scripted one reply a look, which is the single question `listfirst=0` asks.
@MainActor @Suite struct HandoffTests {
    private static let relay = "together=0,carry=0,listfirst=0"
    @Test(arguments: DecisionModel.allCases + [DecisionModel(rawValue: "local/custom")].compactMap { $0 }, Workflow.allCases)
    fileprivate func generatedScreens(model: DecisionModel, work: Workflow) async throws {
        let pairs = Int(ProcessInfo.processInfo.environment["SKYNOOB_HANDOFF_PAIRS"] ?? "") ?? 0
        for index in 0...max(0, pairs) {
            for direct in [true, false].shuffled() {
                let time = try await run(work, model: model, direct: direct)
                if index > 0 { print("HANDOFF", work.rawValue, index, direct ? "direct" : "recheck", time) }
            }
        }
    }

    private func run(_ work: Workflow, model: DecisionModel, direct: Bool, fresh: Bool = false) async throws -> Int {
        let board = Workspace(work), writer = WorkflowWriter(work), calls = Mutex(0)
        let next = direct ? "writer" : "other"
        let pair = DecisionBrain(model, send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let questions = try #require(body["questions"] as? [String: [String: Any]])
            #expect((questions["action"]?["instructions"] as? String)?.contains("comparing alternatives") == true)
            #expect((questions["next"]?["criteria"] as? [String: String])?["writer"] != nil)
            let index = calls.withLock { $0 += 1; return $0 - 1 }
            switch (work, index) {
            case (.compare, 0), (.recover, 0):
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1},"next":{"choice":"\#(next)","confidence":1}}}"#.utf8)
            case (.draft, 0):
                return Data(#"""
                {"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},
                "control":{"choice":"c0","confidence":1},"next":{"choice":"\#(next)","confidence":1},"last":{"noul":0}}}
                """#.utf8)
            case (_, 1) where !direct && work != .popup:
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            case (.popup, 0):
                return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},"control":{"choice":"c0","confidence":1}}}"#.utf8)
            case (.popup, 1): return Data(#"{"answers":{"action":{"choice":"escape","confidence":1}}}"#.utf8)
            case (.popup, 2):
                return Data(#"""
                {"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c1","confidence":1},"control":{"choice":"c1","confidence":1},"last":{"noul":1}}}
                """#.utf8)
            default: return Data(#"{"answers":{"action":{"choice":"done","confidence":1}}}"#.utf8)
            }
        }, fallback: writer, appNames: [], tuning: Tuning(Self.relay))
        var status: DirectAgent.Status?, end = 0.0
        let agent = DirectAgent(brain: pair, hands: board, eyes: { try await board.look() }, calm: { _, _ in }, rounds: 4, status: { status = $0; end = Marks.now })
        agent.recoveryEyes = { try await board.look(fresh: true) }
        agent.freshChecks = fresh
        defer { agent.cancel() }
        let start = Marks.now
        agent.submit(work.request)
        for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(status == .finished(""))
        // A writer check looks through the stream like any other look; the one-off picture is the older setting.
        #expect(board.fresh == (fresh && direct && work != .popup ? [1] : []))
        let decisions = work == .recover ? 2 : 1
        #expect(calls.withLock { $0 } == (work == .popup ? 3 : decisions + (direct ? 0 : 1)))
        switch work {
        case .compare, .recover:
            #expect(await writer.checks == [false, direct])
            #expect(board.effects == (work == .compare ? ["Dune: 7 seats, $144"] : ["Oak: 9 seats, $155", "Dune: 7 seats, $144"]))
        case .draft:
            #expect(await writer.checks == [direct])
            #expect(board.effects == ["Add caption", "Coast", " at dawn"])
        case .popup:
            #expect(await writer.checks.isEmpty)
            #expect(board.effects == ["Project", "Dismissed", "Pin outline"])
        }
        return Int(((end - start) * 1_000_000).rounded())
    }

    @Test func changingTheGoalDuringTheWriterCheckDropsItsReply() async throws {
        let board = Workspace(.draft), writer = DelayedWriter()
        let calls = Mutex(0)
        let pair = DecisionBrain(.gemini, send: { data in
            if calls.withLock({ $0 += 1; return $0 }) == 1 {
                return Data(#"""
                {"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},
                "next":{"choice":"writer","confidence":1},"last":{"noul":0}}}
                """#.utf8)
            }
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            #expect(state.contains("Leave the caption blank"))
            return Data(#"{"answers":{"action":{"choice":"tab","confidence":1},"last":{"noul":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning(Self.relay))
        var status: DirectAgent.Status?
        let agent = DirectAgent(brain: pair, hands: board, eyes: { try await board.look() }, calm: { _, _ in }, rounds: 4, status: { status = $0 })
        defer { agent.cancel() }
        agent.submit(Workflow.draft.request)
        for _ in 0..<400 where !(await writer.started) { try await Task.sleep(for: .milliseconds(5)) }
        try #require(await writer.started)
        agent.submit("Leave the caption blank and tab out instead")
        for _ in 0..<400 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(status == .finished(""))
        #expect(await writer.cancelled)
        #expect(calls.withLock { $0 } == 2 && board.effects == ["Add caption", "Tab"])
    }

    // One run only: these render pictures on the main actor, and more of them slow the timing tests that share it.
    @Test func theOneOffPictureForAWriterCheckIsStillASwitch() async throws {
        _ = try await run(.compare, model: .gemini, direct: true, fresh: true)
    }

    @Test func aStepCalledLastEndsTheRequestAndTheLogSaysWhatWasChosen() async throws {
        let frame = try Workspace(.draft).look()
        let turn = Turn(request: Workflow.draft.request, earlier: [], done: [], app: "")
        for (setting, ends, strict) in [("", true, false), ("finish=0", false, false), ("last=0", true, true)] {
            let asked = Mutex("")
            let pair = DecisionBrain(.gemini, send: { data in
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let questions = try #require(body["questions"] as? [String: [String: Any]])
                asked.withLock { $0 = questions["last"]?["instructions"] as? String ?? "" }
                return Data(#"""
                {"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},
                "next":{"choice":"writer","confidence":0.904},"last":{"noul":0.93}}}
                """#.utf8)
            }, fallback: WorkflowWriter(.draft), appNames: [], tuning: Tuning(setting.isEmpty ? Self.relay : Self.relay + "," + setting))
            let marks = Marks()
            let steps = try await Marks.$current.withValue(marks) { try await pair.next(turn, shot: frame) }
            #expect(steps.count == (ends ? 2 : 1) && steps.first?.nextLook == .writer, "\(setting)")
            if ends { #expect(steps.last == Step(.done(""))) }
            #expect(asked.withLock { $0 }.contains("needs verification") == strict)
            let attempt = try #require(marks.attempts.first)
            #expect(attempt.chose == "click" && attempt.sure == 1 && attempt.last == 0.93 && attempt.next == "writer" && attempt.nextSure == 0.9)
        }
    }

    @Test func onlyConfidentCurrentDecisionsCanAssignTheNextLook() async throws {
        let frame = try Workspace(.compare).look()
        for (action, score, speaking, setting) in [(1.0, 0.4, false, ""), (0.3, 1.0, false, ""), (1.0, 1.0, true, ""), (1.0, 1.0, false, "forecast=0")] {
            let pair = DecisionBrain(.gemini, send: { _ in
                Data(#"{"answers":{"action":{"choice":"think","confidence":\#(action)},"next":{"choice":"writer","confidence":\#(score)}}}"#.utf8)
            }, fallback: WorkflowWriter(.compare), appNames: [], tuning: Tuning(setting))
            let turn = Turn(request: "choose one", speaking: speaking, earlier: [], done: [], app: "")
            let result = try await pair.next(turn, shot: frame)
            #expect(result.count == 1 && result.first?.nextLook == nil)
        }
        for coordinates in [Briefing.Coordinates.pixels, .thousand] {
            #expect(Briefing.instructions(coordinates).contains(Briefing.selection))
        }
    }
}

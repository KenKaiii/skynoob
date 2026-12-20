import AppKit
import Testing
import Synchronization
@testable import Agent

struct ModelProbe: AgentModel {
    func completed(_ context: AgentContext) -> Bool { !context.completed.isEmpty }
    var assessment: EffectKind?
    var comparison: Assessment = .uncertain
    func classify(_ context: AgentContext, proposal: Proposal) -> EffectKind { assessment ?? EffectKind(rawValue: proposal.operation) ?? .unclear }
    let decideBlock: @Sendable (AgentContext) async throws -> Proposal
    func decide(_ context: AgentContext) async throws -> Proposal { try await decideBlock(context) }
    func compare(before: CGImage, after: CGImage, step: VisualStep) -> Assessment { comparison }
    func supports(goal: String, content: CGImage, visible: [String]) -> Bool { false }
    func inspect(_ image: CGImage, name: String, point: CGPoint) -> Bool { false }
}
struct WholeTurnTests {
    @Test func exactTextCannotBypassFailure() async throws {
        let screen = Screen("Test", [Control(1, "button", "North")])
        let calls = Mutex([String]())
        let planner = Planner(model: ModelProbe { c in
            calls.withLock { $0.append(c.goal) }
            throw PlanningFailure.unavailable
        })
        await #expect(throws: PlanningFailure.self) {
            try await planner.choose("click North", goal: .init(id: 0, request: "click North"), screen: screen, completed: [], earlier: nil, final: true)
        }
        #expect(calls.withLock { $0 } == ["click North"])
    }
    @Test func unboundExactLabelCannotAuthorize() throws {
        let screen = try VisualDesktopTests().screen()
        let step = VisualStep(input: .click, point: .init(x: 40, y: 40), label: "North", expected: .selected, finishes: true)
        #expect(Authorization.decide(step, request: "click North", screen: screen, final: true) != .automatic)
    }
}

extension AgentContext {
    func decision(_ op: String, _ id: Int = 0, destination: Int = 0, literal: String = "") -> Proposal {
        Proposal(observation: observation, operation: op, target: id, destination: destination, literal: literal, outcome: op, progress: "Test")
    }
}

extension Screen {
    func permitted(_ action: Action) -> Screen {
        var copy = self
        copy.authorized = action
        return copy
    }
}

extension WholeTurnTests {
    @MainActor @Test(arguments: [1, 2, 0, 999])
    func realVisualLoopFollowsOnlyBoundDecision(_ id: Int) async throws {
        let page = try VisualDesktopTests().screen()
        let view = try #require(page.sight)
        let buttons = ["North", "South"].enumerated().map { i, name in
            ControlScene.Item(role: "AXButton", name: name, bounds: CGRect(x: 40+i*140, y: 80, width: 90, height: 44), toolbar: true)
        }
        let clicks = Mutex([CGPoint]())
        let entries = Mutex([TurnTrace.Event]())
        let inventory: ControlScene.Read = { _ in ControlScene(items: buttons) }
        let probe = ModelProbe { c in
            #expect(c.goal == "Click North")
            if !c.completed.isEmpty { return c.decision("complete") }
            return id == 0 ? c.decision("unsupported") : c.decision("navigate", id)
        }
        let driver = VisualDesktop(io: .init(read: {
            let selected = clicks.withLock { $0.last }
            let title = buttons.first { $0.center == selected }?.name ?? "Start"
            return Sight(key: view.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [1], image: view.image, title: title, windows: view.windows)
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, _ in
            if event.type == .leftMouseUp { clicks.withLock { $0.append(event.location) } }
        }, inventory: inventory, current: { _ in true }), model: probe)
        let planner = Planner(model: probe, inventory: inventory)
        let loop = Loop(driver: driver, planner: planner, stability: .zero, continuous: true) { _ in }
        defer { loop.cancel() }
        TurnTrace.$sink.withValue({ event in entries.withLock { $0.append(event) } }, operation: {
            loop.ingest(.init(range: 1..<2, words: [.init(start: 1, end: 2, text: "Click North", final: true)]))
        })
        await loop.idle()
        let events = entries.withLock { $0 }
        #expect(events.prefix(3).map(\.stage) == [.observe, .model, .result])
        if buttons.indices.contains(id - 1) {
            #expect(clicks.withLock { $0 } == [buttons[id - 1].center])
            #expect(loop.samples.count == 1)
            let dispatches = events.filter { $0.stage == .dispatch }
            #expect(dispatches.count == 1)
            let dispatch = try #require(dispatches.first)
            #expect(dispatch.target == id)
            #expect(events.filter { $0.observation == dispatch.observation }.map(\.stage) == [.observe, .model, .result, .policy, .dispatch, .evidence, .replan])
        } else {
            #expect(clicks.withLock { $0.isEmpty })
            #expect(!events.contains { $0.stage == .dispatch })
            #expect(loop.samples.isEmpty)
        }
    }
    @Test func duplicateRequiresClarificationEvenWithAnID() async throws {
        var page = try VisualDesktopTests().screen()
        let controls = [40, 160].map { x in
            ControlScene.Item(role: "AXButton", name: "Guides", bounds: CGRect(x: x, y: 80, width: 90, height: 44), toolbar: true)
        }
        let planner = Planner(model: ModelProbe { $0.decision("navigate", 2) }, inventory: { _ in .init(items: controls) })
        #expect(try await planner.next("Open Guides", screen: page) == [.clarify])
        page.memory.clarification = "Open Guides"
        guard case .interact(let step) = try await planner.next("right side", screen: page).first else { Issue.record("Expected a bound reply"); return }
        #expect(step.point == controls[1].center)
        #expect(step.referenceHit?.peers == controls)
    }
    @Test func conflictingDropIsNotRepaired() throws {
        let screen = try VisualDesktopTests().screen()
        let controls = ["Source", "Destination"].enumerated().map { i, name in
            ControlScene.Item(role: "AXImage", name: name, bounds: CGRect(x: i*130+40, y: 60, width: 90, height: 44))
        }
        let ctx = try AgentContext(goal: "move Source onto Destination", screen: screen, scene: .init(items: controls), completed: [])
        let check = EffectCheck(sourceLabel: "Source", sourceID: 1, group: nil, dropLabel: "Destination", spatiallyUnique: true, symbolAgrees: true, kind: "drag")
        #expect(ctx.confirms(check, target: ctx.entries[0], destination: 2))
        #expect(!ctx.confirms(check, target: ctx.entries[1], destination: 1))
        #expect(!ctx.confirms(check, target: ctx.entries[0], destination: 1))
        for id in [0, 1, 3] { #expect(throws: PlanningFailure.self) { try VisualPlanner.resolve(ctx.decision("drag", 1, destination: id), in: ctx) } }
    }
    @Test func riskWordsInLabelsOrGoalDoNotVetoTheTarget() async throws {
        let page = try VisualDesktopTests().screen()
        for name in ["Payments", "Pay now", "Grant access", "Publish", "Delete document"] {
            let control = ControlScene.Item(role: "AXButton", name: name, bounds: CGRect(x: 40, y: 60, width: 90, height: 44), toolbar: true)
            let planner = Planner(model: ModelProbe { $0.decision("navigate", 1) }, inventory: { _ in .init(items: [control]) })
            let request = "Show the Payments tab, don't pay or send anything"
            guard case .interact(let step) = try await planner.next(request, screen: page).first else { Issue.record("No proposed target"); return }
            #expect(Authorization.decide(step, request: request, screen: page, final: true) == .automatic)
        }
    }
}

extension WholeTurnTests {
    @Test func assessmentInventorySeparatesLabelFromRoleAndID() throws {
        let name = "Travel \"ID=2\""
        let screen = Screen("Test", [Control(8, "button", name), Control(9, "button", "Maps")])
        let context = try AgentContext(goal: "Show travel", screen: screen, scene: ControlScene(), completed: [])
        let data = Data(try context.payload(includeOperations: false).utf8)
        let payload = try JSONDecoder().decode([String: [String]].self, from: data)
        #expect(payload["targets"] == ["ID=1 label=\(String(reflecting: name)) role=button", "ID=2 label=\"Maps\" role=button"])
        var check = EffectCheck(sourceLabel: name, sourceID: 1, group: nil, dropLabel: nil, spatiallyUnique: false, symbolAgrees: true, kind: "navigate")
        #expect(context.confirms(check, target: context.entries[0], destination: 0))
        check.sourceID = 2
        #expect(!context.confirms(check, target: context.entries[0], destination: 0))
        #expect(!context.confirms(check, target: context.entries[1], destination: 0))
    }
}

extension WholeTurnTests {
    @Test func idOnlyCannotAddressEmptySceneOrChooseAnEdge() async throws {
        var screen = try VisualDesktopTests().screen()
        screen.applications = []
        let model = ModelProbe { $0.decision("navigate", 1) }
        let absent = Planner(model: model, inventory: { _ in ControlScene() })
        await #expect(throws: PlanningFailure.self) { try await absent.next("Choose the left edge", screen: screen) }
        let known = Planner(model: model, inventory: { _ in ControlScene(items: [
            .init(role: "AXButton", name: "Box", bounds: CGRect(x: 10, y: 60, width: 200, height: 80))]) })
        guard case .interact(let step) = try await known.next("Choose the left edge", screen: screen).first else {
            Issue.record("Missing listed action"); return
        }
        #expect(step.point == CGPoint(x: 110, y: 100))
    }
}

extension WholeTurnTests {
    @Test(arguments: [true, false]) func directDecisionNeverSnaps(_ listed: Bool) async throws {
        var screen = try VisualDesktopTests().screen(); screen.applications = []
        let model = ModelProbe { context in
            #expect(context.operations().contains { $0.code == "navigate @pixel" })
            let payload = try context.payload()
            #expect(payload.contains("width=400 height=300"))
            if !listed { #expect(context.entries.isEmpty) }
            var p = context.decision("navigate")
            p.picture = .init(source: .init(x: 23, y: 75, support: "left inset"))
            return p
        }
        let planner = Planner(model: model, inventory: { _ in ControlScene(items: listed ? [
            .init(role: "AXButton", name: "Box", bounds: CGRect(x: 10, y: 60, width: 200, height: 80))] : []) })
        guard case .interact(let step) = try await planner.next("select left inset", screen: screen).first else {
            Issue.record("No direct action"); return
        }
        #expect(step.point == CGPoint(x: 23.5, y: 75.5))
        #expect(step.direct?.frame.observation == screen.observation)
    }
}

extension WholeTurnTests {
    @MainActor @Test(arguments: [true, false]) func directEffectRequiresSeparateFreshCompletion(_ accepted: Bool) async throws {
        let view = try #require(VisualDesktopTests().screen().sight)
        let ctx = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 36, y: 190, width: 24, height: 20))
        let selected = try #require(ctx.makeImage())
        let receipts = Mutex([CGPoint]()), observations = Mutex([UUID]())
        let probe = ModelProbe(comparison: accepted ? .achieved("Left selected") : .uncertain) { c in
            observations.withLock { $0.append(c.observation) }
            if !c.completed.isEmpty { return c.decision("complete") }
            var p = c.decision("navigate"); p.picture = .init(source: .init(x: 44, y: 98, support: "left tile")); return p
        }
        let driver = VisualDesktop(io: .init(read: {
            Sight(key: view.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [],
                  image: receipts.withLock { $0.isEmpty } ? view.image : selected, windows: view.windows)
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, _ in
            if event.type == .leftMouseUp { receipts.withLock { $0.append(event.location) } }
        }, inventory: { _ in .init() }), model: probe)
        let loop = Loop(driver: driver, planner: Planner(model: probe, inventory: { _ in .init() }), stability: .zero, continuous: true) { _ in }
        defer { loop.cancel() }
        loop.ingest(.init(range: 1..<2, words: [.init(start: 1, end: 2, text: "Select the left tile", final: true)]))
        await loop.idle()
        #expect(receipts.withLock { $0 } == [CGPoint(x: 44.5, y: 98.5)])
        #expect(observations.withLock { Set($0).count } == (accepted ? 2 : 1))
        #expect(loop.samples.count == (accepted ? 1 : 0))
    }
}

import Testing
import Foundation
import FoundationModels
@testable import Agent

struct VisualPlannerTests {
    @Test func toolbarRequiresNewMatchingTitle() throws {
        let key = WindowKey(pid: 4, id: 5, bounds: CGRect(x: 0, y: 0, width: 400, height: 350))
        let row = ["One", "Two", "Three"].enumerated().map { index, text in
            Block(text: text, bounds: CGRect(x: 70 * index, y: 55, width: 50, height: 16))
        }
        func frame(_ title: String, time: Double) -> Sight {
            let heading = Block(text: title, bounds: CGRect(x: 160, y: 10, width: 80, height: 20))
            return Sight(key: key, scale: 1, time: time, blocks: row + [heading], tiles: [], windows: [key])
        }
        let old = frame("One", time: 1)
        let step = VisualStep(input: .click, point: row[1].center, label: "Two", expected: .selected, finishes: false)
        #expect(!frame("Three", time: 3).proves(step, after: old, sent: 2))
        #expect(frame("Two", time: 3).proves(step, after: old, sent: 2))
    }
}

extension VisualPlannerTests {
    @Test func boundIDsNeverRepairOrSwitchDirection() throws {
        let f = ControlSceneTests()
        var screen = Screen("Test", [])
        screen.sight = try f.sight()
        let scene = ControlScene(items: [f.button(2), f.button(0), f.button(1, state: .toggle(true))], cards: f.cards)
        let context = try AgentContext(goal: "choose", screen: screen, scene: scene, completed: [])
        func select(_ id: Int, op: String = "enable", current: Bool = true) throws -> Action {
            try VisualPlanner.resolve(.init(observation: current ? screen.observation : UUID(), operation: op, target: id, outcome: "enabled", progress: "choose"), in: context)
        }
        guard case .interact(let step) = try select(2) else { Issue.record("No step"); return }
        #expect(step.point == f.button(0).center)
        #expect(step.desired == true)
        for id in [-1, 0, 3, 9999] { #expect(throws: PlanningFailure.self) { try select(id) } }
        #expect(throws: PlanningFailure.self) { try select(2, op: "disable") }
        #expect(throws: PlanningFailure.self) { try select(2, current: false) }
        #expect(throws: PlanningFailure.self) { try select(2, op: "navigate") }
    }
    @Test func literalsCannotBeExpandedOrInvented() throws {
        let screen = Screen("Edit", [Control(8, "type into field", "Name")])
        let context = try AgentContext(goal: "type A and then B", screen: screen, scene: ControlScene(), completed: [])
        func resolve(_ value: String) throws -> Action {
            try VisualPlanner.resolve(.init(observation: screen.observation, operation: "type", target: 1, literal: value, outcome: "typed", progress: "edit"), in: context)
        }
        #expect(try resolve("A and then B") == .type(8, "A and then B"))
        for value in ["A and B", "invented", "", "B\n"] { #expect(throws: PlanningFailure.self) { try resolve(value) } }
    }
}

extension VisualPlannerTests {
    @Test func decodeRejectsPartialMixedAndStalePoints() throws {
        let ctx = try AgentContext(goal: "move", screen: VisualDesktopTests().screen(), scene: .init(), completed: [])
        func decode(_ json: String) throws -> PictureSelection { try JSONDecoder().decode(PictureSelection.self, from: Data(json.utf8)) }
        for value in ["null", "1.2", "NaN", "1e400", "\"7\""] {
            #expect(throws: DecodingError.self) { try decode("{\"source\":{\"x\":\(value),\"y\":2,\"support\":\"dot\"}}") }
        }
        #expect(throws: DecodingError.self) { try decode(#"{"source":{"x":7,"support":"dot"}}"#) }
        let pair = try decode(#"{"source":{"x":7,"y":21,"support":"dot"},"drop":{"x":81,"y":88,"support":"ring"}}"#)
        var p = ctx.decision("drag"); p.picture = pair
        #expect(try DirectBinding(p, context: ctx).end == CGPoint(x: 81.5, y: 88.5))
        for var bad in [ctx.decision("drag", 1), ctx.decision("drag", destination: 1), ctx.decision("navigate"),
                        Proposal(observation: UUID(), operation: "drag", outcome: "moved", progress: "move")] {
            bad.picture = pair
            #expect(throws: PlanningFailure.self) { try DirectBinding(bad, context: ctx) }
        }
        p.picture?.drop = nil
        #expect(throws: PlanningFailure.self) { try DirectBinding(p, context: ctx) }
    }
}

extension VisualPlannerTests {
    @Test func directTargetsNeedNoLabelScreeningOrEditGrant() throws {
        let screen = try VisualDesktopTests().screen()
        func check(_ name: String?, _ operation: String, enabled: Bool = true) throws -> Authorization {
            let items = name.map { [ControlScene.Item(role: "AXButton", name: $0, bounds: CGRect(x: 10, y: 20, width: 90, height: 40), enabled: enabled)] } ?? []
            let ctx = try AgentContext(goal: "select", screen: screen, scene: .init(items: items), completed: [])
            var p = ctx.decision(operation)
            p.picture = .init(source: .init(x: 18, y: 35, support: "oval"))
            if operation == "drag" { p.picture?.drop = .init(x: 219, y: 75, support: "slot") }
            guard case .interact(var step) = try VisualPlanner.resolve(p, in: ctx) else { throw PlanningFailure.grounding }
            step.assessed = EffectKind(rawValue: operation)
            return Authorization.decide(step, request: "select", screen: screen, final: true)
        }
        #expect(try check(nil, "navigate") == .automatic)
        #expect(try check("Go", "navigate") == .automatic)
        #expect(throws: Authorization.Reason.self) { try check("Go", "navigate", enabled: false) }
        for label in ["Pay now", "Password", "Delete"] { #expect(try check(label, "navigate") == .automatic) }
        for op in ["drag", "canvas"] { #expect(try check(nil, op) == .automatic) }
    }
}

extension VisualPlannerTests {
    @Test func localGeneratedContractHasBothAxesAndChecksBothGroups() throws {
        let value = try GeneratedContent(json: #"{"source":{"x":45,"y":82,"support":"unfilled"},"drop":{"x":48,"y":337,"support":"slot"}}"#)
        let pair = try PictureSelection(value)
        #expect(pair.source.y == 82); #expect(pair.drop?.x == 48); #expect(pair.drop?.y == 337)
        let f = ControlSceneTests()
        var frame = Screen("Fixture", []); frame.sight = try f.sight()
        let context = try AgentContext(goal: "drag", screen: frame, scene: ControlScene(items: [f.button(0), f.button(2)], cards: f.cards), completed: [])
        var proposal = context.decision("drag"); proposal.picture = pair
        let binding = try DirectBinding(proposal, context: context)
        var audit = try PointAudit(GeneratedContent(json: #"{"kind":"drag","sourceID":1,"sourceGroup":1,"dropID":2,"dropGroup":3,"#
            + #""sourceMatches":true,"dropMatches":true,"reversible":true,"necessary":true,"directionMatches":true}"#))
        #expect(try context.marked(binding).count == 2)
        #expect(context.confirms(audit, binding: binding) == .drag)
        audit.dropGroup = 2
        #expect(context.confirms(audit, binding: binding) == .unclear)
        audit.dropGroup = 3; audit.directionMatches = false
        #expect(context.confirms(audit, binding: binding) == .unclear)
    }
}

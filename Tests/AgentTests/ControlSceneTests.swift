import AppKit
import Testing
@testable import Agent

struct ControlSceneTests {
    typealias Item = VisibleReference.Candidate
    let key = WindowKey(pid: 722, id: 400, bounds: CGRect(x: 0, y: 0, width: 500, height: 420))
    let cards = (0..<3).map { CGRect(x: 20, y: 20 + $0*128, width: 450, height: 112) }
    func button(_ rank: Int, _ label: String = "Upvote", state: Item.State = .toggle(false)) -> Item {
        let box = CGRect(x: 40, y: cards[rank].midY, width: 14, height: 14)
        return Item(role: "AXButton", name: label, bounds: box, card: cards[rank], state: state)
    }
    func sight() throws -> Sight {
        let ctx = try #require(CGContext(data: nil, width: 500, height: 420, bitsPerComponent: 8, bytesPerRow: 500,
                                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        for i in cards.indices { ctx.fill(CGRect(x: 44, y: 420-button(i).bounds.maxY, width: 6, height: 14)) }
        return Sight(key: key, scale: 1, time: 1, blocks: [], tiles: [1], image: ctx.makeImage(), windows: [key])
    }
    @Test func missingDisabledAndUnlabeledKeepPositions() throws {
        let view = try sight()
        var disabled = button(0)
        disabled.enabled = false
        let last = button(2, "")
        var scene = ControlScene(items: [last, disabled])
        scene.bindRepeatedGroups([cards, cards]); #expect(scene.cards.isEmpty)
        scene.bindRepeatedGroups([cards.reversed()])
        #expect(scene.orderedCards() == cards)
        #expect(!scene.exposes(disabled, in: view))
        #expect(scene.exposes(last, in: view))
        var covered = view
        covered.windows.insert(WindowKey(pid: 760, id: 151, bounds: cards[2]), at: 0)
        #expect(!scene.exposes(last, in: covered))
        scene.items.append(last)
        #expect(!scene.exposes(last, in: view))
    }
    @Test func mixedAndMissingParentsCannotBind() throws {
        let view = try sight()
        let item = button(0)
        for group in [Array(cards.dropFirst()), cards + [cards[0]]] {
            #expect(!ControlScene(items: [item], cards: group).exposes(item, in: view))
        }
    }
}

extension ControlSceneTests {
    @Test func groupCaptionIsReadableButCannotImpersonateAMissingControl() throws {
        let base = try sight()
        let caption = Block(text: "Third entry", bounds: CGRect(x: 100, y: cards[2].minY+10, width: 120, height: 24), kind: .pixel)
        let view = Sight(key: key, scale: 1, time: 1, blocks: [caption], tiles: [1], image: base.image, windows: [key])
        var scene = ControlScene(items: [button(0), button(1)], cards: cards)
        try scene.augment(view)
        #expect(scene.items == [button(0), button(1)])
        var screen = Screen("Test", [])
        screen.sight = view
        screen.applications = []
        let context = try AgentContext(goal: "Read the third entry", screen: screen, scene: scene, completed: [])
        let row = try #require(context.entries.last)
        guard case .text(_, let text) = row.source else { Issue.record("Missing caption"); return }
        #expect(text == caption)
        #expect(context.operations().filter { $0.id == row.id }.map(\.name) == ["read"])
        #expect(throws: PlanningFailure.self) { try VisualPlanner.resolve(context.decision("navigate", row.id), in: context) }
    }
}

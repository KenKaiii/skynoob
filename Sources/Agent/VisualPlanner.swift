import AppKit
import CoreGraphics
import Foundation

package struct VisualStep: Equatable, Sendable {
    enum Input: Equatable, Sendable {
        case hover, click, doubleClick, secondaryClick, drag(CGPoint), scroll(down: Bool), type(String), key(Key), find, submit
    }
    enum Key: String, Sendable {
        case tab, left, right, up, down, space, zoomIn, zoomOut
        var code: CGKeyCode {
            switch self {
            case .tab: 48
            case .left: 123
            case .right: 124
            case .up: 126
            case .down: 125
            case .space: 49
            case .zoomIn: 24
            case .zoomOut: 27
            }
        }
    }
    enum Evidence: Equatable, Sendable {
        case semantic, cursor, appears(String), selected, menu, caret, moved, scrolled, typed(String), results(String)
    }
    let input: Input
    let point: CGPoint
    let label: String
    let expected: Evidence
    let finishes: Bool
    var assessed: EffectKind?
    var binding: UUID?
    var targetID = 0
    var direct: DirectBinding?
    var destinationHit: ReferenceHit?
    var desired: Bool?
    var goal = ""
    var purpose = ""
    var subject = ""
    var referenceHit: ReferenceHit?
    func repeats(_ other: Self) -> Bool {
        switch (input, other.input) {
        case (.type, .type), (.submit, .submit): return true
        default: return input == other.input && (label.tokens == other.label.tokens || hypot(point.x-other.point.x, point.y-other.point.y) < 8)
        }
    }

    var summary: String {
        func location(_ p: CGPoint) -> String { "(\(Int(p.x)), \(Int(p.y)))" }
        let at = "\(label) \(location(point))"
        switch input {
        case .hover: return "Point at \(at)"
        case .doubleClick: return "Double-click \(at)"
        case .secondaryClick: return "Right-click \(at)"
        case .key(let key): return "Press \(key.rawValue) at \(at)"
        case .click: return "Click \(at)"
        case .drag(let end): return "Drag \(at) to \(location(end))"
        case .scroll(let down): return "Scroll \(down ? "down" : "up") at \(at)"
        case .type(let text): return "Type “\(text)” at \(at)"
        case .find: return "Command-F in \(label)"
        case .submit: return "Return at \(at)"
        }
    }
}

extension Sight {
    func segmentedSelection(in window: WindowKey) -> (selected: Block, tabs: [Block])? {
        let labels = blocks.filter { row in
            (14...44).contains(row.center.y - window.bounds.minY) && window.bounds.contains(row.bounds) &&
                !row.text.tokens.isEmpty && row.confidence >= 0.8 && owner(at: row.center) == window
        }.sorted { $0.center.x < $1.center.x }
        guard (3...9).contains(labels.count), let first = labels.first,
              labels.allSatisfy({ abs($0.center.y - first.center.y) < 4 }),
              zip(labels, labels.dropFirst()).allSatisfy({ (10...76).contains($1.bounds.minX - $0.bounds.maxX) }) else { return nil }
        let levels = labels.compactMap { row -> (Block, Int)? in
            let margin = max(10, (row.bounds.height / 2).rounded(.up) + 2)
            let edges = [-margin, margin].compactMap { offset -> Int? in
                let strip = CGRect(x: row.center.x - 6, y: (row.center.y + offset).rounded() - 1, width: 12, height: 2).integral
                guard let sample = crop(strip), let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let data = ctx.data else { return nil }
                ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return Int(data.load(as: UInt8.self))
            }
            guard edges.count == 2, abs(edges[0] - edges[1]) <= 7 else { return nil }
            return (row, (edges[0] + edges[1]) / 2)
        }.sorted { $0.1 < $1.1 }
        guard levels.count == labels.count, let low = levels.first, let high = levels.last else { return nil }
        // A single distinct fill must stand out from a consistent background on both sides of each label.
        if high.1 - levels[levels.count-2].1 >= 10 && levels[levels.count-2].1 - low.1 <= 7 { return (high.0, labels) }
        if levels[1].1 - low.1 >= 10 && high.1 - levels[1].1 <= 7 { return (low.0, labels) }
        return nil
    }
    func navigationTab(_ row: Block) -> Bool {
        guard toolbar(row), let window = frontWindow else { return false }
        if row.center.y - window.bounds.minY <= 44, let group = segmentedSelection(in: window), group.tabs.contains(row) {
            return group.selected != row
        }
        let peers = blocks.filter { window.bounds.contains($0.bounds) && abs($0.center.y-row.center.y) < 8 && $0.confidence >= 0.8 && owner(at: $0.center) == window }
        let titles = blocks.filter { window.bounds.contains($0.bounds) && $0.center.y < window.bounds.minY + 30 && $0.bounds.maxY < row.bounds.minY }.map { $0.text.tokens }
        return peers.count >= 3 && peers.contains { peer in
            peer != row && (titles.contains(peer.text.tokens) || title?.tokens == peer.text.tokens)
        }
    }
    func toolbar(_ row: Block) -> Bool {
        guard let window = frontWindow, window.bounds.contains(row.bounds), owner(at: row.center) == window,
              (14...130).contains(row.center.y - window.bounds.minY) else { return false }
        return blocks.contains { $0 != row && window.bounds.contains($0.bounds) && abs($0.center.y - row.center.y) < 8 }
    }
}

enum VisualPlanner {
    private static func direct(_ p: Proposal, _ binding: DirectBinding, _ context: AgentContext) throws -> Action {
        let input: VisualStep.Input, expected: VisualStep.Evidence
        var desired: Bool?
        switch p.operation {
        case "navigate": input = .click; expected = .selected
        case "menu": input = .click; expected = .menu
        case "canvas": input = .click; expected = .semantic
        case "enable", "disable": input = .click; expected = .semantic; desired = p.operation == "enable"
        case "hover": input = .hover; expected = .cursor
        case "focus": input = .click; expected = .caret
        case "type":
            guard !p.literal.isEmpty, p.literal.utf16.count <= 200, context.goal.contains(p.literal),
                  !p.literal.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw PlanningFailure.unsafe }
            input = .type(p.literal); expected = .typed(p.literal)
        case "drag":
            guard let end = binding.end else { throw PlanningFailure.grounding }
            input = .drag(end); expected = .moved
        default: throw PlanningFailure.grounding
        }
        guard let view = context.screen.sight else { throw PlanningFailure.grounding }
        let hit = try context.scene.endpoint(binding.point, in: view)
        let drop = try binding.end.flatMap { try context.scene.endpoint($0, in: view) }
        let label = hit?.target.name ?? binding.selection.source.support
        let step = VisualStep(input: input, point: binding.point, label: label, expected: expected, finishes: false,
                              binding: p.observation, direct: binding, destinationHit: drop, desired: desired, goal: context.goal,
                              purpose: p.outcome, subject: binding.selection.source.support, referenceHit: hit)
        guard !context.memory.failed.contains(where: { step.repeats($0) }) else { throw PlanningFailure.grounding }
        return .interact(step)
    }

    static func resolve(_ p: Proposal, in context: AgentContext) throws -> Action {
        let screen = context.screen
        guard p.observation == screen.observation, !p.progress.isEmpty, p.progress.count <= 320,
              !p.outcome.isEmpty, p.outcome.count <= 200, p.target >= 0,
              p.operation == "drag" || ["read", "summarize"].contains(p.operation) || p.destination == 0,
              ["read", "summarize", "visit", "type"].contains(p.operation) || p.literal.isEmpty else { throw PlanningFailure.grounding }
        if p.picture != nil {
            guard context.operations().contains(where: { $0.direct && $0.name == p.operation }),
                  !p.outcome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PlanningFailure.grounding }
            let binding = try DirectBinding(p, context: context)
            return try direct(p, binding, context)
        }
        let source = context.entries.first { $0.id == p.target }?.source
        guard p.target == 0 || (source != nil && !["find", "zoomIn", "zoomOut"].contains(p.operation)) else { throw PlanningFailure.grounding }
        if ["read", "summarize"].contains(p.operation) {
            guard (1...100).contains(p.destination), p.literal.count < 48 else { throw PlanningFailure.grounding }
            let offset: Int
            if case .text(let index, _) = source { offset = index }
            else if p.target == 0 { offset = -1 }
            else { throw PlanningFailure.grounding }
            return .read(p.destination, p.literal.isEmpty ? nil : p.literal, p.operation == "summarize", offset)
        }
        if p.operation == "type" {
            guard !p.literal.isEmpty, p.literal.utf16.count <= 200, context.goal.contains(p.literal),
                  !p.literal.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw PlanningFailure.unsafe }
        }
        switch source {
        case nil:
            switch p.operation {
            case "clarify": return .clarify
            case "unsupported": return .unsupported
            case "inspect": return .inspect
            case "complete" where !context.completed.isEmpty: return .done
            case "visit":
                guard let url = Navigation.destination(p.literal, request: context.goal, memory: context.memory) else { throw PlanningFailure.unsafe }
                return .visit(url)
            default: break
            }
        case .app(let app):
            guard p.operation == "launch" else { throw PlanningFailure.grounding }
            return .launch(app.name)
        case .control(let c):
            guard screen.controls.filter({ $0.id == c.id }).count == 1 else { throw PlanningFailure.grounding }
            switch (p.operation, c.role) {
            case ("navigate", "button"), ("navigate", "link"): return .press(c.id)
            case ("launch", "app"): return .open(c.id)
            case ("focus", "field"), ("focus", "search"): return .focus(c.id)
            case ("type", "type into field"): return .type(c.id, p.literal)
            case ("up", "scroll"), ("down", "scroll"): return .scroll(c.id, p.operation)
            default: throw PlanningFailure.grounding
            }
        case .text: throw PlanningFailure.grounding
        case .item: break
        }
        guard let view = screen.sight, let window = view.frontWindow else { throw PlanningFailure.grounding }
        func bind(_ item: ControlScene.Item) throws -> ReferenceHit {
            guard context.scene.exposes(item, in: view) else { throw PlanningFailure.grounding }
            let peers = context.scene.peers(of: item)
            if !item.name.isEmpty && peers.count > 1 && context.memory.clarification == nil { throw Authorization.Reason.target }
            return ReferenceHit(target: item, point: item.center, window: window, sourcePage: context.scene.sourcePage(item.center), groups: context.scene.cards, peers: peers)
        }
        var hit: ReferenceHit?
        if case .item(let item) = source { hit = try bind(item) }
        let point = hit?.point ?? CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        let label = hit?.target.name ?? screen.window
        var end: ReferenceHit?
        var desired: Bool?
        let input: VisualStep.Input
        let expected: VisualStep.Evidence
        switch p.operation {
        case "down", "up": input = .scroll(down: p.operation == "down"); expected = .scrolled
        case "find": input = .find; expected = .semantic
        case "zoomIn", "zoomOut": input = .key(p.operation == "zoomIn" ? .zoomIn : .zoomOut); expected = .semantic
        default:
            guard let hit else { throw PlanningFailure.grounding }
            switch p.operation {
            case "enable", "disable":
                guard case .toggle(let old) = hit.target.state, old != (p.operation == "enable") else { throw PlanningFailure.grounding }
                desired = !old; input = .click; expected = .semantic
            case "navigate", "menu":
                guard hit.target.state == .momentary else { throw PlanningFailure.grounding }
                input = .click; expected = p.operation == "menu" ? .menu : .selected
            case "hover": input = .hover; expected = .cursor
            case "focus" where hit.target.field: input = .click; expected = .caret
            case "type" where hit.target.field: input = .type(p.literal); expected = .typed(p.literal)
            case "submit": input = .submit; expected = .semantic
            case "drag":
                guard p.target != p.destination, case .item(let item) = context.entries.first(where: { $0.id == p.destination })?.source else { throw PlanningFailure.grounding }
                end = try bind(item); input = .drag(item.center); expected = .moved
            default: throw PlanningFailure.grounding
            }
        }
        let step = VisualStep(input: input, point: point, label: label, expected: expected, finishes: false,
                              binding: screen.observation, targetID: p.target, destinationHit: end, desired: desired,
                              goal: context.goal, purpose: p.outcome, subject: label, referenceHit: hit)
        guard !context.memory.failed.contains(where: { step.repeats($0) }) else { throw PlanningFailure.grounding }
        return .interact(step)
    }
}

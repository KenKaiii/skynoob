import Foundation
import Synchronization

// Timed local responses exercise the real race. No provider, saved context, screen capture or input.
private enum Work: String, CaseIterable, Sendable {
    case screen, handoff, mixed, slow, correction, focused, changing

    func decision(_ index: Int) -> Int {
        switch self {
        case .screen: 90
        case .handoff: 175
        case .mixed, .focused: 130
        case .slow: 850
        case .correction: 1100
        case .changing: (3...5).contains(index) ? 850 : 90
        }
    }
    func writes(_ index: Int) -> Bool {
        self == .handoff || self == .focused || (self == .mixed && index.isMultiple(of: 2))
    }
    var writer: Int { self == .slow || self == .correction || self == .changing ? 150 : 240 }
}

private final class Fixture: Brain {
    let work: Work
    let index = Mutex(0), starts = Mutex(0)
    init(_ work: Work) { self.work = work }
    func command(_ i: Int) -> Step { Step(work.writes(i) ? .type("draft") : .key("escape")) }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let i = index.withLock { $0 }
        starts.withLock { $0 += 1 }
        try await Task.sleep(for: .milliseconds(work.writer))
        return [command(i)]
    }
    func decide(_ data: Data) async throws -> Data {
        let i = index.withLock { $0 }
        try await Task.sleep(for: .milliseconds(work.decision(i)))
        let action = work.writes(i) ? "think" : "escape"
        return Data(#"{"answers":{"action":{"choice":"\#(action)","confidence":1}}}"#.utf8)
    }
}

@main private enum RoutingTrial {
    static func main() async throws {
        let args = CommandLine.arguments
        let tuning = args.contains("--fixed") ? Tuning() : Tuning("dynamic=1")
        let samples = args.contains("--samples")
        let models = DecisionModel.allCases + [DecisionModel(rawValue: "local/screen")].compactMap { $0 }
        let rows = try await withThrowingTaskGroup(of: [String].self) { group in
            for work in Work.allCases {
                for (id, model) in models.enumerated() {
                    group.addTask {
                        let fixture = Fixture(work)
                        let pair = DecisionBrain(model, send: fixture.decide, fallback: fixture, appNames: [], tuning: tuning)
                        let bounds = CGRect(x: 0, y: 0, width: 820, height: 540)
                        var frame = Shot(jpeg: Data(), width: 820, height: 540, bounds: bounds)
                        let field = work == .focused
                        let items = (0..<(id.isMultiple(of: 2) ? 1 : 24)).map { item in
                            WindowControls.Item(kind: field && item == 0 ? "TextField" : "Button", name: "Item \(item)",
                                                point: CGPoint(x: 180, y: 30 + item * 20), focused: field && item == 0)
                        }
                        frame.controls = [WindowControls(receivesKeys: true, items: items)]
                        var results = [String]()
                        for i in 0..<9 {
                            fixture.index.withLock { $0 = i }
                            let before = fixture.starts.withLock { $0 }
                            let command = fixture.command(i)
                            let goal = work.writes(i) ? "Type draft" : "Press Escape"
                            var turn = Turn(request: goal, earlier: [], done: [], app: "Example")
                            if work == .correction { turn.update = Turn.Update(previous: "open a new view", latest: goal, boundary: 0) }
                            let start = Marks.now
                            let reply = try await pair.next(turn, shot: frame)
                            let elapsed = Marks.ms(Marks.now - start)
                            let calls = fixture.starts.withLock { $0 } - before
                            guard reply == [command], (0...1).contains(calls) else { throw Issue("Unexpected action or duplicate writer") }
                            let label = "\(work.rawValue) \(id) \(i) \(work.writes(i) ? "type" : "escape")"
                            results.append(samples ? label + " \(elapsed) \(calls)" : label)
                        }
                        return results
                    }
                }
            }
            var results = [String]()
            for try await batch in group { results += batch }
            return results.sorted()
        }
        for row in rows { print(row) }
    }
}

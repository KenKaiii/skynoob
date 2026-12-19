import Foundation

struct TaskState: Sendable {
    struct Goal: Equatable, Sendable {
        let id: Int
        let request: String
        var steps = [String]()
    }
    private(set) var version = 0
    private(set) var nextGoal: Goal?
    private(set) var history = [String]()
    mutating func revise(_ speech: String, newTurn: Bool = false) {
        version += 1
        if newTurn { history.removeAll() }
        nextGoal = speech.isEmpty ? nil : Goal(id: version, request: speech, steps: history)
    }
    mutating func verifyStep(_ goal: Goal, summary: String, repeatable: Bool = false) -> Bool {
        guard goal == nextGoal, history.count < 200, !summary.isEmpty,
              repeatable || !history.contains(summary) else { return false }
        history.append(summary)
        nextGoal?.steps = history
        return true
    }
    mutating func commit(_ goal: Goal, outcome: String) -> Bool {
        guard goal == nextGoal, !history.isEmpty, !outcome.isEmpty else { return false }
        nextGoal = nil
        return true
    }
}

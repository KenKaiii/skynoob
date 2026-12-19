import Testing
@testable import Agent

struct TaskStateTests {
    @Test func lateRevisionKeepsOnlyVerifiedDependencies() throws {
        var work = TaskState()
        let first = "Open Notes then open Maps and read ten items"
        work.revise(first)
        let original = try #require(work.nextGoal)
        #expect(original.request == first)
        let premature = work.commit(original, outcome: "done")
        #expect(!premature)
        let accepted = work.verifyStep(original, summary: "Opened Notes")
        #expect(accepted)
        let stale = try #require(work.nextGoal)
        let revised = "Actually, Mail instead of Maps, read five items"
        work.revise(revised)
        let invalid = work.commit(stale, outcome: "Maps")
        #expect(!invalid)
        #expect(work.history == ["Opened Notes"])
        #expect(work.nextGoal?.request == revised)
        work.revise("type then scroll and read, next", newTurn: true)
        #expect(work.history.isEmpty)
        #expect(work.nextGoal?.request == "type then scroll and read, next")
    }
}

import CryptoKit
import Foundation
import SQLite3
import Synchronization
import Testing
@testable import Agent

private struct Archive {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let key = SymmetricKey(size: .bits256)
    func open(_ name: String = "sessions.sqlite") throws -> MemoryStore { try MemoryStore(file: folder.appending(path: name), key: key) }
}

@MainActor private final class MemoryHands: Acting {
    var moves = [Move]()
    func perform(_ move: Move) async throws -> String {
        moves.append(move)
        return "sent"
    }
}

private actor MemoryBrain: Brain {
    private(set) var turns = [Turn]()
    private let respond: @Sendable (Int) throws -> [Step]
    init(_ respond: @escaping @Sendable (Int) throws -> [Step]) { self.respond = respond }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append(turn)
        return try respond(turns.count)
    }
}

@Suite(.serialized) @MainActor final class SessionMemoryTests {
    private let hands = MemoryHands()
    private var looks = 0
    private func agent(_ brain: any Brain, _ memory: SessionMemory, window: Int = 16_384) -> DirectAgent {
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { [self] in
            await MainActor.run { looks += 1 }
            return Shot(jpeg: Data(), width: 100, height: 100, bounds: .zero)
        }, calm: { _, _ in }, status: { _ in })
        agent.memory = memory
        agent.sizing.profile.discover(.init(window: window))
        return agent
    }
    private func finish(_ agent: DirectAgent) async throws {
        for _ in 0..<300 where agent.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!agent.busy)
    }

    @Test func switchModelAndRelaunchPreserveAnswerNotesAndPreferences() async throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let original = try SessionMemory(store: archive.open())
        let first = agent(MemoryBrain { _ in
            [Step(.note("oak was taller")), Step(.remember("units metric")), Step(.done("The oak was 42 metres tall.\nThe birch was 19."))]
        }, original)
        first.submit("Compare the trees and remember I prefer metric")
        try await finish(first)
        first.cancel()
        let reopened = try SessionMemory(store: archive.open())
        let other = MemoryBrain { _ in [Step(.done("23 metres"))] }
        let second = agent(other, reopened, window: 4_096)
        second.submit("What was the difference?")
        try await finish(second)
        let turn = try #require(await other.turns.first)
        #expect(turn.earlier.first?.contains("The oak was 42 metres tall.\nThe birch was 19.") == true)
        #expect(turn.text.contains("units: metric") && turn.text.contains("oak was taller"))
        #expect(turn.done.isEmpty && turn.answer == nil)
        #expect(try reopened.sessions().map(\.id) == [original.selected])
        let choice = ModelChoice(name: "different", address: "http://localhost:8080/v1", model: "tiny", coordinates: .thousand)
        let chat = try #require(ChatBrain(choice, key: nil))
        let frame = Shot(jpeg: Data(), width: 100, height: 100, bounds: .zero)
        let body = try JSONSerialization.data(withJSONObject: chat.body(turn, shot: frame, plain: true))
        #expect(String(decoding: body, as: UTF8.self).contains("oak was taller"))
        #expect(Briefing.request(turn, shot: frame, .pixels).contains("units: metric"))
        let sent = Mutex("")
        for adaptive in [false, true] {
            let picker = DecisionBrain(send: { data in
                sent.withLock { $0 = String(decoding: data, as: UTF8.self) }
                return Data(#"{"answers":{"action":{"choice":"return","confidence":1}}}"#.utf8)
            }, fallback: nil, tuning: adaptive ? Tuning() : Tuning("adaptive=0"))
            _ = try await picker.next(turn, shot: frame)
            let payload = sent.withLock { $0 }
            #expect(payload.contains("42 metres") == !adaptive)
            #expect(payload.contains("units: metric") == !adaptive)
            #expect(payload.contains(turn.request))
        }
    }

    @Test func interruptedTaskWaitsForExplicitResumeAndGetsANewPicture() async throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let storage = try SessionMemory(store: archive.open())
        var pending = MemoryTask("prepare a draft", source: "voice")
        pending.steps = ["1. asked the user about sending", "2. opened editor"]
        pending.pending = "key return"
        storage.checkpoint(&pending)
        let restored = try SessionMemory(store: archive.open())
        let brain = MemoryBrain { _ in [Step(.done("The draft is there."))] }
        let new = agent(brain, restored)
        #expect(!new.busy && restored.lastPaused == pending.request && looks == 0)
        new.resumeLast()
        try await finish(new)
        let turn = try #require(await brain.turns.first)
        #expect(turn.request == pending.request && turn.answer == nil && turn.earlier.isEmpty)
        #expect(turn.done.last?.contains("key return") == true && turn.done.last?.contains("expired") == true)
        #expect(turn.done.contains("2. opened editor"))
        #expect(hands.moves.isEmpty && looks == 1)
        let tasks = try archive.open().page(storage.selected).tasks
        #expect(tasks.count == 1 && tasks.first?.task.id == pending.id && tasks.first?.task.pending == nil)
        #expect(restored.lastPaused == nil)
    }

    @Test func archiveSurvivesCompactionAndSearchDoesNotCrossSessions() async throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let memory = try SessionMemory(store: archive.open())
        let session = memory.selected
        var original = MemoryTask("read a long page", source: "typed")
        original.steps = [String(repeating: "🍐", count: 600) + "Marzipan treasure"]
        original.outcome = "finished"
        memory.checkpoint(&original)
        for index in 0..<38 {
            var task = MemoryTask("request \(index)", source: "typed")
            task.outcome = "finished"
            memory.checkpoint(&task)
        }
        #expect(memory.recent.count == 32)
        let query = "#" + original.id
        let found = try await memory.recall("marzipan", bytes: 800)
        #expect(found.contains(query) && found.contains("treasure"))
        var next = query, transcript = ""
        for _ in 0..<8 {
            let page = try await memory.recall(next, bytes: 700)
            let parts = page.components(separatedBy: "\nMore: recall ")
            transcript += parts[0]
            if parts.count == 1 { break }
            next = parts[1]
        }
        #expect(transcript == original.transcript)
        _ = memory.remember("units metric")
        try memory.select()
        #expect(memory.recent.isEmpty && memory.shared == ["units: metric"])
        #expect(try await memory.recall(query, bytes: 700) == "No such task in this session.")
        #expect(try await memory.recall("Marzipan", bytes: 600) == "No matches in this session.")
        let fresh = try SessionMemory(store: archive.open())
        #expect(fresh.selected != session && fresh.recent.isEmpty)
        try fresh.select(session)
        #expect(try await fresh.recall("Marzipan", bytes: 600).contains(query))
        let temporary = SessionMemory()
        #expect(temporary.shared.isEmpty && temporary.temporary)
        #expect(try await temporary.recall(query, bytes: 700) == "No such task in this session.")
    }

    @Test func recallEndsThePlanAndDoesNotRecursivelyArchiveEarlierText() async throws {
        let memory = SessionMemory()
        var original = MemoryTask("a long list", source: "typed")
        original.reply = String(repeating: "a", count: 2_000) + " North Pier"
        original.outcome = "finished"
        memory.checkpoint(&original)
        let query = "#\(original.id) 1900"
        let brain = MemoryBrain { look in
            look == 1 ? [Step(.recall(query)), Step(.type("stale"))] : [Step(.done("found it"))]
        }
        let next = agent(brain, memory, window: 4_096)
        next.submit("What was the last place?")
        try await finish(next)
        let turns = await brain.turns
        #expect(turns.count == 2 && looks == 2 && hands.moves.isEmpty)
        #expect(turns.first?.text.contains("North Pier") == false && turns.last?.done.last?.contains("North Pier") == true)
        #expect(memory.recent.first?.transcript.contains("North Pier") == false)
        #expect(memory.recent.last?.reply == original.reply)
    }

    @Test func smallWindowKeepsNotesFailureAndLatestReceiptWithoutMutatingTask() {
        var task = MemoryTask("compare these", source: "typed")
        task.steps = ["1. noted: first was 40", "2. FAILED: still loading"] + (3...10).map { "\($0). read " + String(repeating: "草", count: 2_000) }
        task.notes = [0]
        let profile = ModelContext()
        let shot = Shot(jpeg: Data(), width: 600, height: 420, bounds: .zero)
        let request = Turn(request: task.request, earlier: [], done: [], app: "")
        profile.discover(.init(window: 4_096))
        let budget = profile.budget(request, shot: shot, instructions: GPTBrain.instructions.utf8.count).memory
        var turn = Turn(request: task.request, earlier: [], done: task.steps, app: "")
        budget.apply(to: &turn, task: task, recent: [task], shared: ["tone: brief"], temporary: false)
        #expect(turn.text.utf8.count <= budget.bytes && turn.memory.contains("compacted"))
        #expect(turn.done.contains(task.steps[0]) && turn.done.contains(task.steps[1]))
        #expect(turn.done.last?.hasPrefix("10. read") == true && !turn.text.contains("�"))
        var expanded = Turn(request: task.request, earlier: [], done: task.steps, app: "")
        profile.discover(.init(window: 64_000))
        let larger = profile.budget(request, shot: shot, instructions: GPTBrain.instructions.utf8.count).memory
        larger.apply(to: &expanded, task: task, recent: [task], shared: [], temporary: false)
        #expect(expanded.done == task.steps)
    }

    @Test func contextRejectionShrinksAndReobservesWithoutRepeatingTheAction() async throws {
        let brain = MemoryBrain { n in
            if n == 1 { return [Step(.key("tab")), Step(.note(String(repeating: "data", count: 5_000)))] }
            if n == 2 { throw ContextOverflow() }
            return [Step(.done("finished"))]
        }
        let next = agent(brain, SessionMemory())
        next.submit("move on")
        try await finish(next)
        let turns = await brain.turns
        try #require(turns.count == 3)
        #expect(looks == 3 && hands.moves == [.key("tab")])
        #expect(turns[2].text.utf8.count < turns[1].text.utf8.count && turns[2].text.contains("tab"))
        #expect(next.contextWindow == 8_192)
        #expect(ContextOverflow.reported("context_length_exceeded"))
        #expect(!ContextOverflow.reported("usage limit reached"))
    }

    @Test func snapshotRestoresEarlierRevisionAndWrongKeyAndStaleWriterFail() throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let store = try archive.open()
        let memory = try SessionMemory(store: store)
        var task = MemoryTask("canary violet penguin", source: "typed")
        memory.checkpoint(&task)
        try store.snapshotIfDue()
        var stale = task
        stale.revision += 1
        task.reply = "later change"
        memory.checkpoint(&task)
        #expect(throws: Issue.self) { try store.save(stale, in: memory.selected) }
        let restored = try SessionMemory(store: archive.open("previous.sqlite"))
        #expect(restored.recent.first?.request == task.request && restored.recent.first?.reply == "")
        #expect(try store.page(memory.selected).tasks.first?.task.reply == "later change")
        let path = archive.folder.appending(path: "sessions.sqlite")
        #expect(throws: (any Error).self) { _ = try SessionMemory(store: MemoryStore(file: path, key: SymmetricKey(size: .bits256))) }
        for file in try FileManager.default.contentsOfDirectory(at: archive.folder, includingPropertiesForKeys: nil) {
            #expect(try !Data(contentsOf: file).contains(Data(task.request.utf8)))
        }
    }
}

extension SessionMemoryTests {
    @Test func workspaceIsolationRevisionsAndRestore() throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let storage = try archive.open(), memory = try SessionMemory(store: storage)
        let initial = memory.selected, name = "notes/pears.txt"
        let create: [String: Any] = ["op": "write", "name": name, "text": "Juicy 🍐", "revision": 0]
        let stale = try SessionMemory(store: archive.open())
        try memory.editFile(create)
        #expect(throws: Issue.self) { try stale.editFile(create) }
        try memory.editFile(["op": "append", "name": name, "text": "!", "revision": 1])
        #expect(throws: Issue.self) { try memory.editFile(["op": "trash", "name": name, "revision": 1]) }
        try memory.editFile(["op": "patch", "name": name, "old": "Juicy", "text": "Fresh", "revision": 2])
        try memory.editFile(["op": "rename", "name": name, "to": "fruit", "revision": 3])
        try memory.editFile(["op": "trash", "name": "fruit", "revision": 4])
        #expect(memory.files.first?.trashed == true)
        try memory.select()
        #expect(memory.files.isEmpty)
        try memory.select(initial)
        try memory.editFile(["op": "restore", "name": "fruit", "revision": 5])
        let reopened = try SessionMemory(store: archive.open())
        #expect(reopened.files.first?.text == "Fresh 🍐!" && reopened.files.first?.trashed == false)
        let backup = try SessionMemory(store: archive.open("previous.sqlite"))
        #expect(backup.files.first?.text == "Juicy 🍐" && backup.files.first?.revision == 1)
        let bytes = try Data(contentsOf: archive.folder.appending(path: "previous.sqlite"))
        #expect(!bytes.contains(Data(name.utf8)) && !bytes.contains(Data("Juicy".utf8)))
        let temp = SessionMemory()
        try temp.editFile(create)
        #expect(temp.files.count == 1)
        try temp.select()
        #expect(temp.files.isEmpty && reopened.files.first?.revision == 6)
    }
    @Test func failedReceiptRollsBackFileAndSuccessfulReceiptOmitsContents() async throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let storage = try archive.open(), memory = try SessionMemory(store: storage)
        var task = MemoryTask("record", source: "typed")
        memory.checkpoint(&task)
        var stale = task
        memory.checkpoint(&task)
        let raw = #"file {"op":"write","name":"document","text":"hidden payload","revision":0}"#
        let call = ToolCall.parse(raw, shot: Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero))
        #expect(throws: Issue.self) { try memory.file(call.arguments, bytes: 400, task: &stale) }
        #expect(try storage.workspace(memory.selected).files.isEmpty && memory.files.isEmpty)
        let brain = MemoryBrain { $0 == 1 ? [Step(.tool(call)), Step(.key("return"))] : [Step(.done("saved"))] }
        let run = agent(brain, memory)
        run.submit("write document")
        try await finish(run)
        let receipt = try #require(storage.page(memory.selected).tasks.first?.task)
        #expect(receipt.steps.count == 1 && receipt.pending == nil && receipt.steps[0].contains("revision 1"))
        #expect(!receipt.transcript.contains("hidden payload") && hands.moves.isEmpty)
        #expect(try storage.workspace(memory.selected).files.count == 1)
    }
    @Test func pagingAndPathValidation() throws {
        var files = Workspace()
        for path in ["", "/tmp/file", "../file", "foo/./bar", "a//b", "file:host", "~user/file"] {
            #expect(throws: Issue.self) { try files.apply(["op": "write", "name": path, "revision": 0, "text": ""], bytes: 80) }
        }
        let text = String(repeating: "🍐", count: 150)
        _ = try files.apply(["op": "write", "name": "fruit", "revision": 0, "text": text], bytes: 100)
        let page = try files.apply(["op": "read", "name": "fruit"], bytes: 100)
        #expect(page.contains("More: offset") && page.utf8.count <= 100)
        #expect(throws: Issue.self) { try files.apply(["op": "patch", "name": "fruit", "revision": 1, "old": "🍐", "text": ""], bytes: 100) }
    }
}

extension SessionMemoryTests {
    @Test func priorityUsesIdleTimeAndDueCheckTakesNextPlanWithoutMixingReceipts() async throws {
        let memory = SessionMemory(), time = ManualTime()
        let brain = MemoryBrain { n in
            switch n {
            case 1: return [Step(.note("baseline")), Step(.wait(60)), Step(.key("stale"))]
            case 2: time.advance(70); return [Step(.key("tab"))]
            default: return [Step(.done("finished"))]
            }
        }
        let run = agent(brain, memory)
        run.work.clock = time.clock
        run.submit("monitor")
        for _ in 0..<100 where !time.sleeping { try await Task.sleep(for: .milliseconds(5)) }
        #expect(time.sleeping && looks == 1)
        run.enqueue("ordinary")
        run.enqueue("first")
        run.prioritize(try #require(memory.workItems.last?.id))
        try await finish(run)
        let turns = await brain.turns
        #expect(turns.map(\.request) == ["monitor", "first", "monitor", "first", "ordinary"])
        #expect(turns.last(where: { $0.request == "monitor" })?.done.joined().contains("baseline") == true)
        #expect(turns.last(where: { $0.request == "first" })?.done == ["1. key tab → ATTEMPTED: sent"])
        #expect(memory.workItems.isEmpty && hands.moves == [.key("tab")])
    }

    @Test func reopensBeyondRecentPagePausedAndResumesOnlyTheSelectedGroup() async throws {
        let archive = Archive(), time = ManualTime()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let original = try SessionMemory(store: archive.open()), session = original.selected
        let initial = agent(MemoryBrain { _ in [Step(.wait(3600))] }, original)
        initial.work.clock = time.clock
        initial.submit("watch")
        for _ in 0..<100 where !time.sleeping { try await Task.sleep(for: .milliseconds(5)) }
        let monitor = try #require(initial.currentID)
        for n in 1...36 { initial.enqueue("job \(n)") }
        let promoted = try #require(original.workItems.last?.id)
        initial.prioritize(promoted)
        let restored = try SessionMemory(store: archive.open())
        initial.cancel(interrupted: true)
        #expect(restored.recent.count == 32 && restored.workItems.count == 37 && restored.workItems.first?.id == promoted)
        #expect(restored.workItems.allSatisfy { $0.state == .paused })
        #expect(restored.unfinished[monitor]?.nextCheck == time.clock.now().addingTimeInterval(3600))
        let old = agent(MemoryBrain { _ in [Step(.key("stale"))] }, restored)
        old.resume(promoted)
        #expect(!old.busy && hands.moves.isEmpty)
        try restored.select()
        #expect(restored.workItems.isEmpty)
        try restored.select(session)
        let brain = MemoryBrain { _ in [Step(.done("ok"))] }, run = agent(brain, restored)
        run.work.clock = time.clock
        #expect(!run.busy && looks == 1)
        run.resume(monitor, group: true)
        for _ in 0..<400 where restored.workItems.count > 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await brain.turns.map(\.request) == ["job 36"] + (1..<36).map { "job \($0)" })
        time.advance(7200)
        try await finish(run)
        #expect(await brain.turns.last?.request == "watch" && restored.workItems.isEmpty)
        let reopened = try SessionMemory(store: archive.open())
        #expect(reopened.workItems.isEmpty)
    }

    @Test func pauseAndReplacementCannotReviveAnOldQueue() async throws {
        let time = ManualTime(), memory = SessionMemory()
        let brain = MemoryBrain { n in n == 1 ? [Step(.wait(60))] : [Step(.done("ok"))] }
        let run = agent(brain, memory)
        run.work.clock = time.clock
        run.submit("watch")
        for _ in 0..<100 where !time.sleeping { try await Task.sleep(for: .milliseconds(5)) }
        run.enqueue("queued")
        run.pauseQueue()
        #expect(!run.busy && memory.workItems.allSatisfy { $0.state == .paused })
        run.submit("replacement")
        time.advance(3600)
        try await finish(run)
        #expect(await brain.turns.map(\.request) == ["watch", "replacement"])
        run.resume(try #require(memory.workItems.last?.id))
        try await finish(run)
        #expect(await brain.turns.last?.request == "queued" && memory.workItems.count == 1)
        try memory.select()
        #expect(memory.workItems.isEmpty && memory.temporary)
    }
}

extension SessionMemoryTests {
    @Test func correctedTaskAndQueueReopenPausedWithoutTheOldDraftOrApproval() async throws {
        let archive = Archive(), time = ManualTime(), fresh = Mutex(0)
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let memory = try SessionMemory(store: archive.open())
        let brain = MemoryBrain { n in n == 1 ? [Step(.note("kept")), Step(.wait(90))] : [Step(.confirm("Proceed?"))] }
        let run = agent(brain, memory)
        run.work.clock = time.clock
        run.submit("original")
        let id = try #require(run.currentID)
        for _ in 0..<100 where !time.sleeping { try await Task.sleep(for: .milliseconds(5)) }
        let update = run.draft()
        #expect(run.submit("correction", for: update))
        run.enqueue("queued")
        for _ in 0..<100 where !run.questioning { try await Task.sleep(for: .milliseconds(5)) }
        let approval = run.draft()
        #expect(run.questioning && run.currentID == id)
        run.cancel(interrupted: true)
        let restored = try SessionMemory(store: archive.open()), after = MemoryBrain { _ in [Step(.done("checked"))] }
        let next = agent(after, restored)
        next.recoveryEyes = { fresh.withLock { $0 += 1 }; return Shot(jpeg: Data(), width: 100, height: 100, bounds: .zero) }
        time.advance(1000)
        #expect(!next.busy && restored.workItems.count == 2 && restored.workItems.allSatisfy { $0.state == .paused })
        #expect(await after.turns.isEmpty && fresh.withLock { $0 } == 0)
        next.resume(id)
        #expect(!next.submit("yes", for: approval) && !next.submit("old draft", for: update))
        try await finish(next)
        let turn = try #require(await after.turns.first)
        #expect(turn.request == "original\nUser update: correction" && turn.answer == nil && fresh.withLock { $0 } == 1)
        #expect(turn.done.first?.contains("kept") == true && turn.done.last?.contains("expired") == true)
        #expect(restored.workItems.map(\.title) == ["queued"] && hands.moves.isEmpty)
    }
}

extension SessionMemoryTests {
    private func damage(_ archive: Archive, _ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(archive.folder.appending(path: "sessions.sqlite").path, &handle) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK && sqlite3_changes(handle) > 0)
    }
    @Test func damagedTasksAreLeftOutAndTheRestStillOpensAndSaves() async throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let first = try SessionMemory(store: archive.open())
        var ids = [String]()
        for n in 0..<70 {
            var task = MemoryTask("job \(n)", source: "typed")
            if n % 2 == 0 { task.outcome = "finished" }
            #expect(first.checkpoint(&task))
            ids.append(task.id)
        }
        first.snapshot()
        // One in the middle, the newest, and the last of the first page, where the next page used to be found from.
        for n in [20, 69, 38] { try damage(archive, "UPDATE tasks SET body='AAAA' WHERE id='\(ids[n])'") }
        let memory = try SessionMemory(store: archive.open())
        #expect(memory.selected == first.selected && !memory.temporary && memory.unreadable == 3)
        #expect(memory.recent.count == 30 && memory.recent.first?.request == "job 68" && memory.unfinished.count == 34)
        #expect(try await memory.recall("job 0", bytes: 4_000).contains("job 0"))
        #expect(try memory.sessions().map(\.title) == ["job 68"])
        var next = MemoryTask("after the damage", source: "typed")
        #expect(memory.checkpoint(&next))
        let reopened = try SessionMemory(store: archive.open())
        #expect(reopened.recent.first?.request == "after the damage" && reopened.unreadable == 3)
        // The damaged rows are still there, and so is the copy from before the damage once a new one is due.
        let backup = archive.folder.appending(path: "previous.sqlite")
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-90_000)], ofItemAtPath: backup.path)
        reopened.snapshot()
        #expect(try SessionMemory(store: archive.open("before-damage.sqlite")).unreadable == 0)
        #expect(try SessionMemory(store: archive.open("previous.sqlite")).recent.first?.request == "after the damage")
    }
    @Test func damagedFilesAndPreferencesAreNeverWrittenOver() throws {
        let archive = Archive()
        defer { try? FileManager.default.removeItem(at: archive.folder) }
        let first = try SessionMemory(store: archive.open())
        var task = MemoryTask("job", source: "typed")
        first.checkpoint(&task)
        #expect(first.remember("fruit pears").hasPrefix("updated"))
        let note: [String: Any] = ["op": "write", "name": "list", "text": "pears", "revision": 0]
        try first.editFile(note)
        try damage(archive, "UPDATE preferences SET body='AAAA'")
        try damage(archive, "UPDATE workspaces SET body='AAAA'")
        let memory = try SessionMemory(store: archive.open())
        #expect(memory.unreadable == 2 && memory.recent.first?.request == "job" && memory.files.isEmpty && memory.shared.isEmpty)
        #expect(throws: Issue.self) { try memory.editFile(note) }
        #expect(memory.remember("fruit plums").hasPrefix("FAILED"))
        try memory.select()
        try memory.editFile(note)
        #expect(memory.files.first?.text == "pears" && memory.unreadable == 0)
    }
}

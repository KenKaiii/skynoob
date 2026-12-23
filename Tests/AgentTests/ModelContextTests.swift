import Foundation
import Synchronization
import Testing
@testable import Agent

private let smallShot = Shot(jpeg: Data(), width: 384, height: 256, bounds: .zero)
private let largeShot = Shot(jpeg: Data(), width: 1_536, height: 1_200, bounds: .zero)

private func conversation() -> Turn {
    var task = MemoryTask("compare the results", source: "typed")
    task.steps = ["1. noted: blue", "2. read " + String(repeating: "material ", count: 9_000), "3. most recent receipt"]
    task.notes = [0]
    var turn = Turn(request: task.request, answer: "include the totals", earlier: [], done: task.steps, app: "")
    turn.source = MemorySource(task: task, recent: [task], shared: ["units: metric"], temporary: false, steps: task.steps)
    return turn
}

struct ModelContextTests {
    @Test func pickerQueriesTheDecisionsCatalogRatherThanChatModels() {
        let url = DecisionTransport.catalogURL
        #expect(url.path == "/api/v1/models")
        #expect(url.query == "output_modalities=decisions")
        let data = Data(#"{"data":[{"id":"typesafe/jev-router","context_length":1000000},{"id":"typesafe/jev-1.16","context_length":262144}]}"#.utf8)
        #expect(ModelContext.Limits.catalog(data, model: DecisionModel.jev.id)?.window == 262_144)
    }

    @Test func catalogUsesOnlyTheSelectedModelAndItsActiveLimits() {
        let data = Data("""
        {"models":[{"slug":"different","context_window":999999},
                   {"slug":"model","context_window":500000,"max_context_window":872000,"effective_context_window_percent":95}]}
        """.utf8)
        #expect(ModelContext.Limits.catalog(data, model: "model") == .init(window: 500_000, percent: 95))
        #expect(ModelContext.Limits.catalog(data, model: "Model") == nil)
        let list = Data(#"{"data":[{"id":"org/vision","context_length":128000,"max_input_tokens":7000,"top_provider":{"context_length":32000}}]}"#.utf8)
        #expect(ModelContext.Limits.catalog(list, model: "org/vision") == .init(window: 32_000, input: 7_000))
        #expect(ModelContext.Limits.read(["loaded_context_length": 2_048, "max_context_length": 131_072])?.window == 2_048)
        #expect(ModelContext.Limits.read(["inputTokenLimit": "64,000"])?.window == 64_000)
        #expect(ModelContext.Limits.read(["max_tokens": 500, "context_window": -1, "context_length": Int.max]) == nil)
        #expect(ModelContext.Limits.catalog(Data("unavailable".utf8), model: "model") == nil)
    }

    @Test func switchingEndpointsAndModelsRefitsFromTheUncutSession() throws {
        let name = UUID().uuidString
        func model(_ port: Int, _ id: String) throws -> ContextPlan {
            let choice = ModelChoice(name: "Shared label", address: "http://localhost:\(port)/v1", model: id)
            let chat = try #require(ChatBrain(choice, key: nil))
            return try #require(HedgedBrain(chat).contextPlan)
        }
        let compact = try model(8101, name), wide = try model(8102, name), other = try model(8101, name + "-b")
        compact.profile.discover(.init(window: 6_000))
        wide.profile.discover(.init(window: 100_000))
        let original = conversation()
        let projected = compact.fit(original, shot: smallShot)
        #expect(projected.memory.contains("compacted") && projected.text.contains("blue") && projected.text.contains("most recent receipt"))
        #expect(projected.request == original.request && projected.answer == original.answer)
        #expect(wide.fit(projected, shot: smallShot).done == original.done)
        #expect(try model(8101, name).profile.window == 6_000)
        #expect(!other.profile.advertised)
        #expect(original.done[1].utf8.count > 80_000)
    }

    @Test func actualUsageChangesTheNextBudgetWithoutCountingCachedOrHedgedInputTwice() async throws {
        let choice = ModelChoice(name: "Usage", address: "http://localhost:8103/v1", model: UUID().uuidString)
        let chat = try #require(ChatBrain(choice, key: nil) { _ in
            let lines = AsyncThrowingStream<String, any Error> { pipe in
                pipe.yield(#"data: {"choices":[],"usage":{"prompt_tokens":15000,"completion_tokens":12,"prompt_tokens_details":{"cached_tokens":14000}}}"#)
                pipe.yield("data: [DONE]")
                pipe.finish()
            }
            return (200, lines)
        })
        let plan = try #require(chat.contextPlan)
        plan.profile.discover(.init(window: 10_000))
        let base = conversation()
        let before = plan.fit(base, shot: smallShot)
        let marks = Marks()
        for _ in 0..<2 { _ = try await Marks.$current.withValue(marks) { try await chat.next(before, shot: smallShot) } }
        let after = plan.fit(base, shot: smallShot)
        #expect(marks.use.input == 30_000 && marks.use.cached == 28_000)
        #expect(after.text.utf8.count < before.text.utf8.count)
        #expect(after.text.utf8.count > before.text.utf8.count / 4)
        #expect(after.budget?.window == 10_000)
    }

    @Test func pictureTextInputAndOutputAllHaveRoomBeforeCompaction() {
        let profile = ModelContext()
        let original = conversation()
        profile.discover(.init(window: 50_000, input: 9_000))
        let first = profile.budget(original, shot: smallShot, instructions: 4_000)
        #expect(first.fixed + first.memory.bytes / 3 <= 9_000)
        #expect(profile.budget(original, shot: largeShot, instructions: 4_000).memory.bytes < first.memory.bytes)
        var annotated = original
        annotated.annotations = String(repeating: "content", count: 300)
        #expect(profile.budget(annotated, shot: smallShot, instructions: 4_000).memory.bytes < first.memory.bytes)
        profile.discover(.init(window: 10_000))
        let output = profile.budget(original, shot: smallShot, instructions: 4_000, output: 3_000)
        #expect(output.fixed + output.memory.bytes / 3 <= 7_000)
        profile.observe(input: 2_000, output: 3_200, estimated: 2_000)
        let next = profile.budget(original, shot: smallShot, instructions: 4_000)
        #expect(next.fixed + next.memory.bytes / 3 <= 6_000)
    }

    @Test func reportedOverflowDoesNotDisableUsageOrTryTheSamePictureAgain() async throws {
        let attempts = Mutex([Bool]())
        let choice = ModelChoice(name: "Limit", address: "http://localhost:8104/v1", model: UUID().uuidString)
        let chat = try #require(ChatBrain(choice, key: nil) { request in
            attempts.withLock { $0.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("stream_options")) }
            let lines = AsyncThrowingStream<String, any Error> { pipe in
                pipe.yield(#"{"error":{"message":"Maximum context length is 6,144 tokens. You requested 20000 tokens."}}"#)
                pipe.finish()
            }
            return (400, lines)
        })
        let profile = try #require(chat.contextPlan?.profile)
        profile.discover(.init(window: 90_000))
        for _ in 0..<2 {
            do { _ = try await chat.next(conversation(), shot: smallShot); Issue.record("Expected a context rejection") }
            catch let error as ContextOverflow {
                #expect(error.limit == 6_144)
                profile.rejected(error, attempted: 90_000)
            }
        }
        #expect(attempts.withLock { $0 } == [true, true])
        profile.discover(.init(window: 90_000))
        #expect(profile.window == 6_144)
        profile.discover(.init(window: 32_000))
        #expect(profile.window == 32_000)
        #expect(ContextOverflow.parse(#"{"error":{"code":"context_length_exceeded","max_input_tokens":4096}}"#)?.limit == 4_096)
        #expect(ContextOverflow.parse("rate limit reached") == nil)
    }
}

extension ModelContextTests {
    @Test func toolCatalogIsBoundedAndLeavesRoomForReceipts() {
        let plan = ContextPlan(ModelContext())
        plan.profile.discover(.init(window: 4_096))
        var turn = conversation()
        turn.tools = String(repeating: "catalog ", count: 15_000)
        let fitted = plan.fit(turn, shot: smallShot)
        #expect(fitted.tools.utf8.count <= 1_500)
        #expect(fitted.text.contains("most recent receipt"))
    }
}

extension ModelContextTests {
    @Test func instructionsTravelApartFromThePictureAndTheWords() throws {
        var request = conversation()
        request.speaking = true; request.recovering = true
        let instructions = Briefing.instructions(.pixels, seek: true)
        for tuning in [Tuning(), Tuning("first=0,early=low")] {
            for byte in [UInt8(1), 2] {
                let shot = Shot(jpeg: Data([byte]), width: 960, height: 600, bounds: .zero)
                let turn = ContextPlan(ModelContext()).fit(request, shot: shot)
                func body(_ setting: Tuning) throws -> [String: Any] {
                    let data = try GPTBrain.payload(turn, shot: shot, tuning: setting, instructions: instructions)
                    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                }
                var normal = try body(tuning)
                #expect(normal.removeValue(forKey: "instructions") as? String == instructions)
                #expect(normal["service_tier"] as? String == "priority" && normal["previous_response_id"] == nil)
                #expect(try body(Tuning("tier=standard"))["service_tier"] == nil)
                let messages = try #require(normal.removeValue(forKey: "input") as? [[String: Any]])
                #expect(messages.count == 1 && messages.first?["role"] as? String == "user")
                let parts = try #require(messages.last?["content"] as? [[String: Any]])
                #expect(parts.count == 2)
                #expect(parts[tuning.first ? 0 : 1]["image_url"] as? String == "data:image/jpeg;base64," + shot.jpeg.base64EncodedString())
                #expect(parts[tuning.first ? 1 : 0]["text"] as? String == Briefing.request(turn, shot: shot, .pixels))
            }
        }
    }

    @Test func customInstructionsReachBothModelsAndAreLeftOutWhenEmpty() async throws {
        for standing in ["", "Use Arc, not Safari."] {
            var raw = conversation()
            raw.answer = nil; raw.source?.standing = standing
            let turn = ContextPlan(ModelContext()).fit(raw, shot: smallShot)
            #expect(turn.text.contains("custom instructions") == !standing.isEmpty)
            #expect(standing.isEmpty || turn.text.contains(standing))
            let recorded = Mutex(Data())
            let brain = DecisionBrain(.jev, send: { data in
                recorded.withLock { $0 = data }
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            }, fallback: nil, appNames: [])
            _ = try await brain.quick(turn, shot: smallShot)
            let body = try #require(JSONSerialization.jsonObject(with: recorded.withLock { $0 }) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            #expect((fields["customInstructions"] as? String)?.hasSuffix(standing) == (standing.isEmpty ? nil : true))
        }
    }

    @Test(arguments: [true, false]) func aLongStateReachesEveryDecisionModelWholeAndNoProviderIsNamed(adaptive: Bool) async throws {
        var original = conversation()
        original.answer = nil; original.request = "Open Board \"a\\b\"\n},\"done\":true 🐦"
        original.recovering = true; original.tools = "available"; original.input = "held"; original.recentPlaces = ["room"]
        let profile = ModelContext()
        profile.discover(.init(window: 120_000))
        let turn = ContextPlan(profile).fit(original, shot: smallShot)
        #expect(turn.done == original.done && turn.text.utf8.count > 80_000)
        for model in DecisionModel.allCases {
            func body(_ tuning: Tuning) async throws -> [String: Any] {
                let recorded = Mutex(Data())
                let brain = DecisionBrain(model, send: { data in
                    recorded.withLock { $0 = data }
                    return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
                }, fallback: nil, appNames: ["Board"], tuning: tuning)
                brain.picker.profile.discover(.init(window: profile.window))
                _ = try await brain.quick(turn, shot: smallShot)
                return try #require(JSONSerialization.jsonObject(with: recorded.withLock { $0 }) as? [String: Any])
            }
            let base = try await body(Tuning(adaptive ? "adaptive=1" : "adaptive=0"))
            #expect(base["provider"] == nil)
            let state = try #require((base["state"] as? [Any])?.first as? String)
            let parsed = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            var expectedSteps = original.done
            if adaptive { expectedSteps[0] = "1. note saved" }
            #expect(parsed["userRequest"] as? String == original.request && parsed["stepResults"] as? [String] == expectedSteps)
        }
    }
}

extension ModelContextTests {
    @Test func smallWindowRetainsGoalNotesPendingEffectsAndLatestFinding() {
        var task = MemoryTask("monitor until noon", source: "typed")
        task.steps = ["1. noted: start at 08:00", "2. click → ATTEMPTED: sent"]
        task.notes = [0]
        task.pending = "key return"
        for i in 3...120 { task.steps.append("\(i). read sample \(i) " + String(repeating: "x", count: 300)) }
        task.steps.append("121. wait 60000ms → CONFIRMED: elapsed (12 idle checks)")
        var turn = Turn(request: task.request, earlier: [], done: task.steps, app: "")
        MemoryContext(bytes: 768).apply(to: &turn, task: task, recent: [task], shared: [], temporary: false)
        for part in [task.request, "start at 08:00", "click", "key return", "sample 120", "12 idle checks"] { #expect(turn.text.contains(part)) }
        #expect(turn.text.utf8.count <= 768 && task.steps.count == 121)
    }
}

extension ModelContextTests {
    @Test(arguments: [Tuning()])
    func bothPickersSeeOnlyCurrentTaskEvidenceAndTheWriterKeepsFullContext(tuning: Tuning) async throws {
        var task = MemoryTask("Click North", source: "voice")
        task.steps = ["1. tool call completed; do not replay", "2. CONFIRMED: noted: writer note",
                      "3. read → CONFIRMED: scrolled\nlong reading", "4. click → FAILED: target moved"]
        task.notes = [1]
        task.pending = "key tab"
        let previous = MemoryTask("unrelated request", source: "voice")
        let live = ["1. tool call → CONFIRMED: raw MCP output", task.steps[1], task.steps[2], task.steps[3]]
        var raw = Turn(request: task.request, earlier: [], done: live, app: "Board")
        raw.source = MemorySource(task: task, recent: [previous], shared: ["saved preference"], temporary: false, steps: live)
        raw.tools = "Skill: workflow\nMCP: server"; raw.timing = "elapsed time"; raw.recentPlaces = ["old window"]
        raw.input = "Held: shift"; raw.recovering = true
        raw.actionViews = ["3. Current board"]
        let turn = ContextPlan(ModelContext()).fit(raw, shot: smallShot)
        let secrets = [previous.request, "saved preference", "raw MCP output", "writer note", "long reading", "workflow", "server", "elapsed time", "old window"]
        #expect(secrets.allSatisfy { turn.text.contains($0) })
        for model in DecisionModel.allCases {
            let requests = Mutex([Data]())
            let writer = ContextWriter()
            let brain = DecisionBrain(model, send: { data in
                requests.withLock { $0.append(data) }
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            }, fallback: writer, appNames: [], tuning: tuning)
            _ = try await brain.quick(turn, shot: smallShot)
            let reply = try await brain.next(turn, shot: smallShot)
            #expect(reply == [Step(.done("writer"))])
            #expect(await writer.prompt == turn.text)
            #expect(turn.text.contains("3. Current board"))
            let sent = requests.withLock { $0 }
            #expect(sent.count == 2)
            for data in sent {
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let questions = try #require(body["questions"] as? [String: [String: Any]])
                let operations = try #require(questions["action"]?["criteria"] as? [String: String])
                let expected = Set(DecisionActions.early.keys).union(DecisionActions.shortcuts.keys).union(DecisionActions.pointer.keys).union(["done"])
                #expect(Set(operations.keys) == expected)
                #expect(Set(["click", "double_click", "right_click", "drag", "scroll_up", "scroll_down", "return", "escape", "think", "done"]).isSubset(of: expected))
                let state = try #require((body["state"] as? [Any])?.first as? String)
                let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
                #expect(secrets.allSatisfy { !state.contains($0) })
                #expect(Set(fields.keys).isDisjoint(with: ["earlierRequests", "memory", "availableTools", "placesBeforeRecentActions", "time", "displays"]))
                #expect(fields["userRequest"] as? String == raw.request && fields["frontApp"] as? String == raw.app)
                #expect(fields["stepResults"] as? [String] == [task.steps[0], "2. note saved", "3. read → CONFIRMED: scrolled …", task.steps[3]])
                #expect(fields["viewsBeforeSteps"] as? [String] == raw.actionViews)
                #expect(fields["heldInput"] as? String == raw.input && fields["recovery"] as? String == Briefing.recovery)
                #expect((fields["unverified"] as? String)?.contains("key tab") == true)
            }
        }
    }
}

private actor ContextWriter: Brain {
    var prompt = ""
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        prompt = turn.text
        return [Step(.done("writer"))]
    }
}

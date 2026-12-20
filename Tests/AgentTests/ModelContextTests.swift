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
        let url = JevTransport.catalogURL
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
    @Test func developerExperimentOnlyMovesTheUnchangedInstructions() throws {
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
                var experiment = tuning
                experiment.developer = true
                var changed = try body(experiment)
                #expect(normal.removeValue(forKey: "instructions") as? String == instructions)
                #expect(changed["instructions"] == nil && changed["service_tier"] == nil && changed["previous_response_id"] == nil)
                let messages = try #require(changed.removeValue(forKey: "input") as? [[String: Any]])
                #expect(messages.count == 2)
                #expect(messages.first?["role"] as? String == "developer" && messages.first?["content"] as? String == instructions)
                let old = try #require(normal.removeValue(forKey: "input") as? [[String: Any]])
                #expect(NSDictionary(dictionary: normal).isEqual(to: changed))
                #expect(NSArray(array: old).isEqual(to: Array(messages.dropFirst())))
                let parts = try #require(messages.last?["content"] as? [[String: Any]])
                #expect(parts.count == 2)
                #expect(parts[tuning.first ? 0 : 1]["image_url"] as? String == "data:image/jpeg;base64," + shot.jpeg.base64EncodedString())
                #expect(parts[tuning.first ? 1 : 0]["text"] as? String == Briefing.request(turn, shot: shot, .pixels))
            }
        }
    }

    @Test func movingTheRequestPreservesLongStateAndOnlyClefSorts() async throws {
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
                _ = try await brain.quick(turn, shot: smallShot)
                return try #require(JSONSerialization.jsonObject(with: recorded.withLock { $0 }) as? [String: Any])
            }
            var base = try await body(Tuning())
            var sorted = try await body(Tuning("latency=1"))
            #expect(base["provider"] == nil)
            let provider = sorted.removeValue(forKey: "provider") as? [String: String]
            #expect(provider == (model == .jev ? nil : ["sort": "latency"]))
            #expect(NSDictionary(dictionary: base).isEqual(to: sorted))
            var first = try await body(Tuning("requestfirst=1"))
            let state = try #require(base.removeValue(forKey: "state") as? [Any])
            let moved = try #require(first.removeValue(forKey: "state") as? [Any])
            #expect(NSDictionary(dictionary: base).isEqual(to: first))
            #expect(NSArray(array: Array(state.dropFirst())).isEqual(to: Array(moved.dropFirst())))
            let before = try #require(state.first as? String), after = try #require(moved.first as? String)
            #expect(!before.hasPrefix(#"{"userRequest":"#) && after.hasPrefix(#"{"userRequest":"#))
            let parsed = try #require(JSONSerialization.jsonObject(with: Data(after.utf8)) as? [String: Any])
            let expected = try #require(JSONSerialization.jsonObject(with: Data(before.utf8)) as? NSDictionary)
            #expect(expected.isEqual(to: parsed))
            #expect(parsed["userRequest"] as? String == original.request && parsed["stepResults"] as? [String] == original.done)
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

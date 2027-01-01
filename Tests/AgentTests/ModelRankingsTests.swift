import Foundation
import Testing
@testable import Agent

@Suite struct ModelRankingsTests {
    private func catalog(_ entries: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["data": entries])
    }
    private func entry(_ model: String, _ index: Int, decision: Bool = true) -> [String: Any] {
        ["id": "vendor/" + model, "name": "Vendor: " + model,
         "architecture": ["input_modalities": ["text", "image"], "output_modalities": [decision ? "decisions" : "text"]],
         "endpoints": [decision ? "/api/v1/decisions" : "/api/v1/chat/completions"],
         "benchmarks": ["artificial_analysis": ["decision_index": index]]]
    }
    @Test func topTenRequireScreenshotsDecisionEndpointAndAnIndex() throws {
        var rows = (1...12).map { entry("model-\($0)", $0) }
        var text = entry("text", 88), batch = entry("batch", 89), unscored = entry("unscored", 95)
        text["architecture"] = ["input_modalities": ["text"], "output_modalities": ["decisions"]]
        batch["endpoints"] = ["/api/v1/batches"]
        unscored["benchmarks"] = ["artificial_analysis": ["intelligence_index": 96]]
        rows += [text, batch, unscored, entry("wrong-role", 94, decision: false), entry("bad/path", 96), entry("model-12", 12), entry("new:free", 76)]
        let best = ModelRankings.ranked(.decision, catalog: try catalog(rows))
        #expect(best.map(\.score) == [76, 12, 11, 10, 9, 8, 7, 6, 5, 4])
        #expect(best.first?.id == "vendor/new:free")
        #expect(DecisionModel(rawValue: "vendor/new:free")?.id == "vendor/new:free")
        #expect(DecisionModel(rawValue: "vendor/new:batch") == nil)
    }
    @Test func aDesktopScoreCannotBeSharedBetweenProvidersWithTheSameModelName() throws {
        let first = entry("Model-2", 7, decision: false)
        var second = first
        second["id"] = "other/model-2"
        second["name"] = "Other: Model 2"
        let scores = Data(#"{"results":[{"model":"Model 2","official":true,"modelType":"e2e","stepBudget":500,"binaryAccuracy":42}]}"#.utf8)
        let duplicate = try catalog([first, first])
        #expect(ModelRankings.ranked(.main, catalog: duplicate, results: scores).map(\.id) == ["vendor/Model-2"])
        let ambiguous = try catalog([first, second])
        #expect(ModelRankings.ranked(.main, catalog: ambiguous, results: scores).isEmpty)
    }

    @Test func onlyOfficialFullDesktopRunsAreMatchedToLiveChatModels() throws {
        let vision = try catalog([entry("Model-2.0", 7, decision: false), entry("Other", 8, decision: false), entry("Model-2", 9, decision: false)])
        let scores = Data(#"""
        {"results":[
          {"model":"Model 2.0","official":true,"modelType":"e2e","stepBudget":500,"binaryAccuracy":22.5},
          {"model":"Model 2.0","official":true,"modelType":"e2e","stepBudget":500,"binaryAccuracy":25,"datasetScope":"full"},
          {"model":"Other","official":true,"modelType":"e2e","stepBudget":500,"binaryAccuracy":88,"datasetScope":"offline"},
          {"model":"Other","official":false,"modelType":"e2e","stepBudget":500,"binaryAccuracy":95},
          {"model":"Other","official":true,"modelType":"agent","stepBudget":500,"binaryAccuracy":73},
          {"model":"Other","official":true,"modelType":"e2e","stepBudget":150,"binaryAccuracy":77}
        ]}
        """#.utf8)
        let best = ModelRankings.ranked(.main, catalog: vision, results: scores)
        #expect(best.map(\.score) == [25])
        let item = try #require(best.first)
        #expect(item.choice.model == "vendor/Model-2.0" && item.choice.throughOpenRouter)
        #expect(ModelRankings.ranked(.main, catalog: vision, results: nil).isEmpty)
        #expect(ModelRankings.ranked(.decision, catalog: Data("unavailable".utf8)).isEmpty)
    }
}

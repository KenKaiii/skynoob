import Foundation

package struct ModelRankings: Sendable {
    package enum Role: String, Sendable { case main = "text", decision = "decisions" }
    package struct Entry: Sendable, Equatable {
        package let id: String
        package let name: String
        package let score: Double
        package var choice: ModelChoice { ModelChoice(name: name, address: DecisionTransport.base.absoluteString, model: id) }
    }
    package let writers: [Entry]
    package let decisions: [Entry]

    package static func fetch() async -> Self {
        async let decisions = load(url(.decision))
        async let vision = load(url(.main))
        async let results = load(URL(string: "https://osworld-v2.xlang.ai/static/data/leaderboard/official-results.json"))
        return await Self(writers: ranked(.main, catalog: vision, results: results), decisions: ranked(.decision, catalog: decisions))
    }
    static func url(_ role: Role) -> URL {
        DecisionTransport.base.appendingPathComponent("models").appending(queryItems: [
            URLQueryItem(name: "input_modalities", value: "image"), URLQueryItem(name: "output_modalities", value: role.rawValue)
        ])
    }
    private static func load(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpShouldHandleCookies = false
        return await Link.shared.catalog(request)
    }

    private typealias Row = [String: Any]
    private static func rows(_ data: Data?, _ key: String) -> [Row] {
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? Row else { return [] }
        return json[key] as? [Row] ?? []
    }
    private static func normalized(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." }
    }
    private static func desktopScores(_ data: Data?) -> [String: Double] {
        var scores = [String: Double]()
        for result in rows(data, "results") {
            // Early OSWorld 2 releases had only the full dataset and omit datasetScope.
            guard result["official"] as? Bool == true, result["modelType"] as? String == "e2e",
                  (result["datasetScope"] as? String ?? "full") == "full", result["stepBudget"] as? Int == 500,
                  let name = result["model"] as? String, let score = result["binaryAccuracy"] as? Double else { continue }
            let key = normalized(name)
            scores[key] = max(scores[key] ?? 0, score)
        }
        return scores
    }
    static func ranked(_ role: Role, catalog: Data?, results: Data? = nil) -> [Entry] {
        let desktop = desktopScores(results)
        let endpoint = role == .main ? "/api/v1/chat/completions" : "/api/v1/decisions"
        var matches = [Entry]()
        var writerIDs = [String: Set<String>]()
        for row in rows(catalog, "data") {
            guard let id = row["id"] as? String, id.first != "~", DecisionModel(rawValue: id) != nil,
                  let label = row["name"] as? String, let name = label.components(separatedBy: ": ").last,
                  !name.isEmpty, name.count <= 80, !name.contains(where: { $0.isNewline }) else { continue }
            // OSWorld reports names, not provider IDs. An ambiguous name cannot identify a winner.
            if role == .main { writerIDs[normalized(name), default: []].insert(id) }
            guard let architecture = row["architecture"] as? Row, let input = architecture["input_modalities"] as? [String],
                  input.contains("text"), input.contains("image"), (architecture["output_modalities"] as? [String])?.contains(role.rawValue) == true,
                  (row["endpoints"] as? [String])?.contains(endpoint) == true else { continue }
            let score: Double?
            switch role {
            case .decision:
                let analysis = (row["benchmarks"] as? Row)?["artificial_analysis"] as? Row
                score = analysis?["decision_index"] as? Double
            case .main: score = desktop[normalized(name)]
            }
            guard let score, score > 0, score <= 100 else { continue }
            matches.append(Entry(id: id, name: name, score: score))
        }
        if role == .main { matches.removeAll { writerIDs[normalized($0.name)]?.count != 1 } }
        var seen = Set<String>()
        matches.sort { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }
        return Array(matches.filter { seen.insert($0.id).inserted }.prefix(10))
    }
}

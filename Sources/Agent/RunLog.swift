import Foundation

/// Numbers only for one request, including interrupted work, so live speed can be judged over many runs. No words, pictures or addresses.
package struct RunRecord: Codable, Sendable {
    package var source: String
    package var brain = ""
    package var outcome: String
    /// First word spoken (or typed request received) to the first action.
    package var firstActionMs: Int?
    /// Last word spoken to the first action; negative means it acted while they were still talking.
    package var firstActionAfterSpeechMs: Int?
    /// How long the words behind the first action had been heard before it ran.
    package var decisionMs: Int?
    package var talkingMs: Int
    /// Last word spoken to the recogniser calling the transcript final.
    package var finalLagMs: Int?
    package var endAfterSpeechMs: Int
    package var endMs: Int
    package var looks: Int
    package var dropped: Int
    package var actions: Int
    package var failed: Int
    /// Last word spoken to the request being put to the model as finished, and what ended it.
    package var endpointMs: Int?
    package var endedBy: String?
    /// Times the request was taken as finished on silence alone and they then carried on.
    package var withdrawn: Int?
    /// Questions put to the model, and what they used where the service reports it.
    package var asks: Int?
    package var tokensIn: Int?, tokensCached: Int?, tokensOut: Int?
    package var cost: Double?
    /// Steps carried out without asking a model.
    package var local: Int?
    // Totals per request. Concurrent looks, preparation and model time overlap.
    var phasesMs: [String: Int]?
    // One group per look; each retry and parallel send has its own entry.
    var attempts: [[ModelAttempt.Sample]]?
    /// When the request began by the wall clock, and which build ran it.
    package var at: String?
    package var build: String?
    // One entry per look, in the same order as `attempts`.
    package var views: [LookRecord]?
    // One entry per action carried out, in order.
    package var steps: [StepRecord]?
}

/// One action, for the run log: when it ran, its kind, how long it took and the look that planned it (0: done on this Mac without a model).
package struct StepRecord: Codable, Sendable {
    package var atMs: Int
    package var kind: String
    package var ms: Int
    package var failed: Bool
    package var look: Int
    /// How long a pause that could end early would have been.
    package var asked: Int?
    /// After a click, whether anything on the screen had changed by the next look. Nil: not looked at.
    package var changed: Bool?
    /// Why a step failed, in this app's own words; anything in “quotes” is left out, so a message must quote every name, address or text it holds.
    package var why: String?
}

/// One look, for the run log: when and why it was asked, what the picture cost and what became of it. Labels and numbers only, never words or pictures.
package struct LookRecord: Codable, Sendable {
    package var n = 0
    /// Milliseconds after the request began.
    package var atMs = 0
    package var why = ""
    package var talking = false
    /// A one-off capture was taken instead of the stream's newest frame.
    package var fresh = false
    package var shotMs: Int?, firstMs: Int?, modelMs: Int?
    package var phasesMs: [String: Int]?
    /// The kinds of command the model wrote, never their contents.
    package var commands: [String]?
    package var fate: String?
}

/// Keeps the numbers of finished and interrupted requests on this Mac and sums them up: median and tail, live speech apart from typed and simulated.
package enum RunLog {
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Skynoob/runs.jsonl")
    }
    package static func append(_ record: RunRecord) {
        guard var line = try? JSONEncoder().encode(record) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else { try? line.write(to: file, options: .atomic) }
    }
    static func rank(_ values: [Int], _ share: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count) * share).rounded(.up)) - 1 < 0 ? 0 : Int((Double(sorted.count) * share).rounded(.up)) - 1)]
    }
    static func summary(_ records: [RunRecord]) -> String {
        var lines = [String]()
        for source in ["voice", "simulated", "typed"] {
            let runs = records.filter { $0.source == source }
            guard !runs.isEmpty else { continue }
            let label = source == "voice" ? "LIVE human speech" : source == "simulated" ? "Simulated speech (words fed on a timer)" : "Typed requests"
            lines.append("\(label): \(runs.count) runs")
            for brain in Set(runs.map(\.brain)).sorted() {
                let set = runs.filter { $0.brain == brain }
                func row(_ name: String, _ values: [Int]) -> String {
                    guard let median = rank(values, 0.5), let tail = rank(values, 0.9), let worst = values.max() else { return "    \(name): no data" }
                    return "    \(name): median \(median) ms · 90th percentile \(tail) ms · worst \(worst) ms (n=\(values.count))"
                }
                let outcomes = Dictionary(grouping: set, by: \.outcome).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
                lines.append("  \(brain.isEmpty ? "unknown brain" : brain) · \(set.count) runs · \(outcomes) · \(set.reduce(0) { $0 + $1.failed }) failed actions of \(set.reduce(0) { $0 + $1.actions })")
                lines.append(row("words heard to first action", set.compactMap(\.decisionMs)))
                lines.append(row("first word to first action", set.compactMap(\.firstActionMs)))
                if source != "typed" {
                    lines.append(row("end of speech to first action (negative = acted while talking)", set.compactMap(\.firstActionAfterSpeechMs)))
                    lines.append(row("end of speech to transcript final", set.compactMap(\.finalLagMs)))
                    lines.append(row("end of speech to finished", set.filter { $0.outcome == "finished" }.map(\.endAfterSpeechMs)))
                } else {
                    lines.append(row("request to finished", set.filter { $0.outcome == "finished" }.map(\.endMs)))
                }
                let attempts = set.flatMap { ($0.attempts ?? []).flatMap { $0 } }
                for route in ModelAttempt.Route.allCases {
                    let samples = attempts.filter { $0.route == route }
                    guard !samples.isEmpty else { continue }
                    let shadow = samples.compactMap(\.disagreed)
                    let ends = Dictionary(grouping: samples) { $0.terminal?.rawValue ?? "unknown" }
                    let counts = ends.map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
                    lines.append("    \(route.rawValue): \(samples.count) attempts (\(counts)), \(samples.filter { $0.won == true }.count) won")
                    if !shadow.isEmpty { lines.append("      earlier writer differed from late pick: \(shadow.filter { $0 }.count)/\(shadow.count)") }
                    let handed = Dictionary(grouping: samples.compactMap(\.handed), by: \.rawValue)
                    if !handed.isEmpty { lines.append("      handed over: " + handed.map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")) }
                    let usage: [(String, KeyPath<ModelAttempt.Sample, Int?>)] = [("in", \.input), ("cached", \.cached), ("cache writes", \.written), ("out", \.output)]
                    var totals = usage.compactMap { name, field -> String? in
                        let values = samples.compactMap { $0[keyPath: field] }
                        return values.isEmpty ? nil : "\(values.reduce(0, +)) \(name) (n=\(values.count))"
                    }
                    let prices = samples.compactMap(\.cost)
                    if !prices.isEmpty { totals.append(String(format: "$%.6f", prices.reduce(0, +)) + " (n=\(prices.count))") }
                    if !totals.isEmpty { lines.append("      reported use: " + totals.joined(separator: ", ")) }
                    for (name, field) in ModelAttempt.Sample.times {
                        let values = samples.compactMap { $0[keyPath: field] }
                        if !values.isEmpty { lines.append(row("  " + name, values)) }
                    }
                }
                for phase in Marks.Phase.allCases {
                    let values = set.compactMap { $0.phasesMs?[phase.rawValue] }
                    if !values.isEmpty { lines.append(row("total " + phase.rawValue, values)) }
                }
            }
        }
        // Builds side by side, oldest first, so a slowdown can be tied to the build that brought it.
        let stamped = records.filter { $0.source == "voice" && $0.build != nil }
        var builds = [String]()
        for run in stamped { if let build = run.build, !builds.contains(build) { builds.append(build) } }
        if !builds.isEmpty { lines.append("LIVE human speech by build, oldest first (medians):") }
        for build in builds {
            let set = stamped.filter { $0.build == build }
            func mid(_ values: [Int]) -> String { rank(values, 0.5).map { "\($0) ms" } ?? "no data" }
            lines.append("  \(build) · \(set.count) runs from \(set.first?.at ?? "?") · end of speech to first action \(mid(set.compactMap(\.firstActionAfterSpeechMs)))"
                         + " · to finished \(mid(set.filter { $0.outcome == "finished" }.map(\.endAfterSpeechMs))) · \(mid(set.map(\.looks)).replacingOccurrences(of: " ms", with: "")) looks")
        }
        return lines.isEmpty ? "No runs recorded yet." : lines.joined(separator: "\n")
    }
    package static func summary() -> String {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return summary(text.split(separator: "\n").compactMap { try? JSONDecoder().decode(RunRecord.self, from: Data($0.utf8)) })
    }
}

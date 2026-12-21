import Foundation
import Synchronization

/// How weak an answer from a decision model is still acted on. Acting starts at 0.6 and saying a request is finished at 0.7, and from there the
/// mark moves only on the owner's own use: whenever the writer answers the same picture, whether its first command was the step the decision
/// model named is kept, by how sure that model said it was. A step at or above the start is taken on trust until the writer has differed twice
/// there; a step below it has to be earned by the writer agreeing often enough, and is lost again when it stops agreeing. Each decision model has its
/// own tally, since their scores are not on one scale, and saying a request is finished is tallied apart from acting, since being right about
/// one says little about the other. Only yes and no are kept: no request, picture or text.
package final class Trust: Sendable {
    static let usual = 0.7, lowest = 0.5
    /// Where acting starts before anything is learnt. Raced on 21 December 2026 with everything from 0.5 acted on: 38 of 38 runs right.
    static let start = 0.6
    /// Needed in a step before it is believed: this many of its latest answers, and all but one in twenty the same as the writer's.
    static let enough = 20, kept = 40, share = 0.95
    private static let steps = [0.5, 0.55, 0.6, 0.65]
    private let tallies: Mutex<[String: [[Bool]]]>
    private let file: URL?

    package static let shared = Trust(file: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Skynoob/trust.json"))

    init(file: URL? = nil) {
        self.file = file
        let saved = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: [[Bool]]].self, from: $0) }
        tallies = Mutex((saved ?? [:]).filter { $0.value.count == Self.steps.count })
    }

    private static let ending = " (finishing)"
    private static func key(_ model: String, _ done: Bool) -> String { done ? model + ending : model }
    private static func step(_ sure: Double) -> Int? {
        guard sure < usual else { return nil }
        return steps.lastIndex { sure + 0.000_001 >= $0 }
    }

    func record(_ model: String, done: Bool = false, sure: Double, agreed: Bool) {
        guard let step = Self.step(sure) else { return }
        let key = Self.key(model, done)
        let all = tallies.withLock { all -> [String: [[Bool]]] in
            var rows = all[key] ?? Array(repeating: [], count: Self.steps.count)
            rows[step] = Array((rows[step] + [agreed]).suffix(Self.kept))
            all[key] = rows
            return all
        }
        guard let file, let data = try? JSONEncoder().encode(all) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// The weakest answer acted on for this model: each step below the usual mark has to earn its place, from the top down.
    func floor(_ model: String, done: Bool = false) -> Double {
        let rows = tallies.withLock { $0[Self.key(model, done)] } ?? []
        let begin = done ? Self.usual : Self.start
        var floor = Self.usual
        for step in Self.steps.indices.reversed() {
            let row = rows.indices.contains(step) ? rows[step] : []
            let agreed = row.count(where: { $0 })
            let earned = row.count >= Self.enough && Double(agreed) >= Self.share * Double(row.count)
            // Taken on trust from the start, until the writer has differed twice.
            let assumed = Self.steps[step] + 0.000_001 >= begin && row.count < Self.enough && row.count - agreed <= 1
            guard earned || assumed else { break }
            floor = Self.steps[step]
        }
        return floor
    }

    /// For `--stats`: where each decision model stands and what that rests on.
    package func summary() -> String {
        let all = tallies.withLock { $0 }
        guard !all.isEmpty else {
            return String(format: "Decision model answers are acted on from %.2f sure, and believed about a request being finished from %.2f; nothing learnt yet.",
                          Self.start, Self.usual)
        }
        return all.keys.sorted().map { name in
            let rows = all[name] ?? [], done = name.hasSuffix(Self.ending)
            let model = done ? String(name.dropLast(Self.ending.count)) : name
            let parts = Self.steps.indices.reversed().compactMap { step -> String? in
                guard rows.indices.contains(step), !rows[step].isEmpty else { return nil }
                return String(format: "%.2f and up: the writer agreed %d of %d", Self.steps[step], rows[step].count(where: { $0 }), rows[step].count)
            }
            return String(format: "%@ is %@ from %.2f sure", model, done ? "believed when it says a request is finished" : "acted on", floor(model, done: done))
                + (parts.isEmpty ? "" : " (" + parts.joined(separator: "; ") + ")")
        }.joined(separator: "\n")
    }
}

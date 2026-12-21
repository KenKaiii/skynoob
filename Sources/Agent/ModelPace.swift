import Synchronization

// Each endpoint/model has separate decision and writing windows. Only the race winner knows if a cancellation was a loss.
final class ModelPace: Sendable {
    static let tieMs = 40

    enum Result: Sendable {
        case command(Int), handoff(Int), outrun

        var suppliedCommand: Bool {
            if case .command = self { return true }
            return false
        }
        var milliseconds: Int? {
            switch self {
            case .command(let ms), .handoff(let ms): ms
            case .outrun: nil
            }
        }
    }
    private let samples = Mutex<[(at: Double, result: Result)]>([])

    func observe(_ result: Result, at time: Double = Marks.now) {
        samples.withLock { history in
            if history.count == 5 { history.removeFirst() }
            history.append((time, result))
        }
    }

    private func recent(at time: Double) -> [Result] {
        samples.withLock { $0.filter { time - $0.at < 600 }.map(\.result) }
    }

    private static func median(_ results: [Result]) -> Int? {
        let times = results.compactMap(\.milliseconds).sorted()
        guard !times.isEmpty else { return nil }
        let lower = times[(times.count - 1) / 2]
        return lower + (times[times.count / 2] - lower) / 2
    }

    func lead(limit: Int, writer: ModelPace, at time: Double = Marks.now) -> Int {
        guard limit > 0 else { return 0 }
        let results = recent(at: time)
        guard results.count >= 2 else { return limit }
        // Two consecutive handoffs or losses start a race immediately. A fresh pick earns the lead back.
        guard results.suffix(2).contains(where: \.suppliedCommand), let decision = Self.median(results) else { return 0 }
        let lead = min(limit, decision + max(25, decision / 4))
        guard let writing = Self.median(writer.recent(at: time)) else { return lead }
        // Even an immediately started writer cannot win before the tie window expires.
        return min(lead, 2 * max(0, writing + Self.tieMs - decision))
    }
}

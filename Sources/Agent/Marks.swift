import Foundation
import Synchronization

/// Millisecond marks for one stage, filled in by whoever does the work.
final class Marks: Sendable {
    @TaskLocal static var current: Marks?
    @TaskLocal static var attempt: ModelAttempt?
    @TaskLocal static var buffered = false
    private let requests = Mutex<[ModelAttempt]>([])
    let skippedModel = Mutex(false)
    func begin(_ route: ModelAttempt.Route, at start: Double) -> ModelAttempt {
        let attempt = ModelAttempt(route, start: start)
        requests.withLock { $0.append(attempt) }
        return attempt
    }
    var attempts: [ModelAttempt.Sample] { requests.withLock { $0 }.map(\.sample) }
    func attempts(since origin: Double) -> [ModelAttempt.Sample] { requests.withLock { $0 }.map { $0.sample(since: origin) } }
    var phases: [String: Int] { Dictionary(uniqueKeysWithValues: durations.withLock { $0 }.map { ($0.key.rawValue, Marks.ms($0.value)) }) }
    private let rows = Mutex<[String]>([])
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    enum Phase: String, CaseIterable {
        case capture, picture, controls, encode, gptPrepare, pickerPrepare, writerReady, pickerReady, writerBlocked, commandReady, dispatch, action, wait, receipt, appear, settle
    }
    private let durations = Mutex<[Phase: Double]>([:])
    func measure(_ phase: Phase, since start: Double, until end: Double = Marks.now) {
        durations.withLock { $0[phase, default: 0] += max(0, end - start) }
    }
    func include(_ mark: Marks) {
        let phases = mark.durations.withLock { $0 }
        durations.withLock { total in
            for (phase, seconds) in phases { total[phase, default: 0] += seconds }
        }
    }
    static func totals(_ marks: [Marks]) -> [String: Int] {
        var totals = [String: Double]()
        for mark in marks {
            for (phase, seconds) in mark.durations.withLock({ $0 }) { totals[phase.rawValue, default: 0] += seconds }
        }
        return totals.mapValues(ms)
    }
    static func note(_ name: String, since start: Double, phase: Phase? = nil) {
        guard let current else { return }
        let end = now
        if let phase { current.measure(phase, since: start, until: end) }
        current.rows.withLock { $0.append("\(name) \(ms(end - start))") }
    }
    /// A fact that is not a duration, such as whether a connection was reused.
    static func remark(_ text: String) { current?.rows.withLock { $0.append(text) } }
    /// What one question used, where the service says: tokens read, how many of those it already held from an earlier question, tokens written, and the charge.
    struct Use: Sendable, Equatable { var input = 0, cached = 0, output = 0, cost = 0.0, reported = false }
    private let used = Mutex(Use())
    static func spend(input: Int, cached: Int, output: Int, cost: Double?) {
        current?.used.withLock { $0.input += input; $0.cached += cached; $0.output += output; $0.cost += cost ?? 0; $0.reported = true }
    }
    var use: Use { used.withLock { $0 } }
    var detail: String {
        let rows = rows.withLock { $0 }, use = use
        let tokens = use.reported ? ["\(use.input) tokens in, \(use.cached) of them from the service's cache, \(use.output) out"] : []
        return rows.isEmpty && tokens.isEmpty ? "" : " (" + (rows + tokens).joined(separator: ", ") + ")"
    }
}

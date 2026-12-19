import Foundation
import OSLog
import Synchronization
import FoundationModels

enum AgentFailure: String, Error {
    case observation, planning, grounding, authorization, dispatch, verification, limit, interruptedTask
    private static let log = Logger(subsystem: "local.skynoob.mac", category: "turns")

    func record(_ error: Error? = nil) {
        // Do not log speech, screen content, URLs or framework error descriptions.
        let kind: String
        if let reason = error as? Authorization.Reason { kind = reason.rawValue }
        else if let error = error as? JevFailure { kind = "Jev." + error.rawValue }
        else if let model = error as? LanguageModelError {
            switch model {
            case .contextSizeExceeded: kind = "contextSizeExceeded"
            case .rateLimited: kind = "rateLimited"
            case .guardrailViolation: kind = "guardrailViolation"
            case .refusal: kind = "refusal"
            case .timeout: kind = "timeout"
            default: kind = "LanguageModelError"
            }
        } else { kind = error.map { String(describing: type(of: $0)) } ?? "none" }
        Self.log.error("Failure: \(self.rawValue, privacy: .public); error type: \(kind, privacy: .public)")
    }
}

struct TurnMetrics: Sendable {
    enum Stage: String, Sendable { case transcription, perception, planning, grounding, approval, dispatch, verification, recovery, complete, interrupted, unverified }
    var start: Double
    var stage: Stage = .transcription
    var intent: Double?
    var dispatched: Double?
    var verified: Double?
    var finished: Double?
    var interruptionDelay: Double?
    var approvalStart: Double?
    var approval = 0.0
    var inference = 0.0
    var verification = 0.0
    var frameAge = 0.0
    var ocr = 0.0
    var attempts = 0
    var summary: String {
        func ms(_ seconds: Double) -> String { String(format: "%.0f", seconds * 1000) }
        func at(_ time: Double?) -> String { time.map { ms($0 - start) } ?? "—" }
        if let interruptionDelay { return "interrupted · ms from word end: \(ms(interruptionDelay))" }
        return "\(stage.rawValue) · ms: intent \(at(intent)), dispatch \(at(dispatched)), verified \(at(verified)), done \(at(finished)) · frame age \(ms(frameAge)), OCR \(ms(ocr)), planning \(ms(inference)), approval \(ms(approval)), verification \(ms(verification)), attempts \(attempts)"
    }
    static func distribution(_ values: [Double]) -> String {
        let ordered = values.sorted()
        guard !ordered.isEmpty else { return "n=0" }
        func rank(_ q: Double) -> Double { ordered[Int(ceil(q * Double(ordered.count))) - 1] * 1000 }
        return String(format: "n=%d p50 %.0f ms p95 %.0f ms", ordered.count, rank(0.5), rank(0.95))
    }
}

struct TurnTrace: Sendable {
    enum Stage: String, Sendable { case observe, model, result, policy, dispatch, evidence, replan, finish, failure }
    struct Event: Sendable {
        let version: Int
        let observation: UUID
        let stage: Stage
        let target: Int
        let reason: String
        let elapsed: Double
    }
    @TaskLocal static var sink: (@Sendable (Event) -> Void)?
    @TaskLocal static var current: TurnTrace?
    private static let log = Logger(subsystem: "local.skynoob.mac", category: "turns")
    let version: Int
    let observation: UUID
    let start: Double
    let binding = MutexBox()
    final class MutexBox: Sendable { let value = Mutex(0) }
    var target: Int { binding.value.withLock { $0 } }
    func emit(_ stage: Stage, _ reason: Authorization.Reason? = nil, stale: InputNotSent.Cause? = nil) {
        let event = Event(version: version, observation: observation, stage: stage, target: target,
                          reason: reason?.rawValue ?? stale?.rawValue ?? "-", elapsed: ProcessInfo.processInfo.systemUptime - start)
        Self.sink?(event)
        let form = event.target < 0 ? "direct" : (event.target == 0 ? "window" : "listed")
        Self.log.info("stage=\(stage.rawValue, privacy: .public) form=\(form, privacy: .public) reason=\(event.reason, privacy: .public) ms=\(Int(event.elapsed * 1000))")
    }
}

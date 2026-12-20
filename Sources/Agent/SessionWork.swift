import Foundation

struct SessionClock: Sendable {
    var now: @Sendable () -> Date = { .now }
    var reference: @Sendable () -> Double = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
    var sleep: @Sendable (Date) async throws -> Void = { deadline in
        while deadline > .now {
            try await Task.sleep(for: .seconds(min(86_400, max(0, deadline.timeIntervalSinceNow))))
        }
    }
    static func timestamp(_ time: Date) -> String {
        time.ISO8601Format(.init(timeZone: .current))
    }
}

extension Step {
    static func delay(ms: Double, note: String = "") -> Step? {
        guard ms.isFinite, ms <= 253_402_300_799_000 else { return nil }
        return Step(.wait(max(0, ms / 1000)), note: note)
    }
    static func scheduled(_ text: String, note: String = "") -> Step? {
        var step = Step(.wait(0), note: note)
        if let seconds = Double(text) {
            guard seconds.isFinite, seconds >= 0, seconds <= 253_402_300_799 else { return nil }
            step.reference = seconds
        } else {
            guard let date = try? Date(text, strategy: .iso8601) else { return nil }
            step.checkAt = date
        }
        return step
    }
    func watchRegion() throws -> CGPoint? {
        guard case .tool(let call) = move, call.name == .watch else { return nil }
        let region = try call.region()
        return CGPoint(x: region.midX, y: region.midY)
    }
    var isWatch: Bool {
        if case .tool(let call) = move { return call.name == .watch }
        return false
    }
    var scheduledWait: Bool {
        if case .wait(let seconds) = move { return checkAt != nil || reference != nil || seconds > 10 }
        return false
    }
}

// Only local observations can finish while the runner is elsewhere. They never dispatch commands.
@MainActor final class SessionWork {
    @MainActor final class Check {
        let step: Step
        let deadline: Date
        let began = Marks.now
        var observer: Task<Void, Never>?
        var result: String?
        var target: pid_t?
        init(_ step: Step, until deadline: Date) { self.step = step; self.deadline = deadline }
        deinit { observer?.cancel() }
    }
    var clock = SessionClock()
    private(set) var checks = [String: Check]()
    private var signal: AsyncStream<Void>.Continuation?
    private(set) var quietUntil: Date?

    // Extend the deadline in place, not by creating a timer for every mouse event.
    func moved() -> Bool {
        let first = quietUntil == nil
        quietUntil = clock.now().addingTimeInterval(0.5)
        return first
    }
    func waitForQuiet() async throws {
        while let until = quietUntil, clock.now() < until { try await suspend(until: until) }
        try Task.checkCancellation()
        quietUntil = nil
    }
    func schedule(_ id: String, step: Step, until deadline: Date, observe: (@Sendable () async throws -> String)? = nil) {
        remove(id)
        let check = Check(step, until: deadline)
        checks[id] = check
        guard let observe else { return }
        check.observer = Task { [weak self, weak check] in
            let result: String
            do { result = try await observe() }
            catch { result = "FAILED: " + ((error as? Issue)?.message ?? "Could not observe this region") }
            guard !Task.isCancelled, let check, self?.checks[id] === check else { return }
            check.result = result
            self?.wake()
        }
    }
    func ready(_ id: String) -> Bool {
        guard let check = checks[id] else { return true }
        if let reference = check.step.reference { return reference <= clock.reference() }
        return check.result != nil || (check.observer == nil && check.deadline <= clock.now())
    }
    var next: Date? {
        checks.values.filter { $0.observer == nil }.map { check in
            if let reference = check.step.reference { return clock.now().addingTimeInterval(reference - clock.reference()) }
            return check.deadline
        }.min()
    }
    @discardableResult func remove(_ id: String) -> Check? {
        let check = checks.removeValue(forKey: id)
        check?.observer?.cancel()
        return check
    }
    func cancel() {
        quietUntil = nil
        for check in checks.values { check.observer?.cancel() }
        checks.removeAll()
        wake()
    }
    func wake() { signal?.finish(); signal = nil }
    func suspend(until deadline: Date? = nil) async throws {
        try Task.checkCancellation()
        let (stream, signal) = AsyncStream<Void>.makeStream()
        wake()
        self.signal = signal
        let timer = deadline.map { date in
            Task { [clock] in
                defer { signal.finish() }
                try? await clock.sleep(date)
            }
        }
        defer { timer?.cancel() }
        for await _ in stream {}
        try Task.checkCancellation()
        self.signal = nil
    }
}

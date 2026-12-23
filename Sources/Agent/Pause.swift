import Foundation
import Synchronization

/// The short waits between the parts of a click, a scroll or a look. `Task.sleep` ends 1 to 5 ms after it should; a strict timer ends on time.
package struct Pause: Sendable {
    package var exact = true
    package init(exact: Bool = true) { self.exact = exact }

    private static let queue = DispatchQueue(label: "skynoob.pause", qos: .userInteractive)
    private final class Wait: Sendable {
        private let state = Mutex<(over: Bool, waiter: CheckedContinuation<Void, any Error>?)>((false, nil))
        func begin(_ waiter: CheckedContinuation<Void, any Error>) -> Bool {
            state.withLock { state in
                guard !state.over else { return false }
                state.waiter = waiter
                return true
            }
        }
        func end(throwing error: (any Error)? = nil) {
            let waiter = state.withLock { state in
                defer { state = (true, nil) }
                return state.waiter
            }
            if let error { waiter?.resume(throwing: error) } else { waiter?.resume() }
        }
    }

    package func callAsFunction(_ seconds: Double) async throws {
        try Task.checkCancellation()
        guard seconds > 0 else { return }
        guard exact else { return try await Task.sleep(for: .seconds(seconds)) }
        let wait = Wait(), timer = DispatchSource.makeTimerSource(flags: .strict, queue: Self.queue)
        timer.setEventHandler { wait.end() }
        timer.schedule(deadline: .now() + seconds, leeway: .nanoseconds(0))
        timer.activate()
        defer { timer.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                if !wait.begin(waiter) {
                    if Task.isCancelled { waiter.resume(throwing: CancellationError()) } else { waiter.resume() }
                }
            }
        } onCancel: { wait.end(throwing: CancellationError()) }
    }
}

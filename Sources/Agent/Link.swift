import Foundation
import Synchronization

/// The connections to whatever model is in use, the same for every service. They are kept open between requests; when one has died
/// underneath a request, that request is sent once more on a new one. What the system reports about each connection is kept for measuring.
package final class Link: NSObject, URLSessionTaskDelegate, Sendable {
    package static let shared = Link()
    package struct Tally: Sendable, Equatable {
        /// Requests that went out on a connection that was already open, and on a new one.
        package var reused = 0, fresh = 0
        /// Time spent setting up those new connections, in ms.
        package var setup = 0
        /// Requests sent a second time because the connection had died.
        package var redials = 0
        package var transport = ""
    }
    private let tally = Mutex(Tally())
    private let session = Mutex<URLSession?>(nil)
    package var count: Tally { tally.withLock { $0 } }

    private var pool: URLSession {
        session.withLock { current in
            if let current { return current }
            let made = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            current = made
            return made
        }
    }
    package func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let last = metrics.transactionMetrics.last else { return }
        tally.withLock { tally in
            tally.transport = last.networkProtocolName ?? tally.transport
            if last.isReusedConnection { tally.reused += 1 } else {
                tally.fresh += 1
                if let start = last.connectStartDate, let end = last.secureConnectionEndDate ?? last.connectEndDate { tally.setup += Int(end.timeIntervalSince(start) * 1000) }
            }
        }
    }

    /// Errors that mean the connection itself went away, not that the service refused or the request was wrong.
    static func dropped(_ error: any Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.networkConnectionLost, .cannotConnectToHost, .secureConnectionFailed, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet].contains(code)
    }
    static func temporary(_ status: Int) -> Bool {
        [408, 425, 500, 502, 503, 504, 520, 521, 522, 523, 524].contains(status)
    }
    static func temporary(_ event: [String: Any]) -> Bool {
        if let status = event["code"] as? Int { return temporary(status) }
        let code = (event["code"] ?? event["type"]) as? String ?? ""
        return ["server_error", "internal_error", "service_unavailable", "overloaded_error", "timeout", "request_timeout"].contains(code)
    }
    static func transient(_ error: any Error) -> Bool {
        if let issue = error as? Issue { return issue.transient }
        guard let code = (error as? URLError)?.code else { return false }
        return code == .timedOut || (dropped(error) && code != .secureConnectionFailed)
    }
    static func backoff(_ failures: Int) -> Double { min(60, pow(2, Double(min(6, max(0, failures - 1))))) }
    /// Runs `send`; when the connection died before the service answered, and `redial` is on, runs it once more.
    static func attempt<Value>(redial: Bool, note: @Sendable () -> Void = {}, _ send: () async throws -> Value) async throws -> Value {
        do { return try await send() }
        catch {
            guard redial, !Task.isCancelled, dropped(error) else { throw error }
            note()
            return try await send()
        }
    }
    package func bytes(for request: URLRequest, redial: Bool = true) async throws -> (URLSession.AsyncBytes, URLResponse) {
        let (bytes, response, _) = try await open(request, redial: redial)
        return (bytes, response)
    }

    // Only opening the stream can redial, never a failure after headers or an emitted step.
    func open(_ request: URLRequest, redial: Bool, preparing: Double? = nil,
              beforeSend: () throws -> Void = {}) async throws -> (URLSession.AsyncBytes, URLResponse, ModelAttempt?) {
        let pool = pool
        var start = preparing
        return try await Self.attempt(redial: redial, note: {
            self.tally.withLock { $0.redials += 1 }
            Marks.remark("connection had died, sent again")
        }, {
            try Task.checkCancellation()
            try beforeSend()
            let attempt = start.flatMap { Marks.current?.begin(.gpt, at: $0) }
            attempt?.update { $0.bytes = request.httpBody?.count }
            attempt?.sent()
            do {
                let (bytes, response) = try await withTaskCancellationHandler {
                    try await pool.bytes(for: request, delegate: attempt)
                } onCancel: { attempt?.end(.canceled) }
                attempt?.headers(response)
                return (bytes, response, attempt)
            } catch {
                attempt?.fail(error)
                if start != nil { start = Marks.now }
                throw error
            }
        })
    }
    func catalog(_ request: URLRequest) async -> Data? {
        guard let (data, response) = try? await pool.data(for: request), !Task.isCancelled,
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

// One physical request. The delegate retains only timings and fixed categories, never request or response data.
final class ModelAttempt: NSObject, URLSessionTaskDelegate {
    enum Route: String, Codable, CaseIterable { case gpt, jev, clef, gemini, decision }
    enum Terminal: String, Codable { case completed, deferred, failed, incomplete, canceled, rejected }
    /// Why a picker left a look to the writer. A fixed label, never anything from the request or the screen.
    enum Handover: String, Codable { case think, unsure, noTarget = "no target", notListed = "not listed", again }
    struct Sample: Codable, Sendable {
        let route: Route
        var handed: Handover?
        var prepareMs: Int?, connectMs: Int?, uploadMs: Int?, headersMs: Int?, textMs: Int?, stepMs: Int?, endMs: Int?, cancelMs: Int?
        var decisionMs: Int?, blockedMs: Int?, leadMs: Int?, disagreed: Bool?
        var reused: Bool?, http: Int?, won: Bool?, terminal: Terminal?
        var input: Int?, cached: Int?, written: Int?, output: Int?, cost: Double?
        /// How many bytes the request was: a size, nothing from it.
        var bytes: Int?
        /// When it started, in ms after the request began, and what a decision model answered: fixed labels and scores, never words from the request or the screen.
        var atMs: Int?, chose: String?, sure: Double?, last: Double?, next: String?, nextSure: Double?
        /// The weakest answer a decision model's step rested on, taken or not, and whether the writer's first command was that same step.
        var low: Double?, agreed: Bool?
        /// How sure it was that its step could be put right afterwards.
        var undo: Double?
        /// On a handover, which of its answers was missing or too weak: the name of the question, never what was asked or answered.
        var weak: String?
        /// A sure step from the list of controls was left to the picture, because its app named something else at the control's point.
        var covered: Bool?
        /// The speed tier the service says it answered at.
        var tier: String?
        static var times: [(String, KeyPath<Self, Int?>)] {
            [("prepare", \.prepareMs), ("connect", \.connectMs), ("upload", \.uploadMs), ("headers", \.headersMs), ("first text", \.textMs),
             ("first command", \.stepMs), ("decision", \.decisionMs), ("writer blocked", \.blockedMs), ("writer lead before late pick", \.leadMs),
             ("canceled", \.cancelMs), ("end", \.endMs)]
        }
    }
    private let start: Double
    private let state: Mutex<Sample>
    init(_ route: Route, start: Double) {
        self.start = start
        state = Mutex(Sample(route: route))
    }
    var sample: Sample { state.withLock { $0 } }
    func sample(since origin: Double) -> Sample {
        var sample = sample
        sample.atMs = Marks.ms(start - origin)
        return sample
    }
    func update(_ body: (inout Sample) -> Void) { state.withLock { body(&$0) } }
    func sent() { update { $0.prepareMs = Marks.ms(Marks.now - start) } }
    // Text, headers, first step and end are offsets from send, not additive phases.
    func mark(_ field: WritableKeyPath<Sample, Int?>) {
        update { sample in
            if sample[keyPath: field] == nil { sample[keyPath: field] = max(0, Marks.ms(Marks.now - start) - (sample.prepareMs ?? 0)) }
        }
    }
    func headers(_ response: URLResponse) {
        mark(\.headersMs)
        update { $0.http = (response as? HTTPURLResponse)?.statusCode }
    }
    func end(_ status: Terminal) {
        update { sample in
            guard sample.terminal == nil else { return }
            sample.terminal = status
            sample.endMs = max(0, Marks.ms(Marks.now - start) - (sample.prepareMs ?? 0))
            if status == .canceled { sample.cancelMs = sample.endMs }
        }
    }
    func fail(_ error: any Error) {
        end(Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled ? .canceled : .failed)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        // Implementing the per-task callback intercepts the shared connection tally.
        (session.delegate as? Link)?.urlSession(session, task: task, didFinishCollecting: metrics)
        guard let transaction = metrics.transactionMetrics.last else { return }
        func ms(_ from: Date?, _ to: Date?) -> Int? {
            guard let from, let to, to >= from else { return nil }
            return Marks.ms(to.timeIntervalSince(from))
        }
        update {
            $0.reused = transaction.isReusedConnection
            $0.connectMs = ms(transaction.connectStartDate, transaction.connectEndDate)
            $0.uploadMs = ms(transaction.requestStartDate, transaction.requestEndDate)
            if $0.headersMs == nil { $0.headersMs = ms(transaction.fetchStartDate, transaction.responseStartDate) }
        }
    }
}

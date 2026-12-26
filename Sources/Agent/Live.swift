import Foundation
import Synchronization

/// What a live session reports back, reduced to what the loop needs.
enum LiveEvent: Sendable {
    case ready
    case text(String)
    case call(id: String, lines: String)
    case done(input: Int, output: Int)
    case refused(String)
    case closed(String)
}

/// Events from a connection, handed to whichever look is waiting. Giving up on a wait leaves the rest of the events where they are.
final class Mailbox<Event: Sendable>: Sendable {
    private struct State { var events = [Event](), waiter: CheckedContinuation<Event?, Never>? }
    private let state = Mutex(State())
    func push(_ event: Event) {
        let waiter: CheckedContinuation<Event?, Never>? = state.withLock { state in
            guard let waiter = state.waiter else { state.events.append(event); return nil }
            state.waiter = nil
            return waiter
        }
        waiter?.resume(returning: event)
    }
    /// The next event, or nil when the look that waits for it was cancelled.
    func next() async -> Event? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Event?, Never>) in
                let now: Event?? = state.withLock { state in
                    if !state.events.isEmpty { return .some(state.events.removeFirst()) }
                    if Task.isCancelled { return .some(nil) }
                    state.waiter = continuation
                    return nil
                }
                if let now { continuation.resume(returning: now) }
            }
        } onCancel: {
            let waiter: CheckedContinuation<Event?, Never>? = state.withLock { state in
                let waiter = state.waiter
                state.waiter = nil
                return waiter
            }
            waiter?.resume(returning: nil)
        }
    }
}

typealias LiveMailbox = Mailbox<LiveEvent>
/// Dollars the service says a session has cost so far, written from the connection and read from anywhere.
final class LiveCost: Sendable { let dollars = Mutex(0.0) }

/// One connection to a realtime model, kept open for a request: the instructions go up once, each look after that is a picture and a few
/// words, and the commands come back as text or as one function call. An experiment of 22 December 2026, used by the race alone.
actor LiveSession {
    /// How the model can answer: some write text, some can only speak and call a function.
    enum Mode: Sendable { case text, tool }
    static let address = URL(string: "wss://openrouter.ai/api/alpha/realtime")!

    private let socket: URLSessionWebSocketTask
    private let session: URLSession
    private let mode: Mode
    /// Pictures go up as frames of a video instead of inside a message.
    private let frames: Bool
    /// Turns are ended by this app alone. With video frames that left the model waiting for a turn to end, so frames go without it.
    private let manual: Bool
    /// `SKYNOOB_LIVE_TRACE=1` prints what the session sends and gets, with times, and never the key.
    private static let trace = ProcessInfo.processInfo.environment["SKYNOOB_LIVE_TRACE"] != nil
    private let box = LiveMailbox()
    private let spent = LiveCost()
    private let instructions: String
    private var reader: Task<Void, Never>?
    private var opening: Task<Void, any Error>?
    private var ready = false, answering = false, spoiled = false, held = false
    private var pending: String?
    private var began = 0.0
    private(set) var connectMs: Int?
    private(set) var input = 0, output = 0, responses = 0

    init(model: String, key: String, instructions: String, mode: Mode, frames: Bool = false, manual: Bool = true) {
        self.frames = frames; self.manual = manual
        var request = URLRequest(url: Self.address.appending(queryItems: [URLQueryItem(name: "model", value: model)]))
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        session = URLSession(configuration: config)
        socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 16 << 20
        self.mode = mode; self.instructions = instructions
    }

    private func send(_ event: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: event)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }

    /// Connects and configures the session. Safe to call more than once; later calls wait for the first.
    func open() async throws {
        if opening == nil { opening = Task { try await self.connect() } }
        try await opening?.value
    }

    private func connect() async throws {
        began = Marks.now
        socket.resume()
        reader = Task.detached { [socket, box, began, spent] in
            while !Task.isCancelled {
                do {
                    guard case .string(let text) = try await socket.receive(),
                          let event = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                          let type = event["type"] as? String else { continue }
                    if Self.trace, !type.hasSuffix(".delta") || type.contains("function_call") {
                        let detail = type.hasPrefix("response.function_call_arguments.d") || type == "error" || type == "response.done" || type.hasPrefix("openrouter.session")
                        print("    live +\(Marks.ms(Marks.now - began)) \(type)" + (detail ? " " + String(text.prefix(700)) : "")); fflush(stdout)
                    }
                    switch type {
                    case "openrouter.session.cost": spent.dollars.withLock { $0 = max($0, (event["cost_dollars"] as? NSNumber)?.doubleValue ?? 0) }
                    case "session.updated": box.push(.ready)
                    case "response.output_text.delta", "response.text.delta": box.push(.text(event["delta"] as? String ?? ""))
                    case "response.function_call_arguments.done":
                        let arguments = (event["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                        box.push(.call(id: event["call_id"] as? String ?? "", lines: arguments?["lines"] as? String ?? ""))
                    case "response.done":
                        let usage = (event["response"] as? [String: Any])?["usage"] as? [String: Any]
                        box.push(.done(input: usage?["input_tokens"] as? Int ?? 0, output: usage?["output_tokens"] as? Int ?? 0))
                    case "error":
                        let error = event["error"] as? [String: Any]
                        let said = [error?["code"] as? String, error?["message"] as? String].compactMap { $0 }.joined(separator: ": ")
                        box.push(.refused(String(said.prefix(200))))
                    default: break
                    }
                } catch {
                    box.push(.closed(Task.isCancelled ? "closed" : String(error.localizedDescription.prefix(120))))
                    return
                }
            }
        }
        var settings: [String: Any] = [
            "type": "realtime", "instructions": instructions,
            "output_modalities": [mode == .text ? "text" : "audio"]
        ]
        if manual { settings["audio"] = ["input": ["format": ["type": "audio/pcm", "rate": 24_000], "turn_detection": NSNull()]] }
        if mode == .tool {
            settings["tools"] = [[
                "type": "function", "name": "act",
                "description": "Carries out commands on the user's Mac. This is the only way to act or to answer.",
                "parameters": ["type": "object", "properties": ["lines": ["type": "string", "description": "The commands, one per line"]],
                               "required": ["lines"]]
            ]]
            settings["tool_choice"] = "auto"
        }
        try await send(["type": "session.update", "session": settings])
        while !ready {
            switch await box.next() {
            case .ready?: ready = true; connectMs = Marks.ms(Marks.now - began)
            case .refused(let why)? where why.hasPrefix("session_option_ignored"): continue
            case .refused(let why)?, .closed(let why)?: spoiled = true; throw Issue("Live session refused: \(why)")
            case nil: throw CancellationError()
            default: continue
            }
        }
    }

    nonisolated var cost: Double { spent.dollars.withLock { $0 } }

    /// One look at a time on a session: a second waits for the first to end.
    func acquire() async throws {
        while held { try await Task.sleep(for: .milliseconds(4)) }
        held = true
    }
    func release() { held = false }

    /// One look: the picture and the words go up. The reply is then read with `piece`.
    func begin(picture: Data, words: String) async throws {
        try await open()
        guard !spoiled else { throw Issue("Live session ended") }
        // A reply that was given up on is let finish first, so its events are not taken for this one's.
        while answering {
            switch await box.next() {
            case .done?: answering = false
            case .call(let id, _)?: pending = id
            case .closed(let why)?: spoiled = true; throw Issue("Live session ended: \(why)")
            case nil: throw CancellationError()
            default: continue
            }
        }
        let text: [String: Any] = ["type": "input_text", "text": words]
        if Self.trace { print("    live +\(Marks.ms(Marks.now - began)) look \(responses + 1): \(picture.count * 4 / 3 / 1000) KB, pending \(pending != nil)\n\(words.suffix(500))"); fflush(stdout) }
        if frames {
            try await send(["type": "input_video_buffer.append", "video": picture.base64EncodedString()])
        } else {
            let image: [String: Any] = ["type": "input_image", "image_url": "data:image/jpeg;base64," + picture.base64EncodedString()]
            try await send(["type": "conversation.item.create", "item": ["type": "message", "role": "user", "content": [image, text]]])
        }
        if let call = pending {
            // A model that answers by function call carries on by itself once the call is answered.
            pending = nil
            let output = frames ? words : "Sent. The message before this has the new picture and what happened."
            try await send(["type": "conversation.item.create", "item": ["type": "function_call_output", "call_id": call, "output": output]])
        } else {
            if frames { try await send(["type": "conversation.item.create", "item": ["type": "message", "role": "user", "content": [text]]]) }
            try await send(["type": "response.create"])
        }
        if Self.trace { print("    live +\(Marks.ms(Marks.now - began)) sent"); fflush(stdout) }
        answering = true; responses += 1
    }

    /// The next piece of the reply, or nil once it is complete.
    func piece() async throws -> String? {
        while answering {
            switch await box.next() {
            case .text(let piece)?: return piece
            case .call(let id, let lines)?:
                pending = id
                return lines + "\n"
            case .done(let used, let wrote)?:
                answering = false; input += used; output += wrote
            case .refused(let why)? where why.hasPrefix("session_option_ignored"): continue
            case .refused(let why)?: throw Issue("Live model refused: \(why)")
            case .closed(let why)?: spoiled = true; throw Issue("Live session ended: \(why)")
            case .ready?: continue
            case nil: throw CancellationError()
            }
        }
        return nil
    }

    func close() {
        reader?.cancel()
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}

/// A realtime model in a live session, as one more model the loop can ask. Each request gets a session of its own, and the next one is
/// connected while the current one works, the way the other connections are kept open between requests.
package final class LiveBrain: Brain, Sendable {
    package struct Preset: Sendable {
        let model: String, mode: LiveSession.Mode, coordinates: Briefing.Coordinates
        var frames = false, manual = true
    }
    package static func preset(_ name: String) -> Preset? {
        guard var preset = model(name) else { return nil }
        preset.frames = name.contains("frames")
        preset.manual = name.contains("manual") || !preset.frames
        return preset
    }
    private static func model(_ name: String) -> Preset? {
        if name.contains("gemini1") { return Preset(model: "google/gemini-live-1", mode: .tool, coordinates: .thousand) }
        if name.contains("gemini") { return Preset(model: "google/gemini-3.8-live", mode: .tool, coordinates: .thousand) }
        if name.contains("gpt") { return Preset(model: "openai/gpt-realtime-2.1", mode: .text, coordinates: .pixels) }
        return nil
    }
    static let preface = """
    You are connected live and cannot write. Every reply is exactly one call to the function `act`. Its `lines` argument is the reply \
    described below, one command per line. Never speak aloud and never answer any other way.


    """
    private struct State {
        var task = "", current: LiveSession?, spare: LiveSession?, closed = 0.0, input = 0, output = 0, looks = 0, silences = 0, connects = [Int]()
        /// By the service's own count, which arrives a moment after each reply.
        var spent: Double { closed + (current?.cost ?? 0) + (spare?.cost ?? 0) }
    }
    private let state = Mutex(State())
    static let patience = 8.0
    private let key: String, preset: Preset, tuning: Tuning, cap: Double
    private let before: (@Sendable () throws -> Void)?

    package init(_ preset: Preset, key: String, tuning: Tuning = Tuning(), cap: Double = 0.5, before: (@Sendable () throws -> Void)? = nil) {
        self.preset = preset; self.key = key; self.tuning = tuning; self.cap = cap; self.before = before
    }
    private var instructions: String {
        let tuning = tuning
        return (preset.mode == .tool ? Self.preface : "") + Briefing.instructions(
            preset.coordinates, seek: tuning.seek, read: tuning.read, nowait: tuning.nowait, credit: tuning.credit, typing: tuning.typing, once: tuning.once,
            whole: tuning.whole, during: tuning.during, facts: tuning.facts, ordered: tuning.ordered, stuck: tuning.stuck, batch: tuning.batch)
    }
    private func make() -> LiveSession {
        let session = LiveSession(model: preset.model, key: key, instructions: instructions, mode: preset.mode, frames: preset.frames, manual: preset.manual)
        Task { try? await session.open() }
        return session
    }
    package func warm() async { state.withLock { if $0.spare == nil { $0.spare = make() } } }
    /// Waits until the session for the next request is connected, as one kept open between requests would be.
    package func ready() async {
        await warm()
        try? await state.withLock { $0.spare }?.open()
    }
    /// Tokens used, an upper estimate of what they cost, and how long each connection took to be ready.
    package var tally: String {
        state.withLock { "\($0.looks) looks, \($0.silences) unanswered · cost $\(String(format: "%.4f", $0.spent)) · connect ms \($0.connects)" }
    }
    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let steps = Mutex<[Step]>([])
        try await stream(turn, shot: shot) { step in steps.withLock { $0.append(step) } }
        return steps.withLock { $0 }
    }
    package func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        guard state.withLock({ $0.spent }) < cap else { throw Issue("The live test reached its spending cap") }
        try before?()
        let id = turn.source?.task.id ?? turn.request
        let (session, old): (LiveSession, LiveSession?) = state.withLock { state in
            if state.task == id, let current = state.current { return (current, nil) }
            let old = state.current, next = state.spare ?? make()
            state.task = id; state.current = next; state.spare = make()
            return (next, old)
        }
        if let old {
            let ms = await old.connectMs
            state.withLock { if let ms { $0.connects.append(ms) }; $0.closed += old.cost }
            await old.close()
        }
        let began = Marks.now
        let attempt = Marks.current?.begin(.gpt, at: began)
        attempt?.update { $0.bytes = shot.jpeg.count * 4 / 3 }
        attempt?.sent()
        try await session.acquire()
        let before = await (session.input, session.output)
        let preset = preset, tuning = tuning
        let work = Task {
            var reader = CommandReader(frame: Briefing.frame(shot, preset.coordinates), sent: began, preview: tuning.cursor ? turn.preview : nil,
                                       liveTyping: tuning.typing && turn.liveTyping, credit: tuning.credit, liveLabels: turn.liveLabels, each: each)
            try await Marks.$attempt.withValue(attempt) {
                try await session.begin(picture: shot.jpeg, words: Briefing.request(turn, shot: shot, preset.coordinates))
                while let piece = try await session.piece() {
                    await reader.add(piece)
                    if reader.adrift { throw Issue("The live model’s reply ran into nothing") }
                }
                try await reader.finish()
            }
        }
        // A session that says nothing is given up on, so the next look starts on a fresh one.
        let silent = Mutex(false)
        let watch = Task {
            try await Task.sleep(for: .seconds(Self.patience))
            silent.withLock { $0 = true }
            work.cancel()
        }
        defer { watch.cancel() }
        do {
            try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            attempt?.end(.completed)
        } catch {
            let quiet = silent.withLock { $0 }
            let problem: any Error = quiet ? Issue("The live model did not answer in \(Int(Self.patience)) seconds") : error
            attempt?.fail(problem)
            await session.release()
            if quiet {
                state.withLock { if $0.current === session { $0.current = nil; $0.closed += session.cost; $0.silences += 1 } }
                await session.close()
            }
            throw problem
        }
        await session.release()
        let after = await (session.input, session.output)
        state.withLock { state in
            let used = after.0 - before.0, wrote = after.1 - before.1
            state.input += used; state.output += wrote; state.looks += 1
        }
    }
    package func close() async {
        // The last cost report follows the reply by a moment.
        try? await Task.sleep(for: .milliseconds(400))
        let (current, spare) = state.withLock { state in
            defer { state.current = nil; state.spare = nil }
            return (state.current, state.spare)
        }
        for session in [current, spare].compactMap({ $0 }) {
            let ms = await session.connectMs
            state.withLock { if let ms { $0.connects.append(ms) }; $0.closed += session.cost }
            await session.close()
        }
    }
}

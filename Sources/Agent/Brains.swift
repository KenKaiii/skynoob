import Foundation
import Synchronization

/// GPT through the user's ChatGPT sign-in: sees the screenshot, returns the next actions.
package struct GPTBrain: Brain {
    package static let model = "gpt-6.1-terra"

    static let instructions = Briefing.instructions(.pixels)
    private let tuning: Tuning
    private let profile: ModelContext
    private let light = LightPicture()
    private var beforeSend: (@Sendable (ChatGPTLogin.Token, Data) throws -> Void)?
    private var instructions: String {
        Briefing.instructions(.pixels, seek: tuning.seek, read: tuning.read, nowait: tuning.nowait, credit: tuning.credit, typing: tuning.typing, once: tuning.once,
                              whole: tuning.whole, during: tuning.during, facts: tuning.facts, ordered: tuning.ordered, stuck: tuning.stuck, batch: tuning.batch)
    }
    package var contextPlan: ContextPlan? { ContextPlan(profile, instructions: instructions.utf8.count) }
    package init(_ tuning: Tuning = Tuning()) {
        self.tuning = tuning
        profile = ChatGPTLogin.current.map { ModelContext.profile($0.base, model: tuning.writer) } ?? ModelContext()
    }
    init(_ tuning: Tuning, profile: ModelContext, beforeSend: @escaping @Sendable (ChatGPTLogin.Token, Data) throws -> Void) {
        self.tuning = tuning; self.profile = profile; self.beforeSend = beforeSend
    }

    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let steps = Mutex<[Step]>([])
        try await stream(turn, shot: shot) { step in steps.withLock { $0.append(step) } }
        return steps.withLock { $0 }
    }

    package func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        let began = Marks.now
        try await light.ask(tuning.webp ? shot.light : nil, each: each) { webp, each in
            try await FastTier.shared.ask(tuning.tier) { tier in try await ask(turn, shot: shot, webp: webp, tier: tier, began: began, each: each) }
        }
    }

    private func ask(_ turn: Turn, shot: Shot, webp: Data?, tier: String, began: Double, each: @escaping @Sendable (Step) async -> Void) async throws {
        var tuning = tuning
        tuning.tier = tier
        let payload = try Self.payload(turn, shot: shot, webp: webp, tuning: tuning, instructions: instructions)
        let token = try await ChatGPTLogin.token()
        Marks.note("GPT prepare", since: began, phase: .gptPrepare)
        // A rejected login gets one renewal before giving up.
        if try await send(payload, token: token, preparing: began, shot: shot, turn: turn, each: each) { return }
        let retry = Marks.now
        let renewed = try await ChatGPTLogin.token(refreshing: true)
        guard try await send(payload, token: renewed, preparing: retry, shot: shot, turn: turn, each: each) else {
            throw ChatGPTLogin.ended
        }
    }

    static func payload(_ turn: Turn, shot: Shot, webp: Data? = nil, tuning: Tuning, instructions: String) throws -> Data {
        let prompt = Briefing.request(turn, shot: shot, .pixels)
        let words: [String: Any] = ["type": "input_text", "text": prompt]
        let address = webp.map { "data:image/webp;base64," + $0.base64EncodedString() } ?? "data:image/jpeg;base64," + shot.jpeg.base64EncodedString()
        let picture: [String: Any] = ["type": "input_image", "detail": "auto", "image_url": address]
        // Picture first: the service reuses the start of a request it has just read, and the words are the only part that changes between questions.
        let input: [[String: Any]] = [["role": "user", "content": tuning.first ? [picture, words] : [words, picture]]]
        let effort = turn.speaking ? tuning.early : tuning.effort
        var body: [String: Any] = [
            "model": tuning.writer, "store": false, "stream": true, "input": input, "instructions": instructions,
            "reasoning": ["effort": effort], "text": ["verbosity": "low"], "prompt_cache_key": "skynoob"
        ]
        if !tuning.tier.isEmpty { body["service_tier"] = tuning.tier }
        return try JSONSerialization.data(withJSONObject: body)
    }

    // False when the sign-in was rejected.
    private func send(_ payload: Data, token: ChatGPTLogin.Token, preparing: Double, shot: Shot, turn: Turn, each: @escaping @Sendable (Step) async -> Void) async throws -> Bool {
        var request = URLRequest(url: token.base.appendingPathComponent("responses"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + token.access, forHTTPHeaderField: "Authorization")
        request.setValue(ChatGPTLogin.agent, forHTTPHeaderField: "User-Agent")
        let sent = Marks.now
        let (bytes, response, attempt) = try await Link.shared.open(request, redial: tuning.redial, preparing: preparing) {
            try beforeSend?(token, payload)
        }
        Marks.note("upload and wait for server", since: sent)
        do {
            return try await withTaskCancellationHandler {
                try await Marks.$attempt.withValue(attempt) {
                    try await receive(bytes.lines, status: (response as? HTTPURLResponse)?.statusCode, sent: sent, shot: shot, turn: turn,
                                      leave: { bytes.task.cancel() }, each: each)
                }
            } onCancel: { attempt?.end(.canceled) }
        } catch {
            attempt?.fail(error)
            throw error
        }
    }

    func receive<Lines: AsyncSequence<String, any Error>>(_ lines: Lines, status: Int?, sent: Double, shot: Shot, turn: Turn,
                                                          leave: () -> Void = {}, each: @escaping @Sendable (Step) async -> Void) async throws -> Bool {
        let attempt = Marks.attempt
        switch status {
        case 200: break
        case 401: attempt?.end(.rejected); return false
        // A temporary failure is asked again at once, so its body is not waited for.
        case let code? where Link.temporary(code): throw Self.refusal(Fault(), status: code)
        case let code?:
            var detail = ""
            for try await line in lines { detail += line; if detail.utf8.count > 2_048 { break } }
            if [400, 413, 422].contains(code), let overflow = ContextOverflow.parse(detail) { throw overflow }
            if Fault(detail).tier { throw FastTier.Refused() }
            throw Self.refusal(Fault(detail), status: code)
        default: throw Issue("No connection to ChatGPT", transient: true, advice: "Check your internet.")
        }
        var reader = CommandReader(frame: shot, sent: sent, preview: tuning.cursor ? turn.preview : nil,
                                   liveTyping: tuning.typing && turn.liveTyping, credit: tuning.credit, liveLabels: turn.liveLabels, each: each)
        for try await line in lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:"),
                  let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any],
                  let type = event["type"] as? String else { continue }
            if type == "response.output_text.delta" {
                await reader.add(event["delta"] as? String ?? "")
                guard reader.adrift else { continue }
                // Left unread, the rest would go on arriving.
                leave()
                attempt?.end(.incomplete)
                guard try await reader.stop() else { throw Self.cutOff(transient: true) }
                return true
            }
            else if type == "error" || type == "response.failed" {
                if let use = (event["response"] as? [String: Any])?["usage"] as? [String: Any] { profile.record(use, for: turn) }
                if let overflow = ContextOverflow.parse(line) { throw overflow }
                let response = event["response"] as? [String: Any] ?? event
                let info = response["error"] as? [String: Any] ?? response
                throw Self.refusal(Fault(info), status: nil, transient: Link.temporary(info))
            }
            else if ["response.completed", "response.done", "response.incomplete"].contains(type) {
                let response = event["response"] as? [String: Any]
                attempt?.update { $0.tier = response?["service_tier"] as? String }
                if let use = response?["usage"] as? [String: Any] { profile.record(use, for: turn) }
                guard type != "response.incomplete", (response?["status"] as? String ?? "completed") == "completed" else {
                    attempt?.end(.incomplete)
                    throw Self.cutOff(transient: false)
                }
                // Delivering done can synchronously cancel this task; the service already completed.
                attempt?.end(.completed)
                try await reader.finish()
                return true
            }
        }
        try Task.checkCancellation()
        // Never flush a truncated command or treat a missing terminal event as success.
        attempt?.end(.incomplete)
        throw Self.cutOff(transient: true)
    }
    static func cutOff(transient: Bool) -> Issue { Issue("ChatGPT’s reply was cut off", transient: transient, advice: "Try again.") }

    /// The title of a refusal that names nothing the owner can change: the request itself was turned down.
    static let turnedDown = "ChatGPT couldn’t do that"

    /// What ChatGPT's refusal means for the owner and where to put it right. The names are the ones its plan route gives an app that is using a sign-in.
    static func refusal(_ fault: Fault, status: Int?, transient: Bool = false) -> Issue {
        let usage = Fix.open("Manage usage", Doors.chatGPTUsage)
        func named(_ part: String) -> Bool { fault.code.contains(part) }
        let down = Issue("ChatGPT is down right now", transient: true, advice: "Try again in a moment.")
        if named("usage_unavailable") { return down }
        if named("usage_limit") || (status == 429 && !named("rate_limit")) {
            return Issue("ChatGPT limit reached", advice: "Raise your limit to keep going.", fix: usage)
        }
        if status == 429 { return Issue("ChatGPT is busy", advice: "Wait a moment and try again.") }
        if named("invalid_user") { return Issue(ChatGPTLogin.expired, fix: .models) }
        if named("not_eligible") || status == 403 {
            return Issue("ChatGPT plan use is off", advice: "Turn it on for this app.", fix: usage)
        }
        if named("model_not_found") || status == 404 {
            return Issue("\(Self.model) isn’t in your ChatGPT plan", advice: "Pick another model.", fix: .models)
        }
        if named("unsupported_capability") { return Issue("Your ChatGPT plan can’t do that", advice: "Pick another model.", fix: .models) }
        if transient || status.map(Link.temporary) == true { return down }
        return Issue(turnedDown, advice: fault.said.isEmpty ? "Try again." : "It said: “\(fault.said)”.")
    }

    /// Opens the connection ahead of the first request, so that request does not pay for setting it up.
    package func warm() async {
        await ChatGPTLogin.renewAhead()
        guard let token = ChatGPTLogin.current else { return }
        var request = URLRequest(url: token.base.appendingPathComponent("models"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.setValue("Bearer " + token.access, forHTTPHeaderField: "Authorization")
        request.setValue(ChatGPTLogin.agent, forHTTPHeaderField: "User-Agent")
        profile.load(await Link.shared.catalog(request), model: tuning.writer)
    }
}

/// Dev check: replays one fixed reply, with positions in screen points, so input delivery can be tested without a model.
package struct ReplayBrain: Brain {
    private let reply: String
    package init(_ reply: String) { self.reply = reply }
    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        guard turn.done.isEmpty else { return [Step(.done(""))] }
        return try Reply.steps(reply, shot: Shot(jpeg: Data(), width: Int(shot.bounds.width), height: Int(shot.bounds.height), bounds: shot.bounds))
    }
}

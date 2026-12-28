import AppKit
import CryptoKit
import ImageIO
import Synchronization

/// A model the owner brought: any service or local server that speaks the common chat format (OpenRouter, Gemini, Anthropic, OpenAI,
/// Ollama, LM Studio, llama.cpp and others all do). Nothing here is specific to one of them.
package struct ModelChoice: Codable, Sendable, Equatable {
    package var name: String
    /// The service's base address, such as https://openrouter.ai/api/v1 or http://localhost:11434/v1.
    package var address: String
    package var model: String
    package var coordinates: Briefing.Coordinates
    /// Longest picture side this model reads well; nil uses the app's setting.
    package var side: Int?
    /// A JSON object merged into every request, for settings only that service knows.
    package var extra: String?
    /// True once a self-test has seen this service reuse a picture it had just read because the picture carried a cache marker.
    /// Learned by trying (`Calibration.reuses`), never assumed from the service's name; nil sends no marker.
    package var marks: Bool?
    package init(name: String, address: String, model: String, coordinates: Briefing.Coordinates = .pixels, side: Int? = nil, extra: String? = nil, marks: Bool? = nil) {
        self.name = name; self.address = address; self.model = model; self.coordinates = coordinates; self.side = side; self.extra = extra; self.marks = marks
    }
    package init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        name = try box.decode(String.self, forKey: .name)
        address = try box.decode(String.self, forKey: .address)
        model = try box.decode(String.self, forKey: .model)
        coordinates = try box.decodeIfPresent(Briefing.Coordinates.self, forKey: .coordinates) ?? .pixels
        side = try box.decodeIfPresent(Int.self, forKey: .side)
        extra = try box.decodeIfPresent(String.self, forKey: .extra)
        marks = try box.decodeIfPresent(Bool.self, forKey: .marks)
    }
    var base: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        return url
    }
    package var host: String { base?.host ?? "" }
    /// A model on this Mac needs no key and sends nothing off the machine.
    package var local: Bool { ["localhost", "127.0.0.1", "::1"].contains(host) }
    /// Charged to the owner's OpenRouter credit.
    package var throughOpenRouter: Bool { let host = host.lowercased(); return host == "openrouter.ai" || host.hasSuffix(".openrouter.ai") }
}

/// The owner's own list of models, and one Keychain key per service address.
package enum ModelStore {
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Skynoob/models.json")
    }
    package static func load() -> [ModelChoice] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([ModelChoice].self, from: $0) } ?? []
    }
    @discardableResult package static func save(_ models: [ModelChoice]) -> Bool { save(models, to: file) }
    static func save(_ models: [ModelChoice], to file: URL) -> Bool {
        let encoder = JSONEncoder(), folder = file.deletingLastPathComponent()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(models) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A list that can't be read is put aside, never written over.
        if FileManager.default.fileExists(atPath: file.path),
           (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode([ModelChoice].self, from: $0) }) == nil,
           (try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("models-unreadable-\(UUID().uuidString.prefix(8)).json"))) == nil { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }
    static func account(for choice: ModelChoice) -> String? {
        guard let base = choice.base, var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.port == (parts.scheme == "https" ? 443 : 80) { parts.port = nil }
        if parts.percentEncodedPath.hasSuffix("/"), !parts.percentEncodedPath.hasSuffix("//") { parts.percentEncodedPath.removeLast() }
        guard let endpoint = parts.string else { return nil }
        if endpoint == "https://openrouter.ai/api/v1" { return "openrouter" }
        // A host-only key cannot be attributed to a particular service. Keep paths and queries out of Keychain labels.
        let digest = SHA256.hash(data: Data(endpoint.utf8))
        return "key:" + Data(digest).base64EncodedString()
    }
    /// Where credit is added, for the one service whose page is known; any other is left to the owner.
    static func topUp(_ choice: ModelChoice) -> Fix? {
        account(for: choice) == "openrouter" ? .open("Add credits", Doors.openRouterCredits) : nil
    }
    package static func key(for choice: ModelChoice) -> String? {
        guard let account = account(for: choice) else { return nil }
        return account == "openrouter" ? OpenRouterKey.load() : Keychain.read(account)
    }
    package static func saveKey(_ key: String, for choice: ModelChoice) -> Bool {
        guard !key.isEmpty, let account = account(for: choice) else { return false }
        return account == "openrouter" ? OpenRouterKey.save(key) : Keychain.save(key, account: account)
    }
    @MainActor package static func add(_ choice: ModelChoice, suppliedKey: String = "", width: Int, height: Int,
                                       storeKey: (String, ModelChoice) -> Bool = saveKey) async throws -> (test: Calibration.Outcome, reuse: String) {
        var choice = choice
        let supplied = suppliedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = supplied.isEmpty ? key(for: choice) : supplied
        let test = await Calibration.run(choice, key: candidate, width: width, height: height)
        guard let way = test.coordinates else { throw test.issue ?? Issue(test.note) }
        choice.coordinates = way
        let reuse = await Calibration.reuses(choice, key: candidate, width: width, height: height)
        choice.marks = reuse.works ? true : nil
        try Task.checkCancellation()
        if !supplied.isEmpty, !storeKey(supplied, choice) { throw Issue("That key could not be saved.") }
        guard save(load().filter { $0.name != choice.name } + [choice]) else { throw Issue("The model list could not be saved.") }
        return (test, reuse.note)
    }
}

package struct ChatBrain: Brain {
    typealias Open = @Sendable (URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, any Error>)
    private let profile: ModelContext
    package var contextPlan: ContextPlan? {
        let extra = choice.extra.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let output = ModelContext.Limits.count(extra?["max_completion_tokens"] ?? extra?["max_tokens"]) ?? 0
        return ContextPlan(profile, instructions: instructions.utf8.count, output: output)
    }
    private let choice: ModelChoice
    private let base: URL
    private let key: String?
    private let open: Open
    private let tuning: Tuning
    /// What a service has turned down: 1 the thinking setting, 2 every optional extra. It is not sent those again.
    private static let spared = Mutex<[String: Int]>([:])

    package init?(_ choice: ModelChoice, key: String?, tuning: Tuning = Tuning()) { self.init(choice, key: key, tuning: tuning, open: Self.network(redial: tuning.redial)) }
    init?(_ choice: ModelChoice, key: String?, tuning: Tuning = Tuning(), open: @escaping Open) {
        guard let base = choice.base, !choice.model.isEmpty else { return nil }
        profile = ModelContext.profile(base, model: choice.model)
        self.choice = choice; self.base = base; self.key = key; self.open = open; self.tuning = tuning
    }

    static func network(redial: Bool) -> Open { { request in
        let (bytes, response) = try await Link.shared.bytes(for: request, redial: redial)
        let lines = AsyncThrowingStream<String, any Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, lines)
    } }

    private func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        if let key, !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        return request
    }
    package func warm() async {
        var request = request("models")
        request.timeoutInterval = 6
        profile.load(await Link.shared.catalog(request), model: choice.model)
    }
    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let steps = Mutex<[Step]>([])
        try await stream(turn, shot: shot) { step in steps.withLock { $0.append(step) } }
        return steps.withLock { $0 }
    }
    private var instructions: String {
        Briefing.instructions(choice.coordinates, seek: tuning.seek, read: tuning.read, nowait: tuning.nowait, credit: tuning.credit, typing: tuning.typing, once: tuning.once,
                              whole: tuning.whole, during: tuning.during, facts: tuning.facts, ordered: tuning.ordered, stuck: tuning.stuck, batch: tuning.batch)
    }
    /// The request in the common chat format. `plain` leaves out everything a strict service might not know, `thinks` only how much to think.
    func body(_ turn: Turn, shot: Shot, plain: Bool, thinks: Bool = true) -> [String: Any] {
        let words: [String: Any] = ["type": "text", "text": Briefing.request(turn, shot: shot, choice.coordinates)]
        var picture: [String: Any] = ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + shot.jpeg.base64EncodedString()]]
        let system: [String: Any] = ["role": "system", "content": instructions]
        if tuning.first, choice.marks == true, !plain {
            if turn.done.isEmpty { picture["cache_control"] = ["type": "ephemeral"] }
        }
        // Picture first: a service that reuses the start of a request it has just read then only has the words left to read.
        var body: [String: Any] = [
            "model": choice.model, "stream": true,
            "messages": [
                system,
                ["role": "user", "content": tuning.first ? [picture, words] : [words, picture]]
            ]
        ]
        if !plain { body["stream_options"] = ["include_usage": true] }
        // Every model thinks as little as the default one does, whichever way it is reached.
        let effort = turn.speaking ? tuning.early : tuning.effort
        if thinks, !plain, !["", "default"].contains(effort) { body["reasoning_effort"] = effort }
        if let extra = choice.extra, let more = try? JSONSerialization.jsonObject(with: Data(extra.utf8)) as? [String: Any] {
            // Said two ways at once, some services turn the request down.
            if more["reasoning"] != nil { body["reasoning_effort"] = nil }
            body.merge(more) { _, theirs in theirs }
        }
        return body
    }
    package func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        let place = base.absoluteString + "|" + choice.model
        let sent = Marks.now
        var status = 0, detail = "", lines = AsyncThrowingStream<String, any Error> { $0.finish() }
        // The request says how much to think and asks the service to report what it used. A service that turns that down is asked again without
        // the first when its answer names it, and otherwise plainly, and that way from then on.
        var level = Self.spared.withLock { $0[place] ?? 0 }
        while true {
            var request = request("chat/completions")
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body(turn, shot: shot, plain: level == 2, thinks: level == 0))
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            do { (status, lines) = try await open(request) }
            catch is CancellationError { throw CancellationError() }
            catch {
                let check = choice.local ? "Start your local server." : "Check your internet and the address."
                throw Issue("No connection to \(choice.name)", transient: Link.transient(error), advice: check, fix: choice.local ? nil : .models)
            }
            if status == 200 { break }
            if Link.temporary(status) { throw refusal(status, Fault()) }
            detail = ""
            for try await line in lines { detail += line; if detail.utf8.count > 2_048 { break } }
            if [401, 402, 403, 404, 429].contains(status) { break }
            if [400, 413, 422].contains(status), let overflow = ContextOverflow.parse(detail) { throw overflow }
            guard level < 2, [400, 422].contains(status) else { break }
            level = level == 0 && detail.contains("reasoning") ? 1 : 2
            Self.spared.withLock { [level] in $0[place] = level }
        }
        Marks.note("upload and wait for server", since: sent)
        guard status == 200 else { throw refusal(status, Fault(detail)) }
        var reader = CommandReader(frame: Briefing.frame(shot, choice.coordinates), sent: sent, preview: tuning.cursor ? turn.preview : nil,
                                   liveTyping: tuning.typing && turn.liveTyping, credit: tuning.credit, liveLabels: turn.liveLabels, each: each)
        var complete = false
        for try await line in lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { complete = true; break }
            guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else {
                throw Issue("\(choice.name)’s reply couldn’t be read", advice: "Check the model’s address.", fix: .models)
            }
            if let error = event["error"] as? [String: Any] {
                if let overflow = ContextOverflow.parse(payload) { throw overflow }
                throw refusal(nil, Fault(error), transient: Link.temporary(error))
            }
            if let use = event["usage"] as? [String: Any] {
                profile.record(use, for: turn)
            }
            guard !complete, let item = (event["choices"] as? [[String: Any]])?.first else { continue }
            // Some services report a failure partway through on the choice itself.
            if let error = item["error"] as? [String: Any] { throw refusal(nil, Fault(error), transient: Link.temporary(error)) }
            if let reason = item["finish_reason"] as? String {
                guard reason == "stop" else { throw cutOff(transient: false) }
                complete = true
            }
            let content = (item["delta"] as? [String: Any])?["content"]
            if let text = content as? String { await reader.add(text) }
            else if let parts = content as? [[String: Any]] { for part in parts { await reader.add(part["text"] as? String ?? "") } }
            if reader.adrift {
                guard try await reader.stop() else { throw cutOff(transient: true) }
                return
            }
        }
        try Task.checkCancellation()
        guard complete else { throw cutOff(transient: true) }
        try await reader.finish()
    }
    private func cutOff(transient: Bool) -> Issue { Issue("\(choice.name)’s reply was cut off", transient: transient, advice: "Try again.") }
    /// A refusal said for the owner, from the status and the service's own words alone: nothing here knows which service it is.
    func refusal(_ status: Int?, _ fault: Fault, transient: Bool = false) -> Issue {
        let name = choice.name
        if status == 402 || ([403, 429, nil].contains(status) && fault.unpaid) {
            return Issue("\(name) is out of credits", advice: "Add credits to keep going.", fix: ModelStore.topUp(choice) ?? .models)
        }
        // The company behind the service turned the service away: this key is fine.
        if [401, 403].contains(status), fault.said == "Provider returned error" {
            return Issue("\(name) is down right now", transient: true, advice: "Try again in a moment.")
        }
        switch status {
        case 401, 403: return Issue("\(name)’s key isn’t working", advice: "Add the model again with a new key.", fix: .models)
        case 404: return Issue("\(name) can’t find “\(choice.model)”", advice: "Check the model name.", fix: .models)
        case 429: return Issue("\(name) is busy", advice: "Wait a moment and try again.")
        default: break
        }
        if transient || status.map(Link.temporary) == true {
            return Issue("\(name) is down right now", transient: true, advice: "Try again in a moment.")
        }
        return Issue("\(name) couldn’t do that", advice: fault.said.isEmpty ? "Try again." : "It said: “\(fault.said)”.")
    }
}

/// Asks a second time when an answer is late and uses whichever writes a command first. Works the same for any model:
/// "late" is judged against that model's own recent pace, not a fixed number.
package final class HedgedBrain: Brain {
    private let inner: any Brain
    private let floor: Double
    private let pace = Mutex<[Double]>([])
    package init(_ inner: any Brain, floor: Double = 1.0) { self.inner = inner; self.floor = floor }
    package var contextPlan: ContextPlan? { inner.contextPlan }
    package func warm() async { await inner.warm() }

    /// Half as long again as this model's usual time to its first command; generous until that is known.
    var patience: Double {
        let recent = pace.withLock { $0 }.sorted()
        guard recent.count >= 4 else { return 4 }
        return max(floor, recent[recent.count / 2] * 1.5)
    }
    func learn(_ seconds: Double) { pace.withLock { $0 = Array(($0 + [seconds]).suffix(20)) } }
    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let steps = Mutex<[Step]>([])
        try await stream(turn, shot: shot) { step in steps.withLock { $0.append(step) } }
        return steps.withLock { $0 }
    }
    private enum Event { case timer, finished(Int), failed(Int, any Error) }
    package func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        // A question asked while they are still talking is already one of several; only the finished request is worth asking twice.
        guard !turn.speaking else { return try await inner.stream(turn, shot: shot, each: each) }
        let began = Marks.now, patience = patience
        let winner = Mutex<(index: Int, after: Double)?>(nil)
        let inner = inner
        let attempt: @Sendable (Int) async -> Event = { index in
            do {
                var request = turn
                if let preview = turn.preview {
                    request.preview = { point in
                        // A preview never wins a race; only the first complete step does.
                        let lead = winner.withLock { $0?.index }
                        if lead == index || (lead == nil && index == 0 && Marks.now - began < patience) { preview(point) }
                    }
                }
                try await inner.stream(request, shot: shot) { step in
                    if step.isDraft {
                        let lead = winner.withLock { $0?.index }
                        if lead == index || (lead == nil && index == 0 && Marks.now - began < patience) { await each(step) }
                        return
                    }
                    let mine = winner.withLock { current -> Bool in
                        if current == nil { current = (index, Marks.now - began) }
                        return current?.index == index
                    }
                    Marks.attempt?.update { $0.won = mine }
                    if mine { await each(step) }
                }
                return .finished(index)
            } catch { return .failed(index, error) }
        }
        try await withThrowingTaskGroup(of: Event.self) { group in
            group.addTask { await attempt(0) }
            group.addTask { try? await Task.sleep(for: .seconds(patience)); return .timer }
            var running = 1, asked = 1, trouble: (any Error)?
            for try await event in group {
                let ahead = winner.withLock { $0 }
                switch event {
                case .timer:
                    guard ahead == nil, asked == 1, running == 1, !Task.isCancelled else { continue }
                    asked = 2; running += 1
                    if let preview = turn.preview {
                        await MainActor.run { if winner.withLock({ $0 == nil }) { preview(nil) } }
                    }
                    Marks.note("late, asked again", since: began)
                    group.addTask { await attempt(1) }
                case .finished(let index):
                    running -= 1
                    guard ahead == nil || ahead?.index == index else { continue }
                    // A reply with no command at all ("nothing") is an answer too.
                    winner.withLock { if $0 == nil { $0 = (index, Marks.now - began) } }
                    group.cancelAll()
                    if let ahead, asked == 1 { learn(ahead.after) }
                    if index == 1 { Marks.note("second ask won", since: began) }
                    return
                case .failed(let index, let error):
                    running -= 1
                    if ahead?.index == index { group.cancelAll(); throw error }
                    trouble = trouble ?? error
                    if ahead == nil, running == 0 { group.cancelAll(); throw trouble ?? error }
                }
            }
        }
    }
}

/// Finds out how a model writes positions by showing it a plain picture with coloured squares at known places.
package enum Calibration {
    package struct Outcome: Sendable {
        package let coordinates: Briefing.Coordinates?
        package let firstCommandMs: Int?
        package let note: String
        /// Why the model could not be asked at all, kept whole so the notice can say what to do about it.
        var issue: Issue?
    }
    static let colours: [(name: String, rgb: (CGFloat, CGFloat, CGFloat), at: (Double, Double))] = [
        ("red", (0.9, 0.1, 0.1), (0.72, 0.28)), ("blue", (0.1, 0.25, 0.9), (0.24, 0.74)), ("green", (0.1, 0.65, 0.2), (0.3, 0.2)), ("black", (0, 0, 0), (0.8, 0.8))
    ]
    static func picture(width: Int, height: Int) -> Shot? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.96, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let edge = Double(min(width, height)) * 0.09
        for colour in colours {
            context.setFillColor(CGColor(srgbRed: colour.rgb.0, green: colour.rgb.1, blue: colour.rgb.2, alpha: 1))
            // CoreGraphics counts from the bottom; the model counts from the top.
            context.fill(CGRect(x: colour.at.0 * Double(width) - edge / 2, y: (1 - colour.at.1) * Double(height) - edge / 2, width: edge, height: edge))
        }
        let data = NSMutableData()
        guard let image = context.makeImage(), let writer = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { return nil }
        return Shot(jpeg: data as Data, width: width, height: height, bounds: CGRect(x: 0, y: 0, width: width, height: height))
    }
    /// Whether this service reuses a picture it has just read when the picture carries a cache marker. It is asked twice about the same picture,
    /// and the second answer has to report tokens taken from its cache. A service that says nothing about what it used stays unmarked.
    package static func reuses(_ choice: ModelChoice, key: String?, width: Int, height: Int) async -> (works: Bool, note: String) {
        guard let shot = picture(width: width, height: height) else { return (false, "could not draw the test picture") }
        var marked = choice
        marked.marks = true
        guard let brain = ChatBrain(marked, key: key) else { return (false, "that address is not usable") }
        var use = Marks.Use()
        for colour in colours.prefix(2) {
            let marks = Marks()
            do { _ = try await Marks.$current.withValue(marks) { try await brain.next(Turn(request: "Click the \(colour.name) square.", earlier: [], done: [], app: ""), shot: shot) } }
            catch { return (false, (error as? Issue)?.message ?? "no answer") }
            use = marks.use
            guard use.reported else { return (false, "the service does not say what it used, so reuse cannot be confirmed") }
        }
        return use.cached > 0 ? (true, "reused \(use.cached) of \(use.input) tokens on the second question") : (false, "nothing was reused on the second question")
    }
    /// Asks for two squares each way and keeps the way that lands on them. Also proves the address, model name and key work.
    package static func run(_ choice: ModelChoice, key: String?, width: Int, height: Int) async -> Outcome {
        guard let shot = picture(width: width, height: height) else { return Outcome(coordinates: nil, firstCommandMs: nil, note: "The test picture could not be drawn.") }
        var best: (way: Briefing.Coordinates, miss: Double)?, quickest: Int?, trouble = "", issue: Issue?
        for way in [Briefing.Coordinates.pixels, .thousand] {
            var choice = choice
            choice.coordinates = way
            guard let brain = ChatBrain(choice, key: key) else { return Outcome(coordinates: nil, firstCommandMs: nil, note: "That address is not usable.") }
            var worst = 0.0
            for colour in colours.prefix(2) {
                let began = Marks.now
                do {
                    let steps = try await brain.next(Turn(request: "Click the \(colour.name) square.", earlier: [], done: [], app: ""), shot: shot)
                    quickest = min(quickest ?? .max, Marks.ms(Marks.now - began))
                    guard case .click(let point, _, _)? = steps.first?.move else { worst = .infinity; trouble = "It did not answer with a click."; break }
                    worst = max(worst, hypot(point.x - colour.at.0 * Double(width), point.y - colour.at.1 * Double(height)))
                } catch { worst = .infinity; issue = error as? Issue; trouble = issue?.errorDescription ?? "It gave no answer."; break }
            }
            if worst < (best?.miss ?? .infinity) { best = (way, worst) }
        }
        let reach = Double(min(width, height)) * 0.07
        guard let best, best.miss <= reach else {
            let missed = "Its clicks missed the test squares, so it cannot point reliably."
            return Outcome(coordinates: nil, firstCommandMs: quickest, note: trouble.isEmpty ? missed : trouble, issue: issue)
        }
        return Outcome(coordinates: best.way, firstCommandMs: quickest, note: "points in \(best.way == .pixels ? "pixels" : "0 to 1000"), within \(Int(best.miss)) px")
    }
}

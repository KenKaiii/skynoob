import Foundation
import Synchronization

// Keep capability and token estimates per endpoint and model, never conversation data or credentials.
package final class ModelContext: Sendable {
    let decisions = ModelPace(), writing = ModelPace()
    struct Limits: Equatable, Sendable {
        let window: Int
        var input: Int?
        var percent = 100

        static func count(_ value: Any?) -> Int? {
            let number = (value as? NSNumber)?.stringValue ?? value as? String ?? ""
            guard let n = Int(number.replacingOccurrences(of: ",", with: "")), (256...100_000_000).contains(n) else { return nil }
            return n
        }
        static func read(_ row: [String: Any]) -> Limits? {
            func first(_ keys: String...) -> Int? { keys.lazy.compactMap { count(row[$0]) }.first }
            let input = first("max_input_tokens", "input_token_limit", "inputTokenLimit", "max_input_length")
            let active = first("loaded_context_length", "context_window", "context_length", "contextWindow", "contextLength", "max_model_len", "n_ctx")
            let maximum = first("max_context_window", "max_context_length", "max_context_tokens", "max_position_embeddings")
            let route = (row["top_provider"] as? [String: Any]).flatMap { count($0["context_length"]) }
            guard var tokens = active ?? maximum ?? input ?? route else { return nil }
            if let route { tokens = min(tokens, route) }
            let percent = row["effective_context_window_percent"] as? Int ?? 100
            return Limits(window: tokens, input: input, percent: (1...100).contains(percent) ? percent : 100)
        }
        static func catalog(_ data: Data, model: String) -> Limits? {
            guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
            let object = json as? [String: Any] ?? [:]
            let entries = (object["data"] ?? object["models"] ?? json) as? [[String: Any]] ?? [object]
            for row in entries {
                let id = row["id"] as? String ?? row["slug"] as? String ?? row["model"] as? String ?? row["name"] as? String
                if id == model, let limits = read(row) { return limits }
            }
            return nil
        }
    }

    private struct Identity: Hashable { let address: String, model: String }
    private static let cache = Mutex<[Identity: ModelContext]>([:])
    static func profile(_ base: URL, model: String) -> ModelContext {
        var endpoint = URLComponents(url: base, resolvingAgainstBaseURL: false)
        endpoint?.user = nil; endpoint?.password = nil; endpoint?.query = nil; endpoint?.fragment = nil
        guard let address = endpoint?.string else { return ModelContext() }
        let key = Identity(address: address, model: model)
        return cache.withLock { cache in
            if let existing = cache[key] { return existing }
            let profile = ModelContext()
            cache[key] = profile
            return profile
        }
    }

    private struct State {
        var advertised: Limits?
        var rejected: Int?
        var proven = 0
        var scale = 1.0
        var reply = 0
        var window: Int { rejected ?? advertised?.window ?? max(16_384, proven) }
    }
    private let state = Mutex(State())
    package var window: Int { state.withLock { $0.window } }
    package var advertised: Bool { state.withLock { $0.advertised != nil } }
    func discover(_ limits: Limits?) {
        guard let limits else { return }
        state.withLock { state in
            guard state.advertised != limits else { return }
            if state.advertised != nil { state.rejected = nil }
            state.advertised = limits
            if let bound = state.rejected { state.rejected = min(bound, limits.window) }
        }
    }
    func load(_ data: Data?, model: String) {
        if let data { discover(Limits.catalog(data, model: model)) }
    }

    func record(_ usage: [String: Any], for turn: Turn) {
        let input = (usage["prompt_tokens"] ?? usage["input_tokens"]) as? Int ?? 0
        let output = (usage["completion_tokens"] ?? usage["output_tokens"]) as? Int ?? 0
        let details = (usage["prompt_tokens_details"] ?? usage["input_tokens_details"]) as? [String: Any]
        let cached = details?["cached_tokens"] as? Int ?? 0
        Marks.attempt?.update { sample in
            sample.input = (usage["prompt_tokens"] ?? usage["input_tokens"]) as? Int
            sample.output = (usage["completion_tokens"] ?? usage["output_tokens"]) as? Int
            sample.cached = details?["cached_tokens"] as? Int
            sample.written = (details?["cache_write_tokens"] ?? details?["cache_write_input_tokens"]) as? Int
            sample.cost = (usage["cost"] as? NSNumber)?.doubleValue
        }
        if let limit = Limits.read(usage) { discover(limit) }
        observe(input: input, output: output, estimated: turn.estimatedInput)
        Marks.spend(input: input, cached: cached, output: output, cost: (usage["cost"] as? NSNumber)?.doubleValue)
    }

    // Learn from one actual prompt at a time. Cached input still occupies space; parallel attempts are not one long prompt.
    func observe(input: Int, output: Int, estimated: Int) {
        guard (1...100_000_000).contains(input), (0...100_000_000).contains(output), estimated > 0 else { return }
        state.withLock { state in
            let measured = max(0.65, Double(input) / Double(estimated))
            state.scale = max(measured, state.scale * 0.8 + measured * 0.2)
            state.reply = max(output, state.reply * 3 / 4)
            state.proven = max(state.proven, input + output)
        }
    }
    @discardableResult func rejected(_ error: ContextOverflow, attempted: Int, estimated: Int? = nil) -> Bool {
        state.withLock { state in
            let fallback = max(1_024, min(attempted / 2, estimated ?? attempted))
            let smaller = error.limit.flatMap { $0 < attempted ? $0 : nil } ?? fallback
            guard smaller < attempted else { return false }
            state.rejected = min(state.window, smaller)
            return true
        }
    }

    struct Budget: Sendable {
        let window: Int
        let fixed: Int
        let memory: MemoryContext
        let tools: Int
    }
    func budget(_ turn: Turn, shot: Shot, instructions: Int, output: Int = 0) -> Budget {
        var base = turn
        base.done = []; base.earlier = []; base.memory = ""; base.tools = ""
        let text = Briefing.request(base, shot: shot, .pixels).utf8.count + instructions
        let patches = ((shot.width + 31) / 32) * ((shot.height + 31) / 32)
        let fixed = (text + 2) / 3 + patches + 64
        return state.withLock { state in
            let window = state.window
            let reserve = max(512, output, state.reply * 5 / 4)
            let target = min(window * min(90, state.advertised?.percent ?? 100) / 100, window - reserve, state.advertised?.input ?? window)
            let available = Int(Double(max(0, target)) / state.scale) - fixed
            let tools = min(1_500, turn.tools.utf8.count, max(0, (available * 3 - 768) / 5))
            return Budget(window: window, fixed: fixed + (tools + 2) / 3, memory: MemoryContext(bytes: max(768, available * 3 - tools)), tools: tools)
        }
    }
}

struct ContextOverflow: Error {
    var limit: Int?
    static func reported(_ message: String) -> Bool { parse(message) != nil }
    static func parse(_ message: String) -> ContextOverflow? {
        let text = message.lowercased().replacingOccurrences(of: "_", with: " ")
        let signals = ["context length", "context window", "context size", "context limit", "too many tokens", "prompt is too long",
                       "input too long", "exceeds the available context", "maximum input length", "exceeds the maximum number of tokens"]
        guard signals.contains(where: text.contains) else { return nil }
        if let data = message.data(using: .utf8), let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let response = body["response"] as? [String: Any] ?? body
            let error = response["error"] as? [String: Any] ?? response
            if let limit = ModelContext.Limits.read(error)?.window { return ContextOverflow(limit: limit) }
        }
        let match = text.firstMatch(of: /(?:context (?:length|window|size|limit)|maximum input length)(?: is| of|:| =)?\s*\(?([0-9][0-9,]*)\b/)
        return ContextOverflow(limit: match.flatMap { ModelContext.Limits.count(String($0.1)) })
    }
}

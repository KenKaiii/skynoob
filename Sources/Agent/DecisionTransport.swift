import Foundation

/// What went wrong asking a decision model, whichever one is selected.
enum DecisionFailure: String, Error {
    case key, credits, busy, connection, invalid, limit
}

/// The connection every decision model is asked through.
final class DecisionTransport: NSObject, URLSessionTaskDelegate {
    private let key: String
    private let session: URLSession

    init(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.wholeMatch(of: /sk-or-v1-[a-fA-F0-9]{64}/) != nil else { throw Issue("Invalid OpenRouter key") }
        key = trimmed
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 12
        session = URLSession(configuration: config)
    }

    deinit { session.invalidateAndCancel() }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    static let base = URL(string: "https://openrouter.ai/api/v1")!
    static let catalogURL = base.appendingPathComponent("models").appending(queryItems: [URLQueryItem(name: "output_modalities", value: "decisions")])
    func catalog() async -> Data? {
        var request = URLRequest(url: Self.catalogURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await session.data(for: request, delegate: self),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
    func account() async -> (status: Int?, body: Data) {
        var request = URLRequest(url: Self.base.appendingPathComponent("key"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let (body, response) = try? await session.data(for: request, delegate: self) else { return (nil, Data()) }
        return ((response as? HTTPURLResponse)?.statusCode, body)
    }
    func send(_ data: Data) async throws -> Data {
        var request = URLRequest(url: Self.base.appendingPathComponent("decisions"), cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        Marks.attempt?.update { $0.bytes = data.count }
        let delegate: any URLSessionTaskDelegate = Marks.attempt ?? self
        let (reply, response) = try await session.data(for: request, delegate: delegate)
        Marks.attempt?.update { $0.http = (response as? HTTPURLResponse)?.statusCode }
        try Task.checkCancellation()
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return reply
        case 401, 403: throw DecisionFailure.key
        case 402: throw DecisionFailure.credits
        case 429: throw DecisionFailure.busy
        case 400, 413, 422:
            if let overflow = ContextOverflow.parse(String(decoding: reply.prefix(2_048), as: UTF8.self)) { throw overflow }
            throw DecisionFailure.invalid
        default: throw DecisionFailure.connection
        }
    }
}

extension OpenRouterKey {
    /// Asks OpenRouter about the key itself, which costs nothing. Nil when it can be used.
    package static func trouble(_ key: String) async -> Issue? {
        guard let transport = try? DecisionTransport(key) else { return words(.key) }
        let (status, body) = await transport.account()
        return verdict(status, body).map(words)
    }
    /// Only a clear no counts against a key: a service having a bad moment does not.
    static func verdict(_ status: Int?, _ body: Data) -> DecisionFailure? {
        switch status {
        case nil: return .connection
        case 401, 403: return .key
        case 200:
            let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            let left = ((root?["data"] as? [String: Any])?["limit_remaining"] as? NSNumber)?.doubleValue
            return left.map { $0 <= 0 } == true ? .credits : nil
        default: return nil
        }
    }
    private static func words(_ failure: DecisionFailure) -> Issue {
        switch failure {
        case .credits: Issue("That key has no credit left.", fix: .open("Add credits", Doors.openRouterCredits))
        case .connection: Issue("Couldn’t reach OpenRouter. Check your internet.", fix: .models)
        default: Issue("OpenRouter doesn’t know that key.", fix: .models)
        }
    }
}

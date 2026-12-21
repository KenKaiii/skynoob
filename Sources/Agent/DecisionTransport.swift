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

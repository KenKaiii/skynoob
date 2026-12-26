import CryptoKit
import Foundation
import Network
import Synchronization

/// Skynoob's own ChatGPT login. The owner approves it once in the browser; ChatGPT sends the browser back to this Mac with a code,
/// and the code is traded for tokens that stay in the login Keychain and are renewed here. Nothing held here is ever printed.
package enum ChatGPTLogin {
    static let issuer = "https://auth.openai.com"
    static let tokens = issuer + "/api/accounts/oauth/token", revoking = issuer + "/api/accounts/oauth/revoke"
    static let resource = "https://api.openai.com/v1"
    static let planScope = "chatgpt.tokens.use.direct"
    static let scopes = "openid profile email offline_access resource.invoke " + planScope
    /// The name an app goes by until ChatGPT has registered it and given it one of its own.
    static let newcomer = "dynamic_agent_client"
    static let path = "/auth/callback"
    /// A first registration has to come back on this port; later logins may use any.
    static let port: UInt16 = 1455
    static let notAllowed = "ChatGPT plan use is off for Skynoob · allow “Use your ChatGPT plan” and log in again"
    static let expired = "ChatGPT login expired · log in again"
    static let ended = Issue(expired, fix: .models)
    /// The name requests go out under.
    static let agent = "Skynoob"

    /// What the Keychain holds.
    struct Saved: Codable, Sendable, Equatable {
        var access, refresh, client: String
        var expires: Double
        var scopes: [String]
        var identity: String?
    }
    /// The registration ChatGPT gave this Mac and the account it was for. Neither is secret.
    struct Registration: Codable, Sendable, Equatable {
        var host: String
        var client, subject: String?
    }
    /// What a request needs to go out on the login.
    struct Token: Sendable {
        let access: String
        let base: URL
        let expires: Double
        let planScope: Bool
    }
    struct Granted: Sendable {
        let access, refresh: String
        let identity: String?
        let life: Double
        let scopes: [String]?
    }
    /// ChatGPT said no; `reason` is its own short word for why.
    struct Refusal: Error {
        let reason: String
        let status: Int
    }
    enum Arrival: Equatable { case answer([String: String]), wrongState, elsewhere }
    typealias Post = @Sendable (String, [String: String]) async throws -> (status: Int, body: Data)

    // MARK: What is kept

    private static let account = "chatgpt"
    private static let kept = Mutex<(loaded: Bool, saved: Saved?)>((false, nil))
    private static let renewal = Renewal()
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Skynoob/chatgpt.json")
    }
    /// Read from the Keychain once and remembered. A program that is not the signed app gets nothing rather than a password prompt.
    static func saved() -> Saved? {
        kept.withLock { box in
            if !box.loaded {
                box = (true, Keychain.read(account, interactive: false).flatMap { try? JSONDecoder().decode(Saved.self, from: Data($0.utf8)) })
            }
            return box.saved
        }
    }
    package static var loggedIn: Bool { saved() != nil }
    @discardableResult private static func keep(_ saved: Saved?) -> Bool {
        kept.withLock { $0 = (true, saved) }
        guard let saved else { Keychain.remove(account); return true }
        guard let data = try? JSONEncoder().encode(saved) else { return false }
        return Keychain.save(String(decoding: data, as: UTF8.self), account: account)
    }
    static func token(_ saved: Saved?) -> Token? {
        guard let saved, let base = URL(string: resource) else { return nil }
        return Token(access: saved.access, base: base, expires: saved.expires, planScope: saved.scopes.contains(planScope))
    }
    static var current: Token? { token(saved()) }
    static func token(refreshing: Bool = false) async throws -> Token {
        guard let token = token(try await fresh(force: refreshing)) else { throw ended }
        return token
    }
    private static let triedAhead = Mutex(0.0)
    /// Renews a login that is about to run out between requests, so a request does not find it stale and wait a second or two.
    /// Tried once in ten minutes when it cannot be renewed, and never when there is no login.
    static func renewAhead() async {
        guard let current else { return }
        let now = Date().timeIntervalSince1970
        guard current.expires - now <= 90 else { return }
        let due = triedAhead.withLock { last -> Bool in
            guard now - last >= 600 else { return false }
            last = now
            return true
        }
        if due { _ = try? await token() }
    }
    private static func registration() -> Registration {
        if let data = try? Data(contentsOf: file), let known = try? JSONDecoder().decode(Registration.self, from: data) { return known }
        let fresh = Registration(host: "urn:uuid:" + UUID().uuidString.lowercased())
        remember(fresh)
        return fresh
    }
    private static func remember(_ registration: Registration) {
        guard let data = try? JSONEncoder().encode(registration) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: Logging in

    /// Opens ChatGPT's login in the browser and keeps what comes back. `show` is handed the address to open.
    package static func logIn(show: @escaping @Sendable (URL) -> Void) async throws {
        // One more try in the browser when a fresh code is turned down.
        for last in [false, true] {
            do { return try await attempt(show, post: network) }
            catch let refusal as Refusal {
                if last || refusal.reason != "invalid_grant" { throw Issue("ChatGPT turned the login down · \(refusal.reason)") }
            }
        }
    }
    /// Forgets the login here and tells ChatGPT to end it.
    package static func logOut() async {
        guard let saved = saved() else { return }
        keep(nil)
        await revoke(saved.refresh, client: saved.client, post: network)
    }
    /// The login as it stands, renewed first when it is about to run out or `force` says it was turned away.
    static func fresh(force: Bool) async throws -> Saved { try await renewal.fresh(force: force) }

    private static func attempt(_ show: @Sendable (URL) -> Void, post: Post) async throws {
        var registration = registration()
        let known = registration.client
        let verifier = web(random(32)), state = hex(random(16)), nonce = hex(random(16))
        let door = try await listen(on: known == nil ? [port] : [port, 0], state: state)
        defer { door.close() }
        let redirect = "http://127.0.0.1:\(door.port)\(path)"
        let hint = known == nil ? nil : saved()?.identity
        guard let address = address(registration, redirect: redirect, state: state, nonce: nonce, challenge: challenge(verifier), hint: hint) else {
            throw Issue("The ChatGPT login could not be opened")
        }
        show(address)
        var answer: [String: String]?
        for await fields in door.answers { answer = fields; break }
        try Task.checkCancellation()
        guard let answer else { throw Issue("The ChatGPT login was not finished in time · try again") }
        if let trouble = answer["error"] {
            throw Issue(trouble == "access_denied" ? notAllowed : "ChatGPT login failed · \(answer["error_description"] ?? trouble)")
        }
        guard let code = answer["code"], !code.isEmpty else { throw Issue("ChatGPT sent no login code · try again") }
        let issued = answer["client_id"]
        if let known, let issued, issued != known { throw Issue("ChatGPT answered for a different app · log in again") }
        guard let client = known ?? issued, client != newcomer else { throw Issue("ChatGPT did not finish registering Skynoob · log in again") }
        let granted = try await exchange(code: code, verifier: verifier, client: client, redirect: redirect, post: post)
        let subject = try subject(of: granted.identity ?? "", client: client, nonce: nonce)
        if let expected = registration.subject, expected != subject {
            registration.client = nil; registration.subject = nil
            remember(registration)
            await revoke(granted.refresh, client: client, post: post)
            throw Issue("That is a different ChatGPT account · log in again to use it")
        }
        guard granted.scopes?.contains(planScope) == true else {
            await revoke(granted.refresh, client: client, post: post)
            throw Issue(notAllowed)
        }
        registration.client = client; registration.subject = subject
        remember(registration)
        let login = Saved(access: granted.access, refresh: granted.refresh, client: client, expires: Date().timeIntervalSince1970 + granted.life,
                          scopes: granted.scopes ?? [], identity: granted.identity)
        guard keep(login) else { throw Issue("The login could not be saved in your Keychain") }
    }

    static func address(_ registration: Registration, redirect: String, state: String, nonce: String, challenge: String, hint: String?) -> URL? {
        var fields = [("client_id", registration.client ?? newcomer)]
        if registration.client == nil { fields.append(("agent_name_hint", "Skynoob")) }
        fields.append(("ext_agent_host_id", registration.host))
        if registration.client != nil, let hint { fields.append(("id_token_hint", hint)) }
        fields += [("response_type", "code"), ("redirect_uri", redirect), ("scope", scopes), ("resource", resource), ("state", state), ("nonce", nonce),
                   ("code_challenge_method", "S256"), ("code_challenge", challenge)]
        return URL(string: issuer + "/api/accounts/authorize?" + form(fields))
    }
    static func form(_ fields: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func coded(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
        return fields.map { coded($0.0) + "=" + coded($0.1) }.joined(separator: "&")
    }
    static func random(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: .min ... .max) }) }
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    static func web(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func unweb(_ text: String) -> Data? {
        let usual = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: usual + String(repeating: "=", count: (4 - usual.count % 4) % 4))
    }
    static func challenge(_ verifier: String) -> String { web(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    // MARK: Tokens

    static func granted(_ reply: (status: Int, body: Data)) throws -> Granted {
        let root = (try? JSONSerialization.jsonObject(with: reply.body)) as? [String: Any] ?? [:]
        guard (200..<300).contains(reply.status) else {
            let nested = root["error"] as? [String: Any]
            let said = root["error"] as? String ?? nested?["code"] as? String ?? nested?["type"] as? String ?? ""
            throw Refusal(reason: said.wholeMatch(of: /[\w.-]{1,60}/) == nil ? "unknown_error" : said, status: reply.status)
        }
        guard let access = root["access_token"] as? String, let refresh = root["refresh_token"] as? String, !access.isEmpty, !refresh.isEmpty else {
            throw Issue("ChatGPT sent an incomplete login · try again")
        }
        let scopes = (root["scope"] as? String)?.split(separator: " ").map(String.init)
        return Granted(access: access, refresh: refresh, identity: root["id_token"] as? String,
                       life: (root["expires_in"] as? NSNumber)?.doubleValue ?? 3_600, scopes: scopes)
    }
    static func exchange(code: String, verifier: String, client: String, redirect: String, post: Post) async throws -> Granted {
        try granted(await post(tokens, ["grant_type": "authorization_code", "client_id": client, "code": code, "code_verifier": verifier,
                                        "redirect_uri": redirect, "resource": resource]))
    }
    static func renewed(_ saved: Saved, post: Post, now: Double = Date().timeIntervalSince1970) async throws -> Saved {
        let granted = try granted(await post(tokens, ["grant_type": "refresh_token", "client_id": saved.client, "refresh_token": saved.refresh, "resource": resource]))
        var next = saved
        next.access = granted.access; next.refresh = granted.refresh; next.expires = now + granted.life
        if let identity = granted.identity { next.identity = identity }
        if let scopes = granted.scopes { next.scopes = scopes }
        return next
    }
    /// Who the login is for. The token came straight from ChatGPT over a checked connection, which OpenID Connect accepts in place of
    /// checking its signature; what it says about this app, this request and its own age is still checked.
    static func subject(of identity: String, client: String, nonce: String, now: Double = Date().timeIntervalSince1970) throws -> String {
        let parts = identity.split(separator: ".")
        guard parts.count == 3, let data = unweb(String(parts[1])), let claims = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Issue("ChatGPT sent a login that cannot be read · try again")
        }
        let audience = claims["aud"] as? [String] ?? (claims["aud"] as? String).map { [$0] } ?? []
        guard claims["iss"] as? String == issuer, audience.contains(client), claims["nonce"] as? String == nonce,
              let ends = (claims["exp"] as? NSNumber)?.doubleValue, ends + 60 >= now,
              let subject = claims["sub"] as? String, !subject.isEmpty else {
            throw Issue("ChatGPT sent a login meant for something else · try again")
        }
        return subject
    }
    private static func revoke(_ refresh: String, client: String, post: Post) async {
        _ = try? await post(revoking, ["token": refresh, "token_type_hint": "refresh_token", "client_id": client])
    }
    private static let web: URLSession = {
        let plain = URLSessionConfiguration.ephemeral
        plain.urlCache = nil
        return URLSession(configuration: plain)
    }()
    /// A refusal that is only the service being busy or down says nothing about the login itself.
    static func trouble(_ refusal: Refusal) -> Issue {
        Link.temporary(refusal.status) || refusal.status == 429 ? Issue("ChatGPT is down right now", transient: true, advice: "Try again in a moment.") : ended
    }
    private static let network: Post = { address, fields in
        guard let url = URL(string: address) else { throw Issue("The ChatGPT login address is not usable") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form(fields.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }).utf8)
        do {
            let (data, response) = try await web.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        }
        catch is CancellationError { throw CancellationError() }
        catch { throw Issue("ChatGPT unreachable", transient: true) }
    }

    /// One renewal at a time: each one replaces the token the next would need.
    private actor Renewal {
        private var running: Task<Saved, any Error>?
        func fresh(force: Bool) async throws -> Saved {
            if let running { return try await running.value }
            guard let saved = ChatGPTLogin.saved() else { throw ended }
            if !force, saved.expires - Date().timeIntervalSince1970 > 90 { return saved }
            let task = Task {
                do {
                    let next = try await renewed(saved, post: network)
                    keep(next)
                    return next
                } catch let refusal as Refusal {
                    // Turned down for good: the login is forgotten, so the app offers a new one.
                    if [400, 401].contains(refusal.status) { keep(nil) }
                    throw trouble(refusal)
                }
            }
            running = task
            defer { running = nil }
            return try await task.value
        }
    }

    // MARK: The way back from the browser

    /// What one request to the local listener is: the login coming back, or something to turn away.
    static func arrival(_ request: String, state: String) -> Arrival {
        let words = request.prefix { $0 != "\r" && $0 != "\n" }.split(separator: " ")
        guard words.count >= 2, words[0] == "GET", let parts = URLComponents(string: "http://127.0.0.1" + words[1]), parts.path == path else { return .elsewhere }
        var fields = [String: String]()
        for item in parts.percentEncodedQueryItems ?? [] {
            fields[item.name] = (item.value ?? "").replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
        }
        return fields["state"] == state ? .answer(fields) : .wrongState
    }
    /// Listens on this Mac alone, on the first of `ports` that is free (0 takes any), until the login comes back, `close` is called or five minutes pass.
    static func listen(on ports: [UInt16], state: String, patience: Double = 300) async throws
        -> (port: UInt16, answers: AsyncStream<[String: String]>, close: @Sendable () -> Void) {
        let queue = DispatchQueue(label: "local.skynoob.login")
        for wanted in ports {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: wanted) ?? .any)
            guard let listener = try? NWListener(using: parameters) else { continue }
            let (answers, pipe) = AsyncStream<[String: String]>.makeStream()
            listener.newConnectionHandler = { connection in
                serve(connection, on: queue, state: state) { pipe.yield($0); pipe.finish() }
            }
            let opened: UInt16? = await withCheckedContinuation { done in
                let told = Mutex(false)
                listener.stateUpdateHandler = { now in
                    let port: UInt16?
                    switch now {
                    case .ready: port = listener.port?.rawValue
                    case .failed, .waiting, .cancelled: port = nil
                    default: return
                    }
                    let first = told.withLock { was in
                        defer { was = true }
                        return !was
                    }
                    if first { done.resume(returning: port) }
                }
                listener.start(queue: queue)
            }
            guard let opened else { listener.cancel(); continue }
            queue.asyncAfter(deadline: .now() + patience) { pipe.finish() }
            return (opened, answers, { listener.cancel(); pipe.finish() })
        }
        throw Issue("The ChatGPT login could not start · another login may be open, close it and try again")
    }
    private static func serve(_ connection: NWConnection, on queue: DispatchQueue, state: String, answer: @escaping @Sendable ([String: String]) -> Void) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            let arrived = arrival(String(decoding: data ?? Data(), as: UTF8.self), state: state)
            let status: String, words: String
            switch arrived {
            case .answer(let fields) where fields["error"] == nil: (status, words) = ("200 OK", "You’re logged in to Skynoob. You can close this tab.")
            case .answer: (status, words) = ("200 OK", "The login was not finished. Go back to Skynoob to try again.")
            case .wrongState: (status, words) = ("400 Bad Request", "This login is out of date. Go back to Skynoob to try again.")
            case .elsewhere: (status, words) = ("404 Not Found", "Not found.")
            }
            let body = Data("<!doctype html><meta charset=\"utf-8\"><title>Skynoob</title><p style=\"font: 17px system-ui; margin: 3em\">\(words)</p>".utf8)
            let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            if case .answer(let fields) = arrived { answer(fields) }
        }
    }
}

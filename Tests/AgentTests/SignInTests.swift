import Foundation
import Network
import Synchronization
import Testing
@testable import Agent

@Suite struct SignInTests {
    private let saved = ChatGPTLogin.Saved(access: "a1", refresh: "r1", client: "app_1", expires: 500, scopes: ["openid", ChatGPTLogin.planScope], identity: "old")
    private func identity(_ claims: [String: Any]) -> String {
        "e30." + ChatGPTLogin.web((try? JSONSerialization.data(withJSONObject: claims)) ?? Data()) + ".signature"
    }
    private func fields(_ address: URL) -> [String: String] {
        var fields = [String: String]()
        for item in URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems ?? [] { fields[item.name] = item.value }
        return fields
    }

    @Test func aFirstLoginRegistersSkynoobAndLaterOnesUseWhatChatGPTIssued() throws {
        let back = "http://127.0.0.1:1455/auth/callback"
        let first = try #require(ChatGPTLogin.address(.init(host: "urn:uuid:h"), redirect: back, state: "s", nonce: "n", challenge: "c", hint: "old"))
        let asked = fields(first)
        #expect(first.absoluteString.hasPrefix("https://auth.openai.com/api/accounts/authorize?client_id=dynamic_agent_client&"))
        #expect(asked["agent_name_hint"] == "Skynoob" && asked["ext_agent_host_id"] == "urn:uuid:h" && asked["id_token_hint"] == nil)
        #expect(asked["redirect_uri"] == back && asked["response_type"] == "code" && asked["code_challenge_method"] == "S256" && asked["code_challenge"] == "c")
        #expect(asked["scope"] == ChatGPTLogin.scopes && asked["resource"] == "https://api.openai.com/v1" && asked["state"] == "s" && asked["nonce"] == "n")
        // Nothing is left for the service to read two ways.
        #expect(first.absoluteString.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback") && !first.absoluteString.contains(" "))
        let known = ChatGPTLogin.Registration(host: "urn:uuid:h", client: "app_1", subject: "u")
        let later = try #require(ChatGPTLogin.address(known, redirect: back, state: "s", nonce: "n", challenge: "c", hint: "old"))
        #expect(fields(later)["client_id"] == "app_1" && fields(later)["agent_name_hint"] == nil && fields(later)["id_token_hint"] == "old")
    }
    @Test func theChallengeIsTheStandardOne() {
        // The worked example in RFC 7636, appendix B.
        #expect(ChatGPTLogin.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(ChatGPTLogin.unweb(ChatGPTLogin.web(Data([251, 255, 1]))) == Data([251, 255, 1]))
        let one = ChatGPTLogin.random(32), another = ChatGPTLogin.random(32)
        #expect(one.count == 32 && one != another && ChatGPTLogin.hex(Data([0, 171, 255])) == "00abff")
    }
    @Test func onlyTheLoginComingBackIsAnswered() {
        let request = "GET /auth/callback?code=a%2Bb&state=s&client_id=app_1 HTTP/1.1\r\nHost: 127.0.0.1:1455\r\n\r\n"
        #expect(ChatGPTLogin.arrival(request, state: "s") == .answer(["code": "a+b", "state": "s", "client_id": "app_1"]))
        #expect(ChatGPTLogin.arrival("GET /auth/callback?error=access_denied&error_description=not+allowed&state=s HTTP/1.1", state: "s")
                == .answer(["error": "access_denied", "error_description": "not allowed", "state": "s"]))
        #expect(ChatGPTLogin.arrival("GET /auth/callback?code=a&state=someone-else HTTP/1.1", state: "s") == .wrongState)
        #expect(ChatGPTLogin.arrival("GET /auth/callback?code=a HTTP/1.1", state: "s") == .wrongState)
        #expect(ChatGPTLogin.arrival("GET /favicon.ico HTTP/1.1", state: "s") == .elsewhere)
        #expect(ChatGPTLogin.arrival("POST /auth/callback?code=a&state=s HTTP/1.1", state: "s") == .elsewhere)
        #expect(ChatGPTLogin.arrival("", state: "s") == .elsewhere)
    }
    @Test func theBrowserComingBackIsHeardOnThisMac() async throws {
        let door = try await ChatGPTLogin.listen(on: [0], state: "s", patience: 20)
        defer { door.close() }
        #expect(door.port != 0)
        func ask(_ path: String) async -> String {
            await withCheckedContinuation { done in
                let caller = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: door.port) ?? .any, using: .tcp)
                caller.start(queue: .global())
                caller.send(content: Data("GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                caller.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { data, _, _, _ in
                    caller.cancel()
                    done.resume(returning: String(decoding: data ?? Data(), as: UTF8.self))
                }
            }
        }
        #expect(await ask("/auth/callback?code=abc&state=another").hasPrefix("HTTP/1.1 400"))
        let page = await ask("/auth/callback?code=abc&state=s")
        #expect(page.hasPrefix("HTTP/1.1 200 OK") && page.contains("logged in to Skynoob"))
        var answer: [String: String]?
        for await fields in door.answers { answer = fields; break }
        #expect(answer == ["code": "abc", "state": "s"])
    }
    @Test func aLoginThatIsNeverFinishedStopsWaiting() async throws {
        let door = try await ChatGPTLogin.listen(on: [0], state: "s", patience: 0.05)
        defer { door.close() }
        var answer: [String: String]?
        for await fields in door.answers { answer = fields }
        #expect(answer == nil)
    }
    @Test func tokensAreReadAndARefusalKeepsItsReason() throws {
        let reply = Data(#"{"access_token":"a","refresh_token":"r","id_token":"i","expires_in":90,"scope":"openid chatgpt.tokens.use.direct"}"#.utf8)
        let granted = try ChatGPTLogin.granted((200, reply))
        #expect(granted.access == "a" && granted.refresh == "r" && granted.identity == "i" && granted.life == 90)
        #expect(granted.scopes == ["openid", ChatGPTLogin.planScope])
        #expect(throws: Issue.self) { try ChatGPTLogin.granted((200, Data(#"{"access_token":"a"}"#.utf8))) }
        for (body, reason) in [(#"{"error":"invalid_grant"}"#, "invalid_grant"), (#"{"error":{"code":"bad_client","message":"x"}}"#, "bad_client"),
                               ("<html>down</html>", "unknown_error"), (#"{"error":"something long and odd that is not one word"}"#, "unknown_error")] {
            do {
                _ = try ChatGPTLogin.granted((400, Data(body.utf8)))
                Issue.record("a refusal was read as tokens")
            } catch let refusal as ChatGPTLogin.Refusal { #expect(refusal.reason == reason && refusal.status == 400) }
        }
    }
    @Test func aCodeIsTradedAndALoginIsRenewedWithItsOwnRegistration() async throws {
        let granted = try await ChatGPTLogin.exchange(code: "c", verifier: "v", client: "app_1", redirect: "http://127.0.0.1:1455/auth/callback") { address, fields in
            #expect(address == "https://auth.openai.com/api/accounts/oauth/token" && fields["grant_type"] == "authorization_code")
            #expect(fields["code"] == "c" && fields["code_verifier"] == "v" && fields["client_id"] == "app_1" && fields["resource"] == "https://api.openai.com/v1")
            return (200, Data(#"{"access_token":"a","refresh_token":"r","id_token":"i"}"#.utf8))
        }
        #expect(granted.life == 3_600 && granted.scopes == nil)
        let next = try await ChatGPTLogin.renewed(saved, post: { _, fields in
            #expect(fields == ["grant_type": "refresh_token", "client_id": "app_1", "refresh_token": "r1", "resource": "https://api.openai.com/v1"])
            return (200, Data(#"{"access_token":"a2","refresh_token":"r2","expires_in":120}"#.utf8))
        }, now: 1_000)
        // The token that renews is replaced each time, and what the reply leaves out is kept.
        #expect(next == ChatGPTLogin.Saved(access: "a2", refresh: "r2", client: "app_1", expires: 1_120, scopes: saved.scopes, identity: "old"))
        await #expect(throws: ChatGPTLogin.Refusal.self) {
            try await ChatGPTLogin.renewed(saved, post: { _, _ in (401, Data(#"{"error":"invalid_grant"}"#.utf8)) })
        }
    }
    /// The way back is a button on the notice, and a service that is only down does not count as an expired login.
    @Test func anExpiredLoginOffersANewOneAndAnOutageDoesNot() {
        for status in [400, 401, 403] { #expect(ChatGPTLogin.trouble(.init(reason: "invalid_grant", status: status)) == ChatGPTLogin.ended) }
        #expect(ChatGPTLogin.ended.title == "ChatGPT login expired" && ChatGPTLogin.ended.detail == "Log in again." && ChatGPTLogin.ended.fix == .models)
        for status in [429, 500, 503] { #expect(ChatGPTLogin.trouble(.init(reason: "server_error", status: status)).transient) }
    }
    @Test func aLoginMeantForSomethingElseIsTurnedAway() throws {
        let good: [String: Any] = ["iss": "https://auth.openai.com", "aud": ["app_1"], "nonce": "n", "exp": 2_000, "sub": "user-1"]
        #expect(try ChatGPTLogin.subject(of: identity(good), client: "app_1", nonce: "n", now: 1_000) == "user-1")
        #expect(try ChatGPTLogin.subject(of: identity(good.merging(["aud": "app_1"]) { $1 }), client: "app_1", nonce: "n", now: 2_050) == "user-1")
        for change in [["iss": "https://elsewhere.example"], ["aud": ["app_2"]], ["nonce": "other"], ["exp": 900], ["sub": ""]] as [[String: Any]] {
            #expect(throws: Issue.self) { try ChatGPTLogin.subject(of: identity(good.merging(change) { $1 }), client: "app_1", nonce: "n", now: 1_000) }
        }
        #expect(throws: Issue.self) { try ChatGPTLogin.subject(of: "not a token", client: "app_1", nonce: "n", now: 1_000) }
    }
    @Test func skynoobsOwnLoginIsSentAsSkynoobAndAKeyAloneHasAWriter() {
        let token = ChatGPTLogin.token(saved)
        #expect(ChatGPTLogin.agent == "Skynoob" && token?.access == "a1" && token?.planScope == true)
        #expect(token?.base.absoluteString == "https://api.openai.com/v1" && ChatGPTLogin.token(nil) == nil)
        // The same model the login gives, at the one address the OpenRouter key is kept for.
        #expect(DecisionModel.writer.model == "openai/gpt-6.1-terra" && DecisionModel.writer.coordinates == .pixels)
        #expect(ModelStore.account(for: DecisionModel.writer) == "openrouter")
        // The menu says who pays, and never a login that is not there.
        #expect(DecisionModel.payer(signedIn: true, hasKey: true) == "ChatGPT login" && DecisionModel.payer(signedIn: false, hasKey: true) == "Paid through OpenRouter")
        #expect(DecisionModel.payer(signedIn: false, hasKey: false) == nil)
    }
}

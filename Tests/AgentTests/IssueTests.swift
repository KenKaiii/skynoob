import Foundation
import Testing
@testable import Agent

@Suite struct IssueTests {
    @Test func aServicesWordsAreShownAsOneCleanSentenceNeverAsData() {
        #expect(Fault(#"{"error":{"code":402,"message":"Insufficient credits. Add more at https://example.invalid/pay"}}"#).said == "Insufficient credits")
        #expect(Fault(#"data: {"error":{"type":"invalid_request_error","message":"Bad\n  request"}}"#) == {
            var fault = Fault(); fault.code = "invalid_request_error"; fault.said = "Bad request"; return fault
        }())
        #expect(Fault(#"{"error":"unknown field: developer"}"#).said == "unknown field: developer")
        #expect(Fault(#"{"detail":"Not authenticated"}"#).said == "Not authenticated")
        for blob in [#"{"error":{"message":"{\"raw\":1}"}}"#, "<html><body>502 Bad Gateway</body></html>", "", #"{"error":{"message":"[1,2]"}}"#] {
            #expect(Fault(blob).said.isEmpty)
        }
        #expect(Fault.tidy(#"Provider returned error {"code":429,"raw":"x"}"#) == "Provider returned error")
        let long = Fault.tidy(String(repeating: "word ", count: 60))
        #expect(long.count <= 81 && long.hasSuffix("word…"))
    }

    @Test func accountNoticeNamesKeepOlderDiagnosticCommandsWorking() {
        #expect(Issue.sample(named: "account-login") == PlanLogin.ended)
        #expect(Issue.sample(named: "chatgpt-login") == PlanLogin.ended)
        #expect(Issue.samples.filter { $0.name.hasPrefix("account-") }.count == 5)
    }

    @Test func planRefusalsSayWhatToDoAndWhere() {
        let usage = Fix.open("Manage usage", "https://chatgpt.com/settings/usage")
        let limit = GPTBrain.refusal(Fault(#"{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"limit"}}"#), status: 429)
        #expect(limit == Issue("Plan limit reached", advice: "Raise your limit to keep going.", fix: usage))
        // A limit the service does not name is still a usage limit; only one it calls a rate limit is a matter of waiting.
        #expect(GPTBrain.refusal(Fault(), status: 429) == limit)
        #expect(GPTBrain.refusal(Fault(#"{"error":{"code":"rate_limit_exceeded"}}"#), status: 429) == Issue("The model is busy", advice: "Wait a moment and try again."))
        let plan = GPTBrain.refusal(Fault(#"{"error":{"code":"subscription_sharing_user_not_eligible"}}"#), status: 403)
        #expect(plan == Issue("Plan access is off", advice: "Turn it on for this app.", fix: usage))
        #expect(GPTBrain.refusal(Fault(#"{"error":{"code":"model_not_found"}}"#), status: 400).fix == .models)
        #expect(GPTBrain.refusal(Fault(), status: 503).transient && GPTBrain.refusal(Fault(#"{"error":{"code":"subscription_sharing_usage_unavailable"}}"#), status: nil).transient)
        #expect(GPTBrain.refusal(Fault(#"{"error":{"message":"{\"raw\":1}"}}"#), status: 400).errorDescription == "The model couldn’t do that. Try again.")
    }

    @Test func anAddedModelsRefusalsAreReadFromTheStatusAndItsOwnWords() throws {
        let own = try #require(ChatBrain(ModelChoice(name: "Mine", address: "https://example.invalid/v1", model: "m"), key: nil))
        let router = try #require(ChatBrain(ModelChoice(name: "Pick", address: "https://openrouter.ai/api/v1", model: "m"), key: nil))
        #expect(own.refusal(402, Fault()) == Issue("Mine is out of credits", advice: "Add credits to keep going.", fix: .models))
        // Only the one service whose page is known gets a link; nothing is guessed for the rest.
        #expect(router.refusal(402, Fault()).fix == .open("Add credits", "https://openrouter.ai/settings/credits"))
        let quota = #"{"error":{"type":"insufficient_quota","message":"You exceeded your current quota, please check your plan and billing details."}}"#
        #expect(own.refusal(429, Fault(quota)).title == "Mine is out of credits")
        #expect(own.refusal(429, Fault(#"{"error":{"message":"Rate limit reached for requests per minute."}}"#)) == Issue("Mine is busy", advice: "Wait a moment and try again."))
        #expect(own.refusal(404, Fault()).title == "Mine can’t find “m”" && own.refusal(503, Fault()).transient)
        #expect(own.refusal(400, Fault()).errorDescription == "Mine couldn’t do that. Try again.")
        #expect(own.refusal(400, Fault(#"{"error":{"message":"No image input."}}"#)).detail == "It said: “No image input”.")
    }

    @Test func aPickersFailuresPointAtTheOwnersOpenRouterAccount() {
        #expect(DecisionBrain.issue(.credits, model: "Jev") == Issue("OpenRouter is out of credits", advice: "Add credits to keep going.",
                                                                     fix: .open("Add credits", "https://openrouter.ai/settings/credits")))
        #expect(DecisionBrain.issue(.key, model: "Jev").fix == .models && DecisionBrain.issue(.connection, model: "Jev").transient)
    }

    @Test func anOlderOneLineMessageStillShowsAsATitleAndWhatToDo() {
        let old = Issue("Login expired · log in again")
        #expect(old.title == "Login expired" && old.detail == "Log in again." && old.message == "Login expired · log in again")
        let plain = Issue("Stopped")
        #expect(plain.title == "Stopped" && plain.detail.isEmpty && plain.errorDescription == "Stopped")
        // Every notice stays short enough to take in at a glance.
        for sample in Issue.samples where sample.name != "model-said" {
            #expect(sample.issue.detail.count <= 40 && !(sample.issue.errorDescription ?? "").contains("{"), "\(sample.name)")
        }
    }
}

struct KeyCheckTests {
    @Test func onlyAClearNoCountsAgainstAKey() {
        func verdict(_ status: Int?, _ body: String = "") -> DecisionFailure? { OpenRouterKey.verdict(status, Data(body.utf8)) }
        #expect(verdict(401) == .key && verdict(403) == .key)
        #expect(verdict(nil) == .connection)
        #expect(verdict(503) == nil && verdict(429) == nil)
        #expect(verdict(200, #"{"data":{"limit_remaining":null}}"#) == nil)
        #expect(verdict(200, #"{"data":{"limit_remaining":3.5}}"#) == nil)
        #expect(verdict(200, #"{"data":{"limit_remaining":0}}"#) == .credits)
        #expect(verdict(200, "not json") == nil)
    }
}

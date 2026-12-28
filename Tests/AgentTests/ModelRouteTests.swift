@testable import Agent
import Foundation
import Testing

/// OpenRouter charges for use: it is only ever a choice the owner confirmed, whatever else goes away.
@Suite struct ModelRouteTests {
    /// What is saved, opened again as after a restart.
    private final class Saved {
        private let name = "test.route.\(UUID())"
        var store: UserDefaults { UserDefaults(suiteName: name) ?? .standard }
        var pick: String { store.string(forKey: "brain") ?? "gpt" }
        var picker: String? { store.string(forKey: "picker") }
        func route(added: Bool = false, signedIn: Bool = false, hasKey: Bool = true) -> ModelRoute { .to(pick, added: added, signedIn: signedIn, hasKey: hasKey) }
        deinit { UserDefaults.standard.removePersistentDomain(forName: name) }
    }
    private func stopped(_ route: ModelRoute) -> Agent.Issue? { if case .stopped(let issue) = route { issue } else { nil } }

    /// Expired, logged out and a Keychain that cannot be read all look the same: no login.
    @Test(arguments: [nil, "gpt", "jev", "clef-flash", "model:Gone", "something else"] as [String?])
    func aLoginThatIsGoneNeverBecomesAPaidRoute(_ pick: String?) throws {
        let saved = Saved()
        if let pick { saved.store.set(pick, forKey: "brain") }
        #expect(saved.route(signedIn: true) == .login)
        for _ in 0..<3 {
            let issue = try #require(stopped(saved.route()))
            #expect(issue.fix == .models && !issue.advice.isEmpty && issue.advice.contains(/log in/.ignoresCase()))
        }
        #expect(saved.pick == pick ?? "gpt")
    }

    @Test func aDecisionModelLeftOnDoesNotOpenAPaidRoute() {
        let saved = Saved()
        saved.store.set("jev", forKey: "picker")
        #expect(saved.route(signedIn: true) == .login && !saved.route().works)
    }

    @Test func stoppingSaysWhyAndWhatToDo() throws {
        let ended = try #require(stopped(.to("gpt", added: false, signedIn: false, hasKey: true)))
        #expect(ended.title == "Not logged in to ChatGPT" && ended.detail.contains("OpenRouter costs money"))
        #expect(stopped(.to("gpt", added: false, signedIn: false, hasKey: false))?.title == "No model is connected")
        #expect(stopped(.to("model:Haiku", added: false, signedIn: false, hasKey: true))?.title == "Haiku can’t be used")
        #expect(stopped(.to(ModelRoute.paid, added: false, signedIn: false, hasKey: false))?.title == "The OpenRouter key is missing")
    }

    @Test func whatWasAgreedToLastsAcrossRestartsUntilTheNextLogin() {
        let saved = Saved()
        ModelRoute.choose(ModelRoute.paid, in: saved.store)
        #expect(saved.route() == .openRouter && saved.route() == .openRouter)
        // A login is used as soon as there is one, and ends the agreement: when it expires, Skynoob asks again.
        #expect(saved.route(signedIn: true) == .login)
        ModelRoute.loggedIn(in: saved.store)
        #expect(saved.pick == "gpt" && saved.route(signedIn: true) == .login && !saved.route().works)
    }

    @Test func aLoginLeavesOtherChoicesAlone() {
        let saved = Saved()
        for pick in ["model:Haiku", "gpt", "jev"] {
            saved.store.set(pick, forKey: "brain")
            ModelRoute.loggedIn(in: saved.store)
            #expect(saved.pick == pick)
        }
    }

    @Test func anAddedModelThatGoesAwayDoesNotFallBackToAPaidOne() {
        let saved = Saved()
        ModelRoute.choose(ModelRoute.paid, in: saved.store)
        ModelRoute.choose("model:Haiku", in: saved.store)
        #expect(saved.route(added: true) == .added && saved.route(added: true, signedIn: true) == .added)
        // Its key or its entry is gone; then it is removed in the menu. What was agreed to before it does not come back.
        #expect(!saved.route().works && saved.route(signedIn: true) == .login)
        ModelRoute.choose("gpt", in: saved.store)
        #expect(!saved.route().works)
    }

    @Test func aKeyEnteredInTheSetupIsAgreedToOnlyWithoutALogin() {
        let alone = Saved(), beside = Saved(), older = Saved()
        ModelRoute.useKey(in: alone.store, signedIn: false)
        #expect(alone.route() == .openRouter && alone.picker == "jev")
        ModelRoute.useKey(in: beside.store, signedIn: true)
        #expect(beside.pick == "gpt" && beside.picker == "jev" && beside.route(signedIn: true) == .login && !beside.route().works)
        older.store.set("clef-flash", forKey: "brain")
        ModelRoute.useKey(in: older.store, signedIn: false)
        #expect(older.route() == .openRouter && older.picker == "clef-flash")
    }

    @Test func choosingAModelKeepsAnOlderPicker() {
        let saved = Saved()
        saved.store.set("clef-flash", forKey: "brain")
        ModelRoute.choose("model:Haiku", in: saved.store)
        #expect(saved.pick == "model:Haiku" && saved.picker == "clef-flash")
    }

    @Test func addedModelsThatChargeOpenRouterAreKnownByTheirAddress() {
        func paid(_ address: String) -> Bool { ModelChoice(name: "a", address: address, model: "b").throughOpenRouter }
        #expect(paid("https://openrouter.ai/api/v1") && paid("https://OpenRouter.ai/api/v1/") && paid("https://eu.openrouter.ai/api/v1"))
        #expect(!paid("http://localhost:11434/v1") && !paid("https://notopenrouter.ai/v1") && !paid("https://example.com/openrouter.ai"))
    }
}

import Foundation

/// How a request reaches a model. OpenRouter charges for use, so it is only ever a choice the owner has confirmed and never what is left
/// when a plan login ends, is logged out or cannot be read.
package enum ModelRoute: Equatable, Sendable {
    case login, added, openRouter, stopped(Issue)

    /// The stored choice of GPT through OpenRouter. Saved only once the owner has agreed to pay, and gone with the next plan login.
    package static let paid = "openrouter"
    private static let key = "brain", pickerKey = "picker"

    /// `added` says whether a model the owner added is chosen and can be reached.
    package static func to(_ pick: String, added: Bool, signedIn: Bool, hasKey: Bool) -> Self {
        if added { return .added }
        if signedIn { return .login }
        if pick == paid, hasKey { return .openRouter }
        if pick.hasPrefix("model:") {
            let advice = "It was removed or its key is missing. Choose another model or log in."
            return .stopped(Issue("\(pick.dropFirst(6)) can’t be used", advice: advice, fix: .models))
        }
        if pick == paid { return .stopped(Issue("The OpenRouter key is missing", advice: "Add it again or log in.", fix: .models)) }
        guard hasKey else { return .stopped(Issue("No model is connected", advice: "Log in to use your plan or add an OpenRouter key.", fix: .models)) }
        let advice = "Log in again or choose another model. OpenRouter costs money, so it is used only if you choose it."
        return .stopped(Issue("Not logged in", advice: advice, fix: .models))
    }
    package var works: Bool { if case .stopped = self { false } else { true } }

    /// An older stored choice named the picker as the model. Split it in two before either is changed, so choosing a model keeps the picker.
    private static func separate(in store: UserDefaults) {
        guard let old = store.string(forKey: key), DecisionModel(rawValue: old) != nil else { return }
        if store.string(forKey: pickerKey) == nil { store.set(old, forKey: pickerKey) }
        store.set("gpt", forKey: key)
    }
    package static func choose(_ pick: String, in store: UserDefaults) {
        separate(in: store)
        store.set(pick, forKey: key)
    }
    package static func setPicker(_ model: DecisionModel?, in store: UserDefaults) {
        separate(in: store)
        if let model { store.set(model.rawValue, forKey: pickerKey) }
        else { store.removeObject(forKey: pickerKey) }
    }
    package static func confirmSetup(_ displayed: SetupAccounts, current: SetupAccounts, in store: UserDefaults) -> Bool {
        guard displayed == current, current != .none else { return false }
        if current == .openRouter { return true }
        choose("gpt", in: store)
        // A temporarily unreadable key must not reactivate a paid picker after “Use my plan only”.
        if current == .plan { setPicker(nil, in: store) }
        return true
    }
    // Tests may finish in any order. Only the last request can change the active writer.
    package struct Selection {
        private var pending: UUID?
        package init() {}
        package mutating func beginTest() -> UUID {
            let id = UUID()
            pending = id
            return id
        }
        package mutating func keepCurrent() { pending = nil }
        @discardableResult package mutating func choose(_ pick: String, after test: UUID? = nil, in store: UserDefaults) -> Bool {
            if let test, test != pending { return false }
            pending = nil
            ModelRoute.choose(pick, in: store)
            return true
        }
    }

    /// A key entered in the setup, where it is said to cost money: the decision model is on, and OpenRouter writes too when there is no login.
    package static func useKey(in store: UserDefaults, signedIn: Bool) {
        choose(signedIn ? "gpt" : paid, in: store)
        if store.string(forKey: pickerKey) == nil { store.set(DecisionModel.jev.rawValue, forKey: pickerKey) }
    }
    /// With a plan login in use the agreement to pay is over, so that the login ending later stops Skynoob instead of charging for it.
    package static func loggedIn(in store: UserDefaults) {
        if store.string(forKey: key) == paid { store.set("gpt", forKey: key) }
    }
}

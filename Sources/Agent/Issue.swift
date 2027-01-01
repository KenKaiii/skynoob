import Foundation

/// Where the owner can put a failure right. A notice shows it as its one button.
package enum Fix: Equatable, Sendable {
    /// The button's words and the page or settings pane it opens. Only addresses written in this app, never one a service sent.
    case open(String, String)
    /// A page of Skynoob's own menu.
    case models, settings
}

/// Something that went wrong, said for the owner as plainly as it can be: what happened, one short thing to do, and where to do it.
package struct Issue: LocalizedError, Equatable, Sendable {
    package static let screenOff = Issue("Screen Recording is off", advice: "Turn on Skynoob in System Settings.", fix: .open("Open Settings", Doors.screen))
    package let message: String
    let transient: Bool
    package let advice: String
    package let fix: Fix?
    package init(_ message: String, transient: Bool = false, advice: String = "", fix: Fix? = nil) {
        self.message = message; self.transient = transient; self.advice = advice; self.fix = fix
    }
    package var errorDescription: String? {
        guard !advice.isEmpty else { return message }
        return message + (message.last.map { ".!?…".contains($0) } == true ? " " : ". ") + advice
    }
    /// The first line of a notice. An older message keeps both halves in one string, joined by a raised dot; only its first half is the title.
    package var title: String { halves.0 }
    /// What to do about it, as sentences.
    package var detail: String { halves.1 }
    private var halves: (String, String) {
        guard advice.isEmpty, let dot = message.range(of: " · ") else { return (message, advice) }
        let rest = message[dot.upperBound...].replacingOccurrences(of: " · ", with: ". ")
        let ended = rest.last.map { ".!?…".contains($0) } == true ? rest : rest + "."
        return (String(message[..<dot.lowerBound]), ended.prefix(1).uppercased() + ended.dropFirst())
    }
}

/// Where the two built-in services send their owners when an account needs attention.
package enum Doors {
    package static let planUsage = "https://chatgpt.com/settings/usage"
    package static let openRouterCredits = "https://openrouter.ai/settings/credits"
    package static let openRouterKeys = "https://openrouter.ai/settings/keys"
    package static let guide = UpdateFeed.project + "#get-started", privacyPage = UpdateFeed.project + "/blob/main/PRIVACY.md"
    /// A new report on the project's page with the versions already in it.
    package static func report(version: String, system: String) -> String {
        var page = URLComponents(string: UpdateFeed.project + "/issues/new")
        page?.queryItems = [URLQueryItem(name: "body", value: "<!-- Anyone can read this. Leave out anything personal. -->\nWhat happened:\n\n\nWhat you expected:\n\n\nSkynoob \(version) · macOS \(system)")]
        return page?.string ?? UpdateFeed.project + "/issues"
    }
    private static let privacy = "x-apple.systempreferences:com.apple.preference.security?Privacy_"
    package static let screen = privacy + "ScreenCapture", control = privacy + "Accessibility", microphone = privacy + "Microphone"
}

/// What a service said when it turned a request down, read without knowing which service it is.
struct Fault: Equatable {
    /// Its own short names for the failure, lowercased: the code and the type when it gives both.
    var code = ""
    /// Its sentence for people, tidied. Empty when it sent none, or sent markup or data instead of words.
    var said = ""
    /// The part of the request it objected to, when it names one.
    var part = ""

    init() {}
    /// From a reply's body, whether that is the object alone or one line of a stream.
    init(_ body: String) {
        guard let open = body.firstIndex(of: "{"), let close = body.lastIndex(of: "}"), open < close,
              let root = try? JSONSerialization.jsonObject(with: Data(body[open...close].utf8)) as? [String: Any] else { self.init(); return }
        self.init(root)
    }
    init(_ root: [String: Any]) {
        let inner = root["error"] ?? root["detail"] ?? root
        if let text = inner as? String { said = Self.tidy(text); return }
        guard let info = inner as? [String: Any] else { return }
        let names = [info["code"], info["type"]].compactMap { name -> String? in
            if let text = name as? String { return text }
            return (name as? Int).map { String($0) }
        }
        code = names.joined(separator: " ").lowercased()
        said = Self.tidy(info["message"] as? String ?? "")
        part = info["param"] as? String ?? ""
    }

    /// A service's sentence made fit to show: one line, its first sentence, no data or markup, and not long.
    static func tidy(_ text: String) -> String {
        var line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = line.first, !"{[<".contains(first), line.contains(where: \.isLetter) else { return "" }
        if let data = line.firstIndex(of: "{") { line = String(line[..<data]) }
        if let stop = line.range(of: #"[.!?](?= )"#, options: .regularExpression), line.distance(from: line.startIndex, to: stop.lowerBound) >= 12 {
            line = String(line[..<stop.lowerBound])
        }
        var cut = false
        if line.count > 80 {
            let head = line.prefix(80)
            line = String(head[..<(head.lastIndex(of: " ") ?? head.endIndex)])
            cut = true
        }
        while let last = line.last, ".!?:;,- ".contains(last) { line.removeLast() }
        return line.isEmpty ? "" : line + (cut ? "…" : "")
    }
    /// Whether it is the asked-for speed that was turned down.
    var tier: Bool { part == "service_tier" || said.contains("service_tier") }
    /// Whether the refusal is about money: the account has no credit or paid quota left, rather than being asked to slow down.
    var unpaid: Bool {
        let text = code + " " + said.lowercased()
        return ["insufficient", "credit", "billing", "balance", "payment"].contains { text.contains($0) }
    }
}

extension Issue {
    package static func sample(named name: String) -> Issue? {
        // Keep accepting the old diagnostic flags without advertising them.
        let old = "chatgpt-"
        let key = name.hasPrefix(old) ? "account-" + name.dropFirst(old.count) : name
        return samples.first { $0.name == key }?.issue
    }

    /// Each kind of failure as the owner would see it, made from the reply a service sends for it, so a notice can be looked at without causing the failure.
    package static var samples: [(name: String, issue: Issue)] {
        func chat(_ name: String, _ address: String, _ status: Int, _ body: String) -> Issue? {
            ChatBrain(ModelChoice(name: name, address: address, model: "vision-1"), key: nil)?.refusal(status, Fault(body))
        }
        let limit = #"{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"The usage limit has been reached"}}"#
        let plan = #"{"error":{"code":"subscription_sharing_user_not_eligible","message":"Not eligible"}}"#
        let credit = #"{"error":{"code":402,"message":"Insufficient credits. Add more to continue."}}"#
        let wordy = #"{"error":{"type":"invalid_request_error","message":"This model does not support image input, so the picture in this request could not be read by it at all and nothing further was attempted. Choose a model with vision."}}"#
        let made: [(String, Issue?)] = [
            ("account-limit", GPTBrain.refusal(Fault(limit), status: 429)),
            ("account-plan", GPTBrain.refusal(Fault(plan), status: 403)),
            ("account-login", Issue(PlanLogin.expired, fix: .models)),
            ("account-model", GPTBrain.refusal(Fault(), status: 404)),
            ("account-down", GPTBrain.refusal(Fault(), status: 503)),
            ("openrouter-credits", DecisionBrain.issue(.credits, model: "Jev")),
            ("openrouter-key", DecisionBrain.issue(.key, model: "Jev")),
            ("openrouter-busy", DecisionBrain.issue(.busy, model: "Jev")),
            ("model-credits", chat("Router pick", "https://openrouter.ai/api/v1", 402, credit)),
            ("model-key", chat("My model", "https://example.com/v1", 401, #"{"error":{"message":"Invalid API key."}}"#)),
            ("plain-line", Issue("Saved sessions unavailable. Using a temporary session.")),
            ("model-said", chat("A model with a fairly long name", "https://example.com/v1", 400, wordy))
        ]
        return made.compactMap { name, issue in issue.map { (name, $0) } }
    }
}

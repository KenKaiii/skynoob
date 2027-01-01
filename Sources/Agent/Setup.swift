import Foundation

/// The first-run setup, one step at a time. `practice` is the only step that touches the model.
package enum SetupStep: String, Sendable, CaseIterable {
    case welcome, access, model, practice, ready

    package var next: Self? { Self.allCases.firstIndex(of: self).flatMap { Self.allCases.indices.contains($0 + 1) ? Self.allCases[$0 + 1] : nil } }
    // Dev opens the menu bar directly unless permissions need attention. The tour is available via --setup.
    package static func accessOnly(bundle: String?, onboarded: Bool) -> Bool { bundle == Place.built || onboarded }

    /// Where an ordinary launch opens the setup; nil when there is nothing left to ask. Someone who finished it before comes back to one step only.
    /// `returning` holds from that step's opening until its Continue: Screen Recording restarts the app, with the Mac's second question and the microphone still to come.
    package static func opening(onboarded: Bool, allowed: Bool, returning: Bool, saved: String?) -> Self? {
        onboarded ? (allowed && !returning ? nil : .access) : resuming(saved)
    }
    /// A setup interrupted by the Mac asking for a restart picks up where it was, never past the step that needs a model.
    package static func resuming(_ saved: String?) -> Self {
        guard let saved, let step = Self(rawValue: saved) else { return .welcome }
        return step == .practice || step == .ready ? .model : step
    }
}

package enum SetupAccounts: Sendable {
    case none, plan, openRouter, both

    package init(signedIn: Bool, hasKey: Bool, pick: String, picker: String?) {
        // A saved key alone is not permission to use a paid decision model.
        if signedIn {
            let decision = DecisionModel.selected(pick, picker: picker, hasKey: hasKey, signedIn: true)
            self = decision == nil ? .plan : .both
        } else {
            self = ModelRoute.to(pick, added: false, signedIn: false, hasKey: hasKey) == .openRouter ? .openRouter : .none
        }
    }

    package var usesKey: Bool { self == .openRouter || self == .both }
    package var action: String {
        switch self {
        case .none: "Continue"
        case .plan: "Use my plan only"
        case .openRouter: "Use OpenRouter only"
        case .both: "Continue with both"
        }
    }
}

/// The one request a new owner tries during setup, by the owner's instruction: one button sends it, and there is nothing to type or say there,
/// so it cannot become a different request. It is carried out by the real agent in the setup's own practice window.
package enum PracticePhrase {
    package static let request = "Put lunch with Sam on Friday at noon"
    /// What the agent is given: the same request, that it is meant for the practice window and not the owner's real calendar,
    /// and how that window takes an event, so a first try on a new Mac does not hang on a guess.
    package static let order = request + " in the small calendar window that is open on screen: press the empty Friday 12 slot, type Lunch with Sam, then press Return"
}

/// What the practice calendar says happened in it, one line at a time on its standard output.
package enum PracticeNews: Equatable, Sendable {
    case ready
    case draft(day: Int, hour: Int)
    case event(title: String, day: Int, hour: Int)

    package static let days = ["Mon", "Tue", "Wed", "Thu", "Fri"], hours = ["11", "12", "1", "2"]
    package var line: String {
        switch self {
        case .ready: "ready"
        case .draft(let day, let hour): "draft\t\(day)\t\(hour)"
        case .event(let title, let day, let hour): "event\t\(day)\t\(hour)\t\(title)"
        }
    }
    package init?(_ line: String) {
        let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        switch parts.first {
        case "ready" where parts.count == 1: self = .ready
        case "draft":
            guard parts.count == 3, let day = Int(parts[1]), let hour = Int(parts[2]) else { return nil }
            self = .draft(day: day, hour: hour)
        case "event":
            guard parts.count == 4, let day = Int(parts[1]), let hour = Int(parts[2]) else { return nil }
            self = .event(title: parts[3], day: day, hour: hour)
        default: return nil
        }
    }
    /// The practice is done when lunch with Sam stands on Friday at noon.
    package var done: Bool {
        guard case .event(let title, 4, 1) = self else { return false }
        let name = title.lowercased()
        return name.contains("lunch") && name.contains("sam")
    }
}

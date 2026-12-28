import Foundation
import Speech

package struct DictationSettings: Sendable, Equatable {
    private static let key = "dictation"
    package static let limit = 100
    /// The speech language picked, such as "fr-CA". Empty follows the Mac.
    package var accent: String
    package let phrases: [String]

    package init(defaults: UserDefaults = .standard) {
        let saved = defaults.dictionary(forKey: Self.key)
        accent = saved?["accent"] as? String ?? ""
        let spoken = accent.isEmpty ? Locale.current : Locale(identifier: accent)
        phrases = saved?["phrases"] as? [String] ?? (spoken.language.languageCode == .english ? Self.starters : [])
    }
    private static let starters = [
        "double click", "right click", "scroll up", "scroll down", "select all", "clipboard",
        "screenshot", "sidebar", "toolbar", "text field", "checkbox", "drop-down",
        "X profile", "my X profile", "profile banner", "profile photo", "new tab", "memes"
    ]

    package init(vocabulary: String) throws {
        var seen = Set<String>(), unique = [String]()
        for line in vocabulary.split(whereSeparator: \.isNewline) {
            let phrase = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !phrase.isEmpty, seen.insert(phrase.lowercased()).inserted else { continue }
            guard phrase.count <= 80 else { throw Issue("Use at most 80 characters per phrase.") }
            guard unique.count < Self.limit else { throw Issue("Use at most \(Self.limit) different phrases.") }
            unique.append(phrase)
        }
        accent = ""; phrases = unique
    }

    package func save(to defaults: UserDefaults = .standard) {
        var saved = defaults.dictionary(forKey: Self.key) ?? [:]
        // A list nobody changed is not kept, so the English one goes when another language is picked and is back with English.
        let changed = saved["phrases"] != nil || phrases != DictationSettings(defaults: defaults).phrases
        saved["phrases"] = changed && phrases != Self.starters ? phrases : nil
        saved["accent"] = accent
        defaults.set(saved, forKey: Self.key)
    }

    /// The owner's own phrases first, then the words on the screen. A cleared list means no hints at all, as its window says.
    func hints(_ screen: [String]) -> [String] {
        guard !phrases.isEmpty else { return [] }
        var seen = Set<String>()
        return Array((phrases + screen).filter { seen.insert($0.lowercased()).inserted }.prefix(Self.limit))
    }
    func apply(to analyzer: SpeechAnalyzer, screen: [String] = []) async throws {
        let all = hints(screen)
        guard !all.isEmpty else { return }
        let context = AnalysisContext()
        context.contextualStrings[.general] = all
        try await analyzer.setContext(context)
    }
}

package struct TranscriptPreview {
    private var previous: Range<Double>?
    private var words = [Substring]()
    private var shown = ""

    package init() {}

    package mutating func update(_ revision: Revision) -> String? {
        if revision.settled {
            self = TranscriptPreview()
            return revision.heard
        }
        let current = revision.heard.split(whereSeparator: \.isWhitespace)
        defer { previous = revision.range; words = current }
        guard let previous, previous.overlaps(revision.range) else { shown = ""; return nil }
        // Apple can send a burst of rewrites of the very same audio buffer.
        guard revision.range.upperBound > previous.upperBound else { return nil }
        let prefix = zip(words, current).prefix { $0.lowercased() == $1.lowercased() }.map(\.1).joined(separator: " ")
        guard !prefix.isEmpty, shown.caseInsensitiveCompare(prefix) != .orderedSame else { return nil }
        shown = prefix
        return prefix
    }
}

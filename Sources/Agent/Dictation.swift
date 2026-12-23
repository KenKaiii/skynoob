import Foundation
import Speech

package struct DictationSettings: Sendable, Equatable {
    private static let key = "dictation"
    package static let limit = 100
    package var accent: String
    package let phrases: [String]

    package init(defaults: UserDefaults = .standard) {
        let saved = defaults.dictionary(forKey: Self.key)
        accent = saved?["accent"] as? String ?? ""
        let english = Locale.current.language.languageCode == .english
        phrases = saved?["phrases"] as? [String] ?? (english ? [
            "double click", "right click", "scroll up", "scroll down", "select all", "clipboard",
            "screenshot", "sidebar", "toolbar", "text field", "checkbox", "drop-down",
            "X profile", "my X profile", "profile banner", "profile photo", "new tab", "memes"
        ] : [])
    }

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
        defaults.set(["accent": accent, "phrases": phrases], forKey: Self.key)
    }

    package static func installedAccents() async -> [Locale] {
        // The same accent must work for dictation and the parallel stop listener.
        let signals = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        return await DictationTranscriber.installedLocales.filter {
            $0.language.languageCode == Locale.current.language.languageCode && signals.contains($0.identifier(.bcp47))
        }.sorted { $0.identifier < $1.identifier }
    }

    package static func automatic(in installed: [Locale], system: Locale = .current) -> Locale {
        // The Mac's region can differ from the region in its preferred language.
        let matches = installed.filter { $0.language.languageCode == system.language.languageCode }
        return matches.first { $0.region == system.region } ?? matches.first { $0.region == system.language.region } ?? system
    }

    func locale(in installed: [Locale], system: Locale = .current) -> Locale {
        installed.first { $0.identifier(.bcp47) == accent } ?? Self.automatic(in: installed, system: system)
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

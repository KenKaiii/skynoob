import AppKit

/// The words on the screen, for the Mac's dictation engine, so a name is heard the way it is written: “X profile”, not “ex profile”.
/// They are used on this Mac only. Words from the screens before are kept behind the newest: people name the page they are about to go back to.
package struct Vocabulary: Sendable {
    static let limit = 80
    private(set) package var words = [String]()
    package init() {}

    /// Reads the windows in front and says whether anything is new.
    package mutating func look(wide: Bool = true) async -> Bool {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, display = CGDisplayBounds(Eyes.display())
        let windows = WindowKey.marked(WindowKey.desktop(), apps: [front], display: display)
        let controls = await WindowControls.visible(front: front, target: nil, windows: windows, display: display, wide: wide)
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        return add(Self.phrases(controls.flatMap { [$0.title] + $0.items.map(\.name) } + apps))
    }
    mutating func add(_ fresh: [String]) -> Bool {
        let before = words
        var seen = Set<String>()
        words = Array((fresh + words).filter { seen.insert($0.lowercased()).inserted }.prefix(Self.limit))
        return Set(before) != Set(words)
    }

    /// Short names as they would be said. Sentences, addresses, numbers and cut-off labels are no use to a recogniser.
    static func phrases(_ labels: [String]) -> [String] {
        var seen = Set<String>()
        return labels.flatMap { label in
            [" - ", " – ", " — ", " | ", " · ", " • ", " / ", ": "].reduce([label]) { parts, mark in parts.flatMap { $0.components(separatedBy: mark) } }
        }.compactMap { part in
            guard !part.contains("…"), !part.hasSuffix("...") else { return nil }
            // Counts and handles in brackets are not said: “(3) Ken Kai (@name)”.
            let text = part.replacing(/\([^)]*\)/, with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces))
            guard (2...36).contains(text.count), text.split(separator: " ").count <= 4, !text.contains("://"), !text.contains("@"),
                  !text.contains("/"), text.count(where: { $0.isLetter || $0 == " " }) * 5 >= text.count * 4, text.contains(where: \.isLetter),
                  seen.insert(text.lowercased()).inserted else { return nil }
            return text
        }
    }

    /// What is in front, cheap to ask: when it changes, the words on it have changed too.
    package static func scene() -> String {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let row = WindowKey.listed().first { $0[kCGWindowOwnerPID as String] as? pid_t == front && $0[kCGWindowLayer as String] as? Int == 0 }
        return "\(front ?? 0) \(row?[kCGWindowNumber as String] as? Int ?? 0) \(row?[kCGWindowName as String] as? String ?? "")"
    }
}

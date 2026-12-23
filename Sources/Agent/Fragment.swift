import Foundation

package struct Fragment: Sendable {
    let start: Double
    let end: Double
    let text: String
    let final: Bool
}

package struct Revision: Sendable {
    let range: Range<Double>
    let words: [Fragment]
    var transcript: Fragment?
}

enum Interruption: String {
    case wait, stop, cancel
    init?(_ text: String) {
        self.init(rawValue: text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)))
    }
}

extension String {
    var tokens: [String] { lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    /// What was said after `earlier`, or all of it when the words before have changed too. Nil when nothing was added.
    func beyond(_ earlier: String) -> String? {
        let known = earlier.tokens, all = tokens
        guard all != known else { return nil }
        guard !known.isEmpty, all.count > known.count, all.starts(with: known) else { return self }
        var left = known.count, at = startIndex
        while left > 0, at < endIndex {
            guard let start = self[at...].firstIndex(where: { $0.isLetter || $0.isNumber }) else { break }
            at = self[start...].firstIndex { !$0.isLetter && !$0.isNumber } ?? endIndex
            left -= 1
        }
        return String(self[at...].drop { !$0.isLetter && !$0.isNumber })
    }
    func mentions(_ name: String) -> Bool {
        let target = name.tokens
        return !target.isEmpty && tokens.indices.contains { tokens[$0...].starts(with: target) }
    }
}

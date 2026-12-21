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
    func mentions(_ name: String) -> Bool {
        let target = name.tokens
        return !target.isEmpty && tokens.indices.contains { tokens[$0...].starts(with: target) }
    }
}

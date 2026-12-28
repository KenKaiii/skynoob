import ApplicationServices
import Foundation

/// Where typing began in a field, so that what arrived there can be read back: macOS may correct a word, and a busy app can lose a letter.
@MainActor struct Proof {
    enum Verdict: Equatable { case same, arriving, differs }
    private let app: AXUIElement, field: AXUIElement, start: Int, focused: Bool

    /// Nil for a password field, and for anything that does not say where its caret is. An app in the background may not say what has
    /// its focus: then it is the text field last clicked there.
    init?(in pid: pid_t, clicked point: CGPoint? = nil) {
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        let focus: AXUIElement? = app.attr(kAXFocusedUIElementAttribute)
        guard let field = focus ?? point.flatMap({ [app] in Self.field(at: $0, in: app) }) else { return nil }
        AXUIElementSetMessagingTimeout(field, 0.1)
        guard Reach.text(field, kAXSubroleAttribute) != kAXSecureTextFieldSubrole, let caret = Self.caret(field) else { return nil }
        self.field = field; start = caret; focused = focus != nil
    }
    private static func field(at point: CGPoint, in app: AXUIElement) -> AXUIElement? {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &found) == .success else { return nil }
        for _ in 0..<6 {
            guard let part = found else { return nil }
            if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(Reach.text(part, kAXRoleAttribute)) { return part }
            found = part.attr(kAXParentAttribute)
        }
        return nil
    }
    private static func caret(_ field: AXUIElement) -> Int? {
        var range = CFRange()
        guard let value: AXValue = field.attr(kAXSelectedTextRangeAttribute), AXValueGetValue(value, .cfRange, &range) else { return nil }
        return range.location
    }
    /// What stands between there and the caret now; a suggestion the field added is selected and lies after it.
    private var reading: String? {
        if focused {
            guard let now: AXUIElement = app.attr(kAXFocusedUIElementAttribute), CFEqual(now, field) else { return nil }
        }
        guard let end = Self.caret(field), end > start else { return nil }
        var range = CFRange(location: start, length: end - start), found: CFTypeRef?
        guard let value = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString, value, &found) == .success else { return nil }
        return found as? String
    }
    /// The words alone count: fields set quotes, dashes, spaces and capitals their own way, and group the digits of a number.
    nonisolated static func compare(_ text: String, _ reading: String) -> Verdict {
        let wanted = text.lowercased().filter { $0.isLetter || $0.isNumber }, found = reading.lowercased().filter { $0.isLetter || $0.isNumber }
        return found.hasPrefix(wanted) ? .same : wanted.hasPrefix(found) ? .arriving : .differs
    }
    /// The first place where the two part, with the words around it: a long message looks right at its beginning.
    nonisolated static func slip(_ text: String, _ reading: String) -> String {
        func letters(_ text: String) -> [(place: String.Index, letter: String)] {
            text.indices.filter { text[$0].isLetter || text[$0].isNumber }.map { ($0, text[$0].lowercased()) }
        }
        let wanted = letters(text), found = letters(reading)
        let same = zip(wanted, found).prefix { $0.letter == $1.letter }.count
        func around(_ text: String, _ letters: [(place: String.Index, letter: String)]) -> String {
            let place = same < letters.count ? letters[same].place : text.endIndex
            let start = text.index(place, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(place, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
            return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
        }
        return "the field now reads “\(around(reading, found))” where “\(around(text, wanted))” was typed"
    }
    /// What the field reads instead of `text`, once it has rested on that. Nil when it is right or cannot be told.
    func differs(from text: String) async -> String? { await Self.settle(text) { reading } }

    /// Waits for as long as the text is still coming in: a web page takes its letters one by one and a click overtakes those in the queue,
    /// so a message was sent with its end missing. Text that stops short is given back as it stands.
    static func settle(_ text: String, rest: Double? = nil, most: Double = 15, _ reading: () -> String?) async -> String? {
        // A return may have sent it and a tab moved on: what is there then is something else, so only its coming in is waited for.
        let moves = text.contains { $0.isNewline || $0 == "\t" }
        let began = Marks.now, count = text.count
        var last = "", since = began
        while !Task.isCancelled {
            let now = reading(), clock = Marks.now
            // An app too busy to answer says nothing for a moment.
            if let now, now != last { last = now; since = clock }
            switch now.map({ compare(text, $0) }) ?? .arriving {
            case .same: return nil
            case .arriving:
                if last.isEmpty { if moves || clock - began > 0.15 { return nil } }
                else if moves { if clock - since >= 0.15 { return nil } }
                // Chromium says what is in a field only between its other work: the more is still to come, the longer it may say nothing.
                else if clock - since >= rest ?? max(1, Double(count - last.count) * 0.01) { return last }
            case .differs: if clock - since >= 0.1 { return moves ? nil : last }
            }
            if clock - began > most { return moves || last.isEmpty ? nil : last }
            try? await Task.sleep(for: .milliseconds(clock - began < 0.1 ? 6 : 20))
        }
        return nil
    }
}

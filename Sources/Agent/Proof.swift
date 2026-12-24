import ApplicationServices
import Foundation

/// Where typing began in a field, so that what arrived there can be read back: macOS may correct a word, and a busy app can lose a letter.
@MainActor struct Proof {
    enum Verdict: Equatable { case same, arriving, differs }
    private let app: AXUIElement, field: AXUIElement, start: Int

    /// Nil for a password field, and for anything that does not say where its caret is.
    init?(in pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        guard let field: AXUIElement = app.attr(kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(field, 0.1)
        guard Reach.text(field, kAXSubroleAttribute) != kAXSecureTextFieldSubrole, let caret = Self.caret(field) else { return nil }
        self.field = field; start = caret
    }
    private static func caret(_ field: AXUIElement) -> Int? {
        var range = CFRange()
        guard let value: AXValue = field.attr(kAXSelectedTextRangeAttribute), AXValueGetValue(value, .cfRange, &range) else { return nil }
        return range.location
    }
    /// What stands between there and the caret now; a suggestion the field added is selected and lies after it.
    private var reading: String? {
        guard let now: AXUIElement = app.attr(kAXFocusedUIElementAttribute), CFEqual(now, field), let end = Self.caret(field), end > start else { return nil }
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
    /// What the field reads instead of `text`, once it has read that for a tenth of a second. Nil when it is right or cannot be told.
    func differs(from text: String) async -> String? {
        // A return may have sent it and a tab moved on: what is there then is something else.
        guard !text.contains(where: { $0.isNewline || $0 == "\t" }) else { return nil }
        let began = Marks.now
        var last = "", since = began
        while Marks.now - began < 0.4, !Task.isCancelled {
            let now = reading
            switch now.map({ Self.compare(text, $0) }) ?? .arriving {
            case .same: return nil
            case .arriving: if Marks.now - began > 0.15 { return nil }
            case .differs:
                if let now, now != last { last = now; since = Marks.now } else if Marks.now - since >= 0.1 { return last }
            }
            try? await Task.sleep(for: .milliseconds(6))
        }
        return nil
    }
}

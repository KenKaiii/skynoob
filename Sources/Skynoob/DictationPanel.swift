import Agent
import AppKit

@MainActor final class DictationPanel: NSObject, NSTextViewDelegate {
    private let dialog = HaloDialog("Dictation", detail: "Choose the language you speak. Add names or short phrases, one per line. Clear the list to turn vocabulary hints off.",
                                    symbol: "waveform", action: "Save")
    private var label: NSTextField?
    private var settings: DictationSettings?

    func edit(_ current: DictationSettings, languages: SpeechLanguages) -> DictationSettings? {
        let accent = NSPopUpButton()
        accent.setAccessibilityLabel("Language you speak")
        accent.controlSize = .large; accent.font = HaloInk.body
        accent.addItem(withTitle: "Automatic" + (languages.detected.map { " · " + languages.name($0) } ?? ""))
        accent.menu?.addItem(.separator())
        for locale in languages.all {
            accent.addItem(withTitle: languages.name(locale))
            accent.lastItem?.representedObject = locale.identifier(.bcp47)
            if locale.identifier(.bcp47) == current.accent { accent.selectItem(at: accent.numberOfItems - 1) }
        }
        dialog.caption("Language")
        dialog.row(accent, height: 30, gap: 14)
        label = dialog.caption("Vocabulary")
        guard let text = dialog.text(current.phrases.joined(separator: "\n"), height: 142, label: "Vocabulary, one phrase per line") else { return nil }
        text.delegate = self
        update(text.string)
        dialog.first = accent
        guard dialog.run(), var result = settings else { return nil }
        result.accent = accent.selectedItem?.representedObject as? String ?? ""
        return result
    }

    func textDidChange(_ notification: Notification) {
        if let text = notification.object as? NSTextView { update(text.string) }
    }

    private func update(_ value: String) {
        do {
            let next = try DictationSettings(vocabulary: value)
            settings = next
            label?.stringValue = "Vocabulary (\(next.phrases.count) of \(DictationSettings.limit))"
            label?.textColor = .labelColor
        } catch {
            settings = nil
            label?.stringValue = error.localizedDescription
            label?.textColor = .systemRed
        }
        dialog.action.isEnabled = settings != nil
    }
}

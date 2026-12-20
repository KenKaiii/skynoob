import Agent
import AppKit

@MainActor final class DictationPanel: NSObject, NSTextViewDelegate {
    private let dialog = NSAlert()
    private let vocabulary = NSTextView.scrollableTextView()
    private let label = NSTextField(labelWithString: "Vocabulary")
    private var settings: DictationSettings?

    func edit(_ current: DictationSettings, installed: [Locale]) -> DictationSettings? {
        let previous = NSWorkspace.shared.frontmostApplication
        dialog.messageText = "Dictation"
        dialog.informativeText = "Choose the accent closest to yours. Add names or short phrases, one per line. Clear the list to turn vocabulary hints off."
        dialog.addButton(withTitle: "Save")
        dialog.addButton(withTitle: "Cancel")

        let accent = NSPopUpButton()
        accent.setAccessibilityLabel("Dictation accent")
        func name(_ locale: Locale) -> String {
            Locale.current.localizedString(forIdentifier: locale.identifier(.bcp47)) ?? locale.identifier(.bcp47)
        }
        let automatic = DictationSettings.automatic(in: installed)
        accent.addItem(withTitle: "Automatic — " + name(automatic))
        for locale in installed {
            accent.addItem(withTitle: name(locale))
            accent.lastItem?.representedObject = locale.identifier(.bcp47)
            if locale.identifier(.bcp47) == current.accent { accent.selectItem(at: accent.numberOfItems - 1) }
        }

        guard let text = vocabulary.documentView as? NSTextView else { return nil }
        text.setAccessibilityLabel("Vocabulary, one phrase per line")
        text.isRichText = false; text.allowsUndo = true
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.font = .preferredFont(forTextStyle: .body)
        text.textContainerInset = NSSize(width: 4, height: 6)
        text.string = current.phrases.joined(separator: "\n")
        text.delegate = self
        update(text.string)
        vocabulary.borderType = .bezelBorder
        vocabulary.heightAnchor.constraint(equalToConstant: 142).isActive = true
        let stack = NSStackView(views: [NSTextField(labelWithString: "Accent"), accent, label, vocabulary])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
        stack.setCustomSpacing(14, after: accent)
        for view in [accent, vocabulary] as [NSView] { view.widthAnchor.constraint(equalToConstant: 340).isActive = true }
        stack.frame.size = stack.fittingSize
        dialog.accessoryView = stack
        dialog.window.initialFirstResponder = accent
        dialog.window.sharingType = .none
        dialog.layout()
        // The modal layout recentres a long list after the accessory is measured.
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated { self.vocabulary.contentView.scroll(to: .zero) }
        }
        NSApp.activate(ignoringOtherApps: true)
        defer { dialog.window.orderOut(nil); previous?.activate() }
        guard dialog.runModal() == .alertFirstButtonReturn, var result = settings else { return nil }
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
            label.stringValue = "Vocabulary (\(next.phrases.count) of \(DictationSettings.limit))"
            label.textColor = .labelColor
        } catch {
            settings = nil
            label.stringValue = error.localizedDescription
            label.textColor = .systemRed
        }
        dialog.buttons.first?.isEnabled = settings != nil
    }
}

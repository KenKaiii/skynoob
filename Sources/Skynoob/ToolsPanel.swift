import Agent
import AppKit

@MainActor final class ToolsPanel {
    private let alert = NSAlert()
    private let width: CGFloat = 380
    private let stack = NSStackView()
    private let error = NSTextField(wrappingLabelWithString: "")

    private func field(_ label: String, value: String = "", hint: String = "") -> NSTextField {
        let control = NSTextField()
        control.stringValue = value
        control.setAccessibilityLabel(label)
        control.placeholderString = hint
        stack.addArrangedSubview(NSTextField(labelWithString: label))
        stack.addArrangedSubview(control)
        stack.setCustomSpacing(12, after: control)
        control.widthAnchor.constraint(equalToConstant: width).isActive = true
        return control
    }
    private func present(_ title: String, detail: String, action: String, focus: NSView, save: () throws -> Void) {
        let previous = NSWorkspace.shared.frontmostApplication
        alert.messageText = title; alert.informativeText = detail
        alert.addButton(withTitle: action); alert.addButton(withTitle: "Cancel")
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
        error.textColor = .systemRed
        error.widthAnchor.constraint(equalToConstant: width).isActive = true
        stack.addArrangedSubview(error)
        alert.accessoryView = stack
        alert.window.title = title
        alert.window.initialFirstResponder = focus
        alert.window.sharingType = .none
        NSApp.activate(ignoringOtherApps: true)
        defer { alert.window.orderOut(nil); previous?.activate() }
        while true {
            stack.frame.size = stack.fittingSize
            alert.layout()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            do { try save(); return }
            catch { self.error.stringValue = (error as? Issue)?.errorDescription ?? "Couldn’t save changes. Check the fields and try again." }
        }
    }
    func edit(_ file: Workspace.File?, in memory: SessionMemory) {
        let name = field("Session file name", value: file?.name ?? "", hint: "notes/draft.txt")
        name.isEditable = file == nil
        let scroll = NSTextView.scrollableTextView()
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.isRichText = false; editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false; editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false; editor.isAutomaticSpellingCorrectionEnabled = false
        editor.font = .preferredFont(forTextStyle: .body)
        editor.textContainerInset = NSSize(width: 5, height: 6)
        editor.setAccessibilityLabel("File contents")
        editor.string = file?.text ?? ""
        scroll.borderType = .bezelBorder
        stack.addArrangedSubview(NSTextField(labelWithString: "Contents"))
        stack.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalToConstant: width).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 190).isActive = true
        let storage = memory.temporary ? "Temporary · held in memory only." : "Encrypted in this session on this Mac."
        let selected = memory.selected
        present(file == nil ? "New session file" : "Edit session file", detail: storage + " The selected model can read this text.",
                action: "Save", focus: file == nil ? name : editor) {
            guard memory.selected == selected else { throw Issue("Session changed. Reopen the editor.") }
            try memory.editFile(["op": "write", "name": name.stringValue, "revision": file?.revision ?? 0, "text": editor.string])
        }
    }
}

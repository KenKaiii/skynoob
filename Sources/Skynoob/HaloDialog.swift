import Agent
import AppKit

@MainActor private final class DialogContent: NSView {
    override var isFlipped: Bool { true }
}

/// The dialog's two buttons in the dropdown's inks: the action in Ember with its paired ink, the other a quiet wash.
@MainActor private final class DialogButton: NSButton {
    private let primary: Bool
    private var inside = false
    private var byKeyboard = false
    private var hover: NSTrackingArea?
    override var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : 0.4; needsDisplay = true } }

    init(_ title: String, primary: Bool) {
        self.primary = primary
        super.init(frame: .zero)
        self.title = title
        isBordered = false; focusRingType = .none
        setButtonType(.momentaryChange)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { nil }
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        byKeyboard = took && NSApp.currentEvent?.type == .keyDown
        needsDisplay = true
        return took
    }
    override func resignFirstResponder() -> Bool { byKeyboard = false; needsDisplay = true; return super.resignFirstResponder() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hover = area
    }
    override func mouseEntered(with event: NSEvent) { inside = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { inside = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        let lit = isEnabled && (inside || isHighlighted)
        (primary ? HaloInk.accent : isHighlighted ? HaloInk.pressed : HaloInk.hover).setFill(); shape.fill()
        if lit { (isHighlighted && primary ? HaloInk.pressed : HaloInk.hover).setFill(); shape.fill() }
        let ink: NSColor = primary ? HaloInk.onAccent : .labelColor
        if byKeyboard {
            // The dropdown's keyboard outline; inside the Ember button it is drawn in that button's ink so it shows.
            (primary ? ink : HaloInk.accent).setStroke()
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 11, yRadius: 11)
            outline.lineWidth = 2; outline.stroke()
        }
        let words = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: ink])
        let size = words.size()
        words.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}

/// Skynoob's own dialog, on the same glass and in the same inks as the dropdown: a symbol and a title, a line of explanation,
/// boxed fields and two buttons. It stands in for the system alert, whose icon and colours belong to no part of the app.
@MainActor final class HaloDialog: HaloSurface {
    private let content = DialogContent()
    private let problem = NSTextField(wrappingLabelWithString: "")
    private let accept: DialogButton
    private let cancel = DialogButton("Cancel", primary: false)
    private var boxes = [NSView: SetupField]()
    private var y: CGFloat = 20
    private let pad: CGFloat = 20
    private let inner: CGFloat
    /// What has the keyboard when the dialog opens; the first field unless set.
    weak var first: NSView?
    /// The button that carries the dialog out, for switching off while what is typed cannot be saved.
    var action: NSButton { accept }
    override var canBecomeKey: Bool { true }

    init(_ title: String, detail: String, symbol: String, action: String, width: CGFloat = 340) {
        inner = width
        accept = DialogButton(action, primary: true)
        super.init(radius: 23)
        self.title = title
        level = .modalPanel
        content.frame = root.bounds; content.autoresizingMask = [.width, .height]
        root.addSubview(content)
        let image = NSImageView(frame: CGRect(x: pad, y: y, width: 20, height: 20))
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        image.contentTintColor = HaloInk.secondary
        image.setAccessibilityElement(false)
        content.addSubview(image)
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 15, weight: .semibold); heading.textColor = .labelColor
        heading.lineBreakMode = .byTruncatingTail
        heading.frame = CGRect(x: pad + 28, y: y, width: inner - 28, height: 20)
        content.addSubview(heading)
        y += 28
        let words = NSTextField(wrappingLabelWithString: detail)
        words.font = .systemFont(ofSize: 13); words.textColor = HaloInk.secondary
        row(words, height: tall(words), gap: 16)
        problem.font = HaloInk.status; problem.textColor = .labelColor; problem.isHidden = true
        problem.preferredMaxLayoutWidth = inner
        for button in [cancel, accept] {
            button.target = self; button.action = #selector(press(_:))
            content.addSubview(button)
        }
        content.addSubview(problem)
    }

    private func tall(_ label: NSTextField) -> CGFloat {
        ceil(label.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: inner, height: 10_000)).height ?? 17)
    }
    /// Any control, on a row of its own.
    func row(_ view: NSView, height: CGFloat, gap: CGFloat = 13) {
        view.frame = CGRect(x: pad, y: y, width: inner, height: height)
        content.addSubview(view)
        y += height + gap
    }
    @discardableResult func caption(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = HaloInk.status; label.textColor = .labelColor
        row(label, height: 17, gap: 5)
        return label
    }
    private func box(_ control: NSView, _ height: CGFloat) {
        let frame = SetupField()
        row(frame, height: height)
        boxes[control] = frame
        frame.addSubview(control)
        control.frame = control is NSScrollView ? frame.bounds.insetBy(dx: 1, dy: 1) : frame.bounds.insetBy(dx: 10, dy: 9)
        if first == nil { first = (control as? NSScrollView)?.documentView ?? control }
    }
    /// One line of text; `label` names it for VoiceOver when it has no caption.
    @discardableResult func field(_ title: String?, placeholder: String, value: String = "", secret: Bool = false, label: String? = nil) -> NSTextField {
        if let title { caption(title) }
        let field: NSTextField = secret ? NSSecureTextField() : NSTextField()
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = HaloInk.body; field.textColor = .labelColor; field.usesSingleLineMode = true
        field.stringValue = value
        field.setAccessibilityLabel(title ?? label ?? placeholder)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: HaloInk.secondary, .font: HaloInk.body])
        box(field, 36)
        return field
    }
    /// Several lines of plain text that scroll inside their box.
    func text(_ value: String, height: CGFloat, label: String) -> NSTextView? {
        let scroll = NSTextView.scrollableTextView()
        guard let text = scroll.documentView as? NSTextView else { return nil }
        text.isRichText = false; text.allowsUndo = true; text.drawsBackground = false
        text.font = HaloInk.body; text.textColor = .labelColor
        text.textContainerInset = NSSize(width: 4, height: 7)
        text.isAutomaticQuoteSubstitutionEnabled = false; text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false; text.isAutomaticSpellingCorrectionEnabled = false
        text.setAccessibilityLabel(label)
        text.string = value
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        box(scroll, height)
        return text
    }

    /// The tail of the dialog: what went wrong, if anything, then the buttons. The panel takes the height of what it holds.
    private func arrange() {
        var bottom = y + 3
        problem.isHidden = problem.stringValue.isEmpty
        if !problem.isHidden {
            let height = tall(problem)
            problem.frame = CGRect(x: pad, y: bottom, width: inner, height: height)
            bottom += height + 12
        }
        let half = (inner - 10) / 2
        cancel.frame = CGRect(x: pad, y: bottom, width: half, height: 36)
        accept.frame = CGRect(x: pad + half + 10, y: bottom, width: half, height: 36)
        let size = CGSize(width: inner + pad * 2, height: bottom + 36 + pad)
        let area = (NSScreen.main ?? screen)?.visibleFrame ?? CGRect(origin: .zero, size: size)
        let top = isVisible ? frame.maxY : area.maxY - max(0, area.height - size.height) * 0.3
        setFrame(HaloLayout.clamp(CGRect(x: area.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), to: area), display: true)
        root.frame = glass.bounds
        invalidateShadow()
        recalculateKeyViewLoop()
    }
    private func show(_ trouble: String) {
        problem.stringValue = trouble
        arrange()
        NSAccessibility.post(element: problem, notification: .announcementRequested, userInfo: [.announcement: trouble])
    }
    @objc private func press(_ button: NSButton) { NSApp.stopModal(withCode: button === accept ? .OK : .cancel) }

    /// Shows the dialog until it is cancelled or `save` goes through. What `save` throws is said in the dialog, which stays open.
    /// `hidden` keeps it out of screen recordings, as these dialogs always were; `--diagnostics` shows it so its look can be checked.
    @discardableResult func run(hidden: Bool = true, save: () throws -> Void = {}) -> Bool {
        let previous = NSWorkspace.shared.frontmostApplication
        if hidden, !CommandLine.arguments.contains("--diagnostics") { sharingType = .none }
        arrange()
        for case let scroll as NSScrollView in boxes.keys { scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView) }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        if let first { makeFirstResponder(first) }
        glass.reveal(5)
        defer { orderOut(nil); previous?.activate() }
        while NSApp.runModal(for: self) == .OK {
            do { try save(); return true }
            catch { show((error as? Issue)?.errorDescription ?? "Couldn’t save changes. Check the fields and try again.") }
        }
        return false
    }

    @discardableResult override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        for (view, box) in boxes {
            let editor = (view as? NSScrollView)?.documentView ?? (view as? NSTextField)?.currentEditor()
            box.focused = firstResponder === view || (editor != nil && editor === firstResponder)
        }
        return accepted
    }
    // The app has no Edit menu outside its setup, so the editing keys are carried out here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, let editor = firstResponder as? NSTextView else {
            return super.performKeyEquivalent(with: event)
        }
        let secret = editor.delegate is NSSecureTextField
        switch event.charactersIgnoringModifiers {
        case "a": editor.selectAll(nil)
        case "c": if !secret { editor.copy(nil) }
        case "x": if !secret { editor.cut(nil) }
        case "v": editor.paste(nil)
        case "z": editor.undoManager?.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
    override func sendEvent(_ event: NSEvent) {
        let editor = firstResponder as? NSTextView
        guard event.type == .keyDown, editor?.hasMarkedText() != true else { super.sendEvent(event); return }
        let lines = editor.map { !$0.isFieldEditor } ?? false
        let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        let enter = event.keyCode == 36 || event.keyCode == 76
        if event.keyCode == 53 {
            NSApp.stopModal(withCode: .cancel)
        } else if enter, command || !lines {
            // Return carries the dialog out, except where it is a new line; with Command it always does.
            if !command, let button = firstResponder as? NSButton { button.performClick(nil) } else if accept.isEnabled { NSApp.stopModal(withCode: .OK) }
        } else if event.keyCode == 48, lines {
            if event.modifierFlags.contains(.shift) { selectPreviousKeyView(nil) } else { selectNextKeyView(nil) }
        } else {
            super.sendEvent(event)
        }
    }
}

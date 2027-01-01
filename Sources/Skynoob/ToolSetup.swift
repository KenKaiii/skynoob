import Agent
import AppKit

@MainActor final class SetupField: NSView {
    private let focus = CALayer()
    var focused = false { didSet { MenuInk.fade(focus, visible: focused) } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        focus.opacity = 0; focus.cornerRadius = 9; focus.borderWidth = MenuInk.focusWidth
        layer?.addSublayer(focus)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        focus.frame = bounds
        focus.borderColor = (window is MicMenu ? Nimbus.accent : HaloInk.secondary).cgColor
        CATransaction.commit()
    }
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        MenuInk.track.setFill(); outline.fill()
        MenuInk.fieldEdge.setStroke(); outline.stroke()
    }
}

@MainActor final class ToolSetup: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    private let page: MicPage
    private let tools: DesktopTools
    private let server: MCPServer?
    private let finish: () -> Void
    private let transport = NSSegmentedControl(labels: ["Web", "Local"], trackingMode: .selectOne, target: nil, action: nil)
    private let address = NSTextField(), name = NSTextField(), secret = NSSecureTextField()
    private let arguments = NSTextView.scrollableTextView()
    private let footer = NSView(), help = MenuLine()
    private let submit: MenuButton
    private var hint = ""
    private var webAddress = "", executable = ""
    private var local: Bool { transport.selectedSegment == 1 }
    private let location = MenuLine(), argumentLabel = MenuLine(), perLine = MenuLine()
    private var fieldBoxes = [NSView: SetupField]()
    private var y = CGFloat.zero
    private var inset: CGFloat { MenuInk.rowInset }
    private var width: CGFloat { bounds.width - inset * 2 }
    var firstInput: NSTextField { page == .token ? secret : address }
    override var isFlipped: Bool { true }

    init(page: MicPage, width: CGFloat, tools: DesktopTools, server: MCPServer?, finish: @escaping () -> Void) {
        self.page = page; self.tools = tools; self.server = server; self.finish = finish
        let action = page == .token ? "Save token" : page == .importSkills ? "Import skills" : "Add server"
        submit = MenuButton(MicItem(action), style: .action(true))
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 1))
        transport.selectedSegment = 0; transport.target = self; transport.action = #selector(changeTransport)
        transport.setAccessibilityLabel("Server type")
        transport.controlSize = .large
        transport.selectedSegmentBezelColor = .secondaryLabelColor
        submit.target = self; submit.action = #selector(save)
        for field in [address, name, secret] {
            field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
            field.font = HaloInk.body; field.textColor = .labelColor; field.usesSingleLineMode = true
            field.target = self; field.action = #selector(save); field.delegate = self
        }
        if let text = arguments.documentView as? NSTextView {
            text.isRichText = false; text.drawsBackground = false; text.font = HaloInk.body; text.textColor = .labelColor
            text.textContainerInset = NSSize(width: 4, height: 6)
            text.textContainer?.lineFragmentPadding = 12
            text.isAutomaticQuoteSubstitutionEnabled = false; text.isAutomaticDashSubstitutionEnabled = false
            text.isAutomaticTextReplacementEnabled = false; text.isAutomaticSpellingCorrectionEnabled = false
            text.setAccessibilityLabel("Arguments, one per line"); text.delegate = self
            arguments.drawsBackground = false; arguments.hasVerticalScroller = true; arguments.autohidesScrollers = true
            arguments.verticalScroller?.controlSize = .small
        }
        if page == .importSkills { registerForDraggedTypes([.fileURL]) }
        render()
    }
    required init?(coder: NSCoder) { nil }

    private func row(_ view: NSView, _ height: CGFloat, gap: CGFloat = 10) {
        view.frame = CGRect(x: inset, y: y, width: width, height: height)
        addSubview(view); y += height + gap
    }
    private func label(_ title: String) {
        let field = MenuLine()
        row(field, 18, gap: 5)
        field.show(title, font: SetupInk.strongSmall, ink: MenuInk.text)
    }
    private func box(_ control: NSView, _ height: CGFloat = 36, beside caption: MenuLine? = nil) {
        let frame = SetupField()
        if let caption {
            caption.frame = CGRect(x: inset, y: y + 9, width: 88, height: 18)
            addSubview(caption)
            frame.frame = CGRect(x: inset + 94, y: y, width: width - 94, height: height)
            addSubview(frame); y += height + 10
        } else { row(frame, height, gap: 13) }
        fieldBoxes[control] = frame
        frame.addSubview(control)
        control.frame = control === arguments ? frame.bounds.insetBy(dx: 1, dy: 1) : frame.bounds.insetBy(dx: 10, dy: 9)
    }
    private func hint(_ field: NSTextField, _ caption: String, _ placeholder: String) {
        field.setAccessibilityLabel(caption)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: MenuInk.muted, .font: HaloInk.body])
    }
    private func field(_ field: NSTextField, _ caption: String, _ placeholder: String) {
        label(caption); hint(field, caption, placeholder); box(field)
    }
    private func serverFields() {
        row(transport, 30, gap: 8)
        box(address, beside: location)
        let nameLabel = MenuLine()
        box(name, beside: nameLabel)
        nameLabel.show("Name", font: SetupInk.strongSmall, ink: MenuInk.text)
        box(arguments, 50, beside: argumentLabel)
        argumentLabel.show("Arguments", font: SetupInk.strongSmall, ink: MenuInk.text)
        perLine.frame = argumentLabel.frame.offsetBy(dx: 0, dy: 20)
        perLine.show("One per line"); addSubview(perLine)
        updateTransport()
    }
    private func updateTransport() {
        location.show(local ? "Program" : "Server URL", font: SetupInk.strongSmall, ink: MenuInk.text)
        hint(address, local ? "Executable path" : "Server URL", local ? "/path/to/server" : "https://example.com/mcp")
        hint(name, "Name", local ? "Optional program name" : "Optional server name")
        fieldBoxes[arguments]?.isHidden = !local
        argumentLabel.isHidden = !local; perLine.isHidden = !local
        if local { hint = "Runs as you. Review arguments first." }
        else if tools.temporary { hint = "Temporary sessions don’t save tokens." }
        else { hint = "Starts off. Add a token later if needed." }
    }
    private func render() {
        y = 14
        switch page {
        case .addServer: serverFields()
        case .token:
            field(secret, "Bearer token for \(server?.name ?? "server")", "Paste a token")
            hint = "Keychain only. Not sent to the model."
        case .importSkills:
            field(address, "SKILL.md or folder", "Drop here or paste a path")
            hint = "Imported skills start off."
        default: return
        }
        // The two actions move as one opaque surface so they reveal, not overlap, the arguments.
        footer.wantsLayer = true; footer.layer?.backgroundColor = MenuInk.surface.cgColor
        row(footer, 72, gap: 12)
        help.frame = CGRect(x: 0, y: 54, width: width, height: 18)
        submit.show(submit.item, style: .action(true), frame: CGRect(x: 0, y: 0, width: width, height: 40))
        footer.addSubview(help); footer.addSubview(submit)
        message(); placeActions(animated: false)
        setFrameSize(CGSize(width: bounds.width, height: y))
    }
    private func placeActions(animated: Bool) {
        guard let box = fieldBoxes[arguments] else { return }
        let target = CGPoint(x: inset, y: local ? box.frame.maxY + 10 : box.frame.minY)
        guard animated && HaloInk.animate else { footer.setFrameOrigin(target); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MenuInk.settle; context.timingFunction = MenuInk.ease
            footer.animator().setFrameOrigin(target)
        }
    }
    private func message(_ error: String? = nil) {
        help.show(error ?? hint, ink: error == nil ? MenuInk.muted : SetupInk.warn)
        if let error { NSAccessibility.post(element: help, notification: .announcementRequested, userInfo: [.announcement: error]) }
    }
    @objc private func changeTransport() {
        if local { webAddress = address.stringValue; address.stringValue = executable }
        else { executable = address.stringValue; address.stringValue = webAddress }
        updateTransport(); message(); placeActions(animated: true)
        window?.makeFirstResponder(address)
    }
    func showFocus(_ responder: NSResponder?) {
        for (view, box) in fieldBoxes {
            let editor = view === arguments ? arguments.documentView : (view as? NSTextField)?.currentEditor()
            box.focused = responder != nil && (responder === view || editor === responder)
        }
    }
    func controlTextDidChange(_ obj: Notification) { message() }
    func textDidChange(_ notification: Notification) { message() }
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(insertTab(_:)) { window?.selectNextKeyView(nil); return true }
        if commandSelector == #selector(insertBacktab(_:)) { window?.selectPreviousKeyView(nil); return true }
        return false
    }
    private func serverConfig() throws -> MCPServer {
        let location = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = local ? (location as NSString).expandingTildeInPath : location
        guard !location.isEmpty, local == path.hasPrefix("/") else {
            throw Issue(local ? "Enter an absolute executable path." : "Enter a URL or choose Local.")
        }
        let alias = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let suggested = local ? URL(filePath: path).lastPathComponent : URL(string: path)?.host ?? ""
        let raw = (arguments.documentView as? NSTextView)?.string ?? ""
        let args = local ? raw.split(whereSeparator: \.isNewline).map(String.init) : []
        return try MCPServer(name: alias.isEmpty ? suggested : alias, endpoint: path, arguments: args)
    }
    @objc func save() {
        do {
            switch page {
            case .addServer: try tools.add(serverConfig(), token: "")
            case .importSkills:
                let input = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let path = (input as NSString).expandingTildeInPath
                guard path.hasPrefix("/") else { throw Issue("Drop a skill or use its full path.") }
                try tools.addSkills(URL(filePath: path))
            case .token:
                guard let server else { throw Issue("Server unavailable") }
                try tools.setToken(secret.stringValue, for: server.id)
                secret.stringValue = ""
            default: return
            }
            finish()
        } catch { message((error as? Issue)?.errorDescription ?? "Couldn’t save. Check the path and try again.") }
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { page == .importSkills ? .copy : [] }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard page == .importSkills, let url = NSURL(from: sender.draggingPasteboard) as URL?, url.isFileURL else { return false }
        address.stringValue = url.path; message()
        return true
    }
}

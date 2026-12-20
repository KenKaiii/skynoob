import Agent
import AppKit

@MainActor private final class SetupField: NSView {
    var focused = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let width: CGFloat = focused ? 2 : 1
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), xRadius: 9, yRadius: 9)
        HaloInk.wash.setFill()
        outline.fill()
        (focused ? HaloInk.secondary : .secondaryLabelColor).setStroke()
        outline.lineWidth = width
        outline.stroke()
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
    private let help = NSTextField(wrappingLabelWithString: "")
    private let submit: NSButton
    private var hint = ""
    private var webAddress = "", executable = ""
    private var local: Bool { transport.selectedSegment == 1 }
    private var rows = [NSView]()
    private var fieldBoxes = [NSView: SetupField]()
    private var y = CGFloat.zero
    private var inset: CGFloat { 12 }
    private var width: CGFloat { bounds.width - inset * 2 }
    var resized: (() -> Void)?
    var firstInput: NSTextField { page == .token ? secret : address }
    override var isFlipped: Bool { true }

    init(page: MicPage, width: CGFloat, tools: DesktopTools, server: MCPServer?, finish: @escaping () -> Void) {
        self.page = page; self.tools = tools; self.server = server; self.finish = finish
        let action = page == .token ? "Save token" : page == .importSkills ? "Import skills" : "Add server"
        submit = NSButton(title: action, target: nil, action: nil)
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 1))
        transport.selectedSegment = 0; transport.target = self; transport.action = #selector(changeTransport)
        transport.setAccessibilityLabel("Server type")
        transport.controlSize = .large
        transport.selectedSegmentBezelColor = .secondaryLabelColor
        submit.controlSize = .large; submit.font = HaloInk.body
        submit.target = self; submit.action = #selector(save)
        for field in [address, name, secret] {
            field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
            field.font = HaloInk.body; field.textColor = .labelColor; field.usesSingleLineMode = true
            field.target = self; field.action = #selector(save); field.delegate = self
        }
        if let text = arguments.documentView as? NSTextView {
            text.isRichText = false; text.drawsBackground = false; text.font = HaloInk.body; text.textColor = .labelColor
            text.textContainerInset = NSSize(width: 4, height: 7)
            text.isAutomaticQuoteSubstitutionEnabled = false; text.isAutomaticDashSubstitutionEnabled = false
            text.isAutomaticTextReplacementEnabled = false; text.isAutomaticSpellingCorrectionEnabled = false
            text.setAccessibilityLabel("Arguments, one per line"); text.delegate = self
            arguments.drawsBackground = false; arguments.hasVerticalScroller = true; arguments.autohidesScrollers = true
        }
        help.font = HaloInk.status; help.maximumNumberOfLines = 3
        if page == .importSkills { registerForDraggedTypes([.fileURL]) }
        render()
    }
    required init?(coder: NSCoder) { nil }

    private func row(_ view: NSView, _ height: CGFloat, gap: CGFloat = 10) {
        view.frame = CGRect(x: inset, y: y, width: width, height: height)
        addSubview(view); rows.append(view); y += height + gap
    }
    private func label(_ title: String) {
        let field = NSTextField(labelWithString: title)
        field.font = HaloInk.status; field.textColor = .labelColor
        row(field, 17, gap: 5)
    }
    private func box(_ control: NSView, _ height: CGFloat = 36) {
        let frame = SetupField()
        row(frame, height, gap: 13)
        fieldBoxes[control] = frame
        frame.addSubview(control)
        control.frame = control === arguments ? frame.bounds.insetBy(dx: 1, dy: 1) : frame.bounds.insetBy(dx: 10, dy: 9)
    }
    private func field(_ field: NSTextField, _ caption: String, _ placeholder: String) {
        label(caption)
        field.setAccessibilityLabel(caption)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: HaloInk.secondary, .font: HaloInk.body])
        box(field)
    }
    private func render() {
        for row in rows { row.removeFromSuperview() }
        rows.removeAll(); fieldBoxes.removeAll(); y = 6
        switch page {
        case .addServer:
            row(transport, 30, gap: 14)
            field(address, local ? "Executable path" : "Server URL", local ? "/path/to/server" : "https://example.com/mcp")
            field(name, "Name", local ? "Defaults to the program name" : "Defaults to the host name")
            if local {
                label("Arguments · one per line, optional")
                box(arguments, 66)
            }
            if local { hint = "Local programs run as you. Review the arguments before switching the server on." }
            else if tools.temporary { hint = "Starts off. Temporary sessions don’t save access tokens." }
            else { hint = "Starts off. If the server needs a token, use Set token after adding it." }
        case .token:
            field(secret, "Bearer token for \(server?.name ?? "server")", "Paste a token")
            hint = "Saved in your login Keychain, not sent to the model."
        case .importSkills:
            field(address, "SKILL.md or folder", "Drop here or paste a path")
            hint = "Imported skills start off. Enable the workflows you want the agent to use."
        default: return
        }
        message()
        row(help, 48, gap: 9)
        row(submit, 36, gap: 12)
        setFrameSize(CGSize(width: frame.width, height: y))
    }
    private func message(_ error: String? = nil) {
        help.textColor = error == nil ? HaloInk.secondary : .labelColor
        help.stringValue = error ?? hint; help.toolTip = help.stringValue
        if let error { NSAccessibility.post(element: help, notification: .announcementRequested, userInfo: [.announcement: error]) }
    }
    @objc private func changeTransport() {
        if local { webAddress = address.stringValue; address.stringValue = executable }
        else { executable = address.stringValue; address.stringValue = webAddress }
        render(); resized?(); window?.makeFirstResponder(address)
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
            throw Issue(local ? "Enter an absolute executable path." : "Enter a server URL, or choose Local for a program.")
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

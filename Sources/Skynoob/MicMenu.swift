import Agent
import AppKit
import QuartzCore

enum MicPage: String {
    case addServer = "Add MCP server", token = "Server token", importSkills = "Import skills"
    case tools = "Tools", files = "Session files", skills = "Skills", servers = "MCP servers"
    case main = "Skynoob", models = "Model", voice = "Voice", sessions = "Sessions", settings = "Settings", drawings = "Erase drawings", timings = "Last request"
    case shortcut = "Start shortcut"
    case tasks = "Unfinished tasks", allSessions = "All sessions"
}

@MainActor struct MicItem {
    enum Kind { case button, link(MicPage), toggle(Bool), check(Bool), separator, text }
    let title: String
    let kind: Kind
    let icon: String?
    let detail: String?
    let enabled: Bool
    /// A choice among options leaves its page open and redrawn, so another can be made straight after.
    let stay: Bool
    let run: ((App) -> Void)?
    init(_ title: String, _ kind: Kind = .button, icon: String? = nil, detail: String? = nil, enabled: Bool = true, stay: Bool = false, run: ((App) -> Void)? = nil) {
        self.title = title; self.kind = kind; self.icon = icon; self.detail = detail; self.enabled = enabled; self.stay = stay; self.run = run
    }
    static var divider: MicItem { MicItem("", .separator) }
    /// What the row shows. A row that shows the same after a change is left as it is.
    var look: String {
        let state = switch kind {
        case .button: "button"
        case .link(let page): "link " + page.rawValue
        case .toggle(let on): "toggle \(on)"
        case .check(let on): "check \(on)"
        case .separator: "separator"
        case .text: "text"
        }
        return [state, title, detail ?? "", icon ?? "", String(enabled)].joined(separator: "\u{1}")
    }
    /// Which row of its page this is, so its view stays in place while what it shows changes.
    var slot: String {
        switch kind {
        case .separator: "separator"
        case .text: "text"
        default: "row " + title
        }
    }
    var height: CGFloat {
        switch kind {
        case .separator: 13
        case .check: detail == nil ? 34 : 52
        case .text: 48
        default: 34
        }
    }
}

@MainActor private final class MenuContent: NSView {
    override var isFlipped: Bool { true }
}

@MainActor private final class MenuButton: NSButton {
    private(set) var item: MicItem
    var keyboardFocus = false { didSet { needsDisplay = true } }
    var selected = false { didSet { needsDisplay = true } }
    private var hover: NSTrackingArea?
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    init(_ item: MicItem, frame: CGRect) {
        self.item = item
        super.init(frame: frame)
        title = ""; isBordered = false; focusRingType = .none
        build()
    }
    /// Takes the row's new state and place. It is laid out again only when it shows something different.
    func show(_ next: MicItem, frame: CGRect) {
        let changed = next.look != item.look || frame.size != self.frame.size
        item = next; self.frame = frame
        if changed { build() }
    }
    private func build() {
        for view in subviews { view.removeFromSuperview() }
        setAccessibilityRole(.button); setAccessibilityValue(nil); toolTip = nil
        detail.alignment = .natural
        isEnabled = item.enabled
        let label = [item.title, item.detail].compactMap { $0 }.joined(separator: ", ")
        setAccessibilityLabel(label)
        var left: CGFloat = 12, right = frame.width - 12
        func symbol(_ name: String, _ x: CGFloat, _ color: NSColor, size: CGFloat = 14) {
            let image = NSImageView(frame: CGRect(x: x, y: (frame.height - 20) / 2, width: 18, height: 20))
            image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            image.symbolConfiguration = .init(pointSize: size, weight: .medium)
            image.contentTintColor = color
            addSubview(image)
        }
        if let icon = item.icon { symbol(icon, left, HaloInk.secondary); left += 27 }
        name.stringValue = item.title
        name.font = HaloInk.body
        name.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        name.lineBreakMode = .byTruncatingTail
        detail.stringValue = item.detail ?? ""
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = HaloInk.secondary
        detail.lineBreakMode = .byTruncatingTail
        var y = (frame.height - 18) / 2
        switch item.kind {
        case .link(let destination):
            if item.icon == "chevron.left" { setAccessibilityLabel("Back to " + destination.rawValue); break }
            guard destination != .main else { break }
            symbol("chevron.right", right - 15, HaloInk.secondary, size: 11)
            right -= 20
            if item.detail != nil {
                let width = max(0, right - left - ceil(name.intrinsicContentSize.width) - 18)
                detail.alignment = .right
                detail.frame = CGRect(x: right - width, y: y, width: width, height: 18)
                right -= width + 8
            }
        case .toggle(let on):
            setAccessibilityRole(.checkBox); setAccessibilityValue(on ? 1 : 0); right -= 40
            let toggle = NSSwitch()
            toggle.controlSize = .small; toggle.state = on ? .on : .off; toggle.isEnabled = item.enabled
            toggle.setAccessibilityElement(false); toggle.sizeToFit()
            toggle.setFrameOrigin(CGPoint(x: frame.width - 12 - toggle.frame.width, y: (frame.height - toggle.frame.height) / 2))
            addSubview(toggle)
        case .check(let checked):
            if checked { symbol("checkmark", right-18, HaloInk.accent); setAccessibilityValue("Selected") }
            right -= 24
            guard item.detail != nil else { break }
            y = 8
            detail.frame = CGRect(x: left, y: 27, width: max(0, right - left), height: 17)
            detail.font = .systemFont(ofSize: 12)
        default: break
        }
        name.frame = CGRect(x: left, y: y, width: max(0, right - left), height: 18)
        if name.intrinsicContentSize.width > name.frame.width || detail.intrinsicContentSize.width > detail.frame.width { toolTip = label }
        addSubview(name)
        if item.detail != nil { addSubview(detail) }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hover = area
    }
    override func mouseEntered(with event: NSEvent) { if isEnabled { (window as? MicMenu)?.select(self) } }
    override func mouseExited(with event: NSEvent) { if selected { (window as? MicMenu)?.select(nil) } }
    override func draw(_ dirtyRect: NSRect) {
        if selected || isHighlighted {
            (isHighlighted ? HaloInk.pressed : HaloInk.hover).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
        }
        // Native :focus-visible equivalent for the menu’s keyboard selection.
        if selected && keyboardFocus {
            HaloInk.accent.setStroke()
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 12, yRadius: 12)
            outline.lineWidth = 2; outline.stroke()
        }
    }
}

@MainActor class HaloSurface: NSPanel {
    let glass: NimbusGlass
    var root: NSView { glass.root }
    override var canBecomeMain: Bool { false }
    init(radius: CGFloat) {
        glass = NimbusGlass(radius: radius)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false; isFloatingPanel = true
        backgroundColor = .clear; isOpaque = false; hasShadow = true; animationBehavior = .none
        contentView = glass
    }
}

@MainActor final class MicMenu: HaloSurface {
    private let scroll = NSScrollView()
    private var buttons = [MenuButton]()
    /// The views of the page showing, by row, so a change to the page redraws only the rows it touches.
    private var rows = [String: [NSView]]()
    private weak var selected: MenuButton?
    private weak var owner: App?
    private var side: HaloLayout.Side?
    private var monitors = [Any]()
    /// True while a switch or a choice is carried out: restarting the agent closes the menu, and this page is to stay.
    private var holding = false
    var didHide: (() -> Void)?
    private(set) var page: MicPage = .main
    override var canBecomeKey: Bool { true }
    private var setup: ToolSetup?
    private var parentPage: MicPage {
        switch page {
        case .files, .skills, .servers: .tools
        case .addServer, .token: .servers
        case .importSkills: .skills
        case .tasks, .allSessions: .sessions
        default: .main
        }
    }

    init() {
        super.init(radius: 23)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        root.addSubview(scroll)
    }

    func show(_ destination: MicPage, for owner: App, near mic: CGRect, in visible: CGRect, avoiding obstacles: [CGRect]) {
        // The page already showing is brought up to date where it stands: no entrance, no scroll back to the top, rows kept.
        let same = destination == page && isVisible
        let keeping = same && setup != nil
        if !keeping { makeFirstResponder(nil); setup = nil }
        self.owner = owner; page = destination; title = page.rawValue
        var items = owner.options(page)
        if page != .main { items.insert(contentsOf: [MicItem(page.rawValue, .link(parentPage), icon: "chevron.left"), .divider], at: 0) }
        let formWidth = min(342, visible.width - 24)
        if !keeping {
            setup = owner.setup(page, width: formWidth - 16)
            setup?.resized = { [weak self] in
                guard let self else { return }
                self.owner?.openMenu(self.page)
            }
        }
        let height = items.reduce(CGFloat(0)) { $0 + $1.height } + (setup?.frame.height ?? 0)
        let wide = setup != nil || page == .servers || page == .skills
        let size = CGSize(width: wide ? formWidth : page == .timings ? 360 : 276, height: HaloLayout.pageHeight(height + 16, form: setup != nil))
        let layout = HaloLayout.place(size, near: mic, in: visible, prefer: isVisible ? side : nil, avoiding: obstacles)
        side = layout.side
        let bounds = layout.frame, moved = frame != bounds
        if moved { setFrame(bounds, display: false) }
        root.frame = glass.bounds
        scroll.frame = root.bounds.insetBy(dx: 8, dy: 8)
        let width = scroll.contentSize.width
        let list = (same ? scroll.documentView as? MenuContent : nil) ?? MenuContent()
        list.frame = CGRect(x: 0, y: 0, width: width, height: height)
        var old = scroll.documentView === list ? rows : [:]
        let held = selected
        rows.removeAll(); buttons.removeAll()
        var y: CGFloat = 0
        for item in items {
            let row = CGRect(x: 0, y: y, width: width, height: item.height)
            var spare: NSView?
            if let first = old[item.slot]?.first { spare = first; old[item.slot]?.removeFirst() }
            let view: NSView
            switch item.kind {
            case .separator:
                let line = spare ?? NSView()
                line.frame = CGRect(x: 10, y: y + 6, width: width - 20, height: 1)
                line.wantsLayer = true; line.layer?.backgroundColor = HaloInk.rule.cgColor
                view = line
            case .text:
                let field = spare as? NSTextField ?? NSTextField(wrappingLabelWithString: item.title)
                if field.stringValue != item.title { field.stringValue = item.title }
                field.maximumNumberOfLines = 2; field.lineBreakMode = wide ? .byWordWrapping : .byTruncatingTail
                field.font = .systemFont(ofSize: 13); field.textColor = HaloInk.secondary
                field.toolTip = item.title; field.frame = row.insetBy(dx: 12, dy: 6)
                view = field
            default:
                let button = spare as? MenuButton ?? MenuButton(item, frame: row)
                button.show(item, frame: row)
                button.target = self; button.action = #selector(choose(_:))
                if button.isEnabled { buttons.append(button) }
                view = button
            }
            if view.superview !== list { list.addSubview(view) }
            rows[item.slot, default: []].append(view)
            y += item.height
        }
        for view in old.values.joined() { view.removeFromSuperview() }
        if let held, !buttons.contains(where: { $0 === held }) { held.selected = false; held.keyboardFocus = false; selected = nil }
        if let setup {
            setup.setFrameOrigin(CGPoint(x: 0, y: y))
            if setup.superview !== list { list.addSubview(setup) }
        }
        if scroll.documentView !== list { scroll.documentView = list }
        if !same { list.scroll(.zero) }
        if moved || !same { invalidateShadow() }
        if !isVisible {
            if CommandLine.arguments.contains("--diagnostics") { orderFrontRegardless() }
            else { makeKeyAndOrderFront(nil) }
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }) { monitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
                MainActor.assumeIsolated { if event.window !== self { self?.hide() } }
                return event
            }) { monitors.append(local) }
        }
        if let setup, isKeyWindow { makeFirstResponder(setup.firstInput) }
        if !same { glass.reveal(side == .above ? -5 : 5) }
        // The scroller hides itself, so show it once when there is more below.
        if !same, height > scroll.contentSize.height { scroll.flashScrollers() }
    }

    override func resignKey() {
        super.resignKey()
        if !monitors.isEmpty { hide() }
    }
    func hide() {
        guard !holding, isVisible || !monitors.isEmpty else { return }
        for token in monitors { NSEvent.removeMonitor(token) }
        monitors.removeAll()
        if let setup { makeFirstResponder(nil); setup.removeFromSuperview(); self.setup = nil }
        orderOut(nil)
        didHide?()
    }
    fileprivate func select(_ button: MenuButton?) {
        selected?.keyboardFocus = false; selected?.selected = false; selected = button; button?.selected = true
    }
    @objc private func choose(_ button: MenuButton) {
        guard let owner else { return }
        let item = button.item
        if case .link(let destination) = item.kind { item.run?(owner); owner.openMenu(destination); return }
        var stays = item.stay
        if case .toggle = item.kind { stays = true }
        if stays {
            holding = true
            item.run?(owner)
            holding = false
            let offset = scroll.documentVisibleRect.origin
            owner.openMenu(page)
            scroll.documentView?.scroll(offset)
            let chosen = buttons.first { $0.item.title == item.title }
            select(chosen)
            if let chosen { chosen.scrollToVisible(chosen.bounds) }
            return
        }
        hide()
        item.run?(owner)
    }
    @discardableResult override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        setup?.showFocus(firstResponder)
        return accepted
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let setup, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, let editor = firstResponder as? NSTextView {
            switch event.charactersIgnoringModifiers {
            case "a": editor.selectAll(nil)
            case "c": if page != .token { editor.copy(nil) }
            case "x": if page != .token { editor.cut(nil) }
            case "v": editor.paste(nil)
            case "\r": setup.save()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if setup != nil {
            if event.type == .keyDown && event.keyCode == 53 { owner?.openMenu(parentPage) }
            else { super.sendEvent(event) }
            return
        }
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { super.sendEvent(event); return }
        switch event.keyCode {
        case 53: hide()
        case 116, 121:
            let dy = scroll.contentSize.height * (event.keyCode == 116 ? -0.9 : 0.9)
            scroll.documentView?.scroll(CGPoint(x: 0, y: scroll.documentVisibleRect.minY + dy))
        case 123: if page != .main { owner?.openMenu(parentPage) } else { hide() }
        case 124: if let selected, case .link = selected.item.kind { choose(selected) }
        case 36, 76, 49: if let selected { choose(selected) }
        case 125, 126, 48:
            guard !buttons.isEmpty else { return }
            let forward = event.keyCode == 125 || (event.keyCode == 48 && !event.modifierFlags.contains(.shift))
            let i = buttons.firstIndex { $0 === selected } ?? (forward ? -1 : 0)
            let next = buttons[(i + (forward ? 1 : -1) + buttons.count) % buttons.count]
            select(next); next.keyboardFocus = true; next.scrollToVisible(next.bounds)
        default: super.sendEvent(event)
        }
    }
}

/// The one thing a notice offers to do about what it says.
@MainActor struct NoticeAction {
    let title: String
    /// It opens something outside Skynoob, so its button carries an arrow.
    let leaves: Bool
    let run: (MicPanel) -> Void
    private init(_ title: String, leaves: Bool, run: @escaping (MicPanel) -> Void) { self.title = title; self.leaves = leaves; self.run = run }
    init(_ page: MicPage) { self.init(page.rawValue, leaves: false) { $0.showMenu(page) } }
    init?(_ fix: Fix?) {
        switch fix {
        case .models?: self.init(.models)
        case .settings?: self.init(.settings)
        case .open(let words, let address)?:
            guard let url = URL(string: address) else { return nil }
            self.init(words, leaves: true) { _ in NSWorkspace.shared.open(url) }
        case .app(let words, let bundle)?:
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
            self.init(words, leaves: true) { _ in NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
        case nil: return nil
        }
    }
}

@MainActor private final class NoticeButton: NSButton {
    /// A card's button sits on a quiet wash so it reads as the thing to press; a pill's stays plain words.
    var filled = false { didSet { needsDisplay = true } }
    private var inside = false
    private var hover: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hover = area
    }
    override func mouseEntered(with event: NSEvent) { inside = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { inside = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        if filled {
            (inside || isHighlighted ? HaloInk.pressed : HaloInk.hover).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        }
        super.draw(dirtyRect)
    }
}

/// A short line above the control, or a card when there is something to do about it: what happened, what to do, and one button that goes there.
@MainActor final class HaloNotice: HaloSurface {
    private static let heading = NSFont.systemFont(ofSize: 13, weight: .semibold), note = NSFont.systemFont(ofSize: 13)
    private weak var panel: MicPanel?
    private let offer: NoticeAction?
    private let text: NSTextField
    private let more: NSTextField
    private let icon = NSImageView()
    private let dismiss = NSButton()
    private let action = NoticeButton()
    let warning: Bool
    let pending: Bool
    private var expiry: Task<Void, Never>?
    override var canBecomeKey: Bool { false }
    /// Its first line, which is what makes two notices the same one.
    var says: String { text.stringValue }
    private var card: Bool { !more.stringValue.isEmpty }

    init(_ title: String, detail: String = "", warning: Bool, pending: Bool = false, action offer: NoticeAction?, panel: MicPanel) {
        self.panel = panel; self.warning = warning; self.pending = pending; self.offer = offer
        text = NSTextField(wrappingLabelWithString: title)
        more = NSTextField(wrappingLabelWithString: detail)
        super.init(radius: 22)
        text.font = detail.isEmpty ? HaloInk.status : Self.heading; text.textColor = .labelColor
        more.font = Self.note; more.textColor = HaloInk.secondary; more.isHidden = detail.isEmpty
        for (label, lines) in [(text, 2), (more, 2)] {
            label.maximumNumberOfLines = lines; label.lineBreakMode = .byWordWrapping
            label.cell?.truncatesLastVisibleLine = true; label.toolTip = label.stringValue
        }
        icon.image = NSImage(systemSymbolName: warning ? "exclamationmark.triangle" : pending ? "ellipsis" : "checkmark", accessibilityDescription: nil)
        icon.contentTintColor = warning ? .labelColor : HaloInk.accent
        icon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        dismiss.title = ""; dismiss.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss")
        dismiss.contentTintColor = HaloInk.secondary; dismiss.isBordered = false
        dismiss.target = self; dismiss.action = #selector(closePill)
        for view in [text, more, icon, dismiss] { root.addSubview(view) }
        if let offer {
            action.title = offer.title; action.isBordered = false; action.font = .systemFont(ofSize: 12, weight: .semibold)
            action.contentTintColor = HaloInk.accent; action.target = self; action.action = #selector(openFix)
            action.filled = !detail.isEmpty
            if offer.leaves {
                action.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
                action.imagePosition = .imageTrailing; action.imageHugsTitle = true
                action.setAccessibilityLabel(offer.title + ", opens outside Skynoob")
            }
            root.addSubview(action)
        }
        // The countdown waits while the pointer rests on the notice, so it cannot vanish under a click.
        root.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    func measure(maxWidth: CGFloat) -> CGSize {
        guard card else { return pill(maxWidth) }
        let left: CGFloat = 36, pad: CGFloat = 13, most = min(maxWidth, 392) - left - 38
        func fit(_ label: NSTextField, in width: CGFloat) -> CGSize {
            let line = ceil((label.font ?? Self.note).boundingRectForFont.height)
            let need = label.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 600)) ?? CGSize(width: width, height: line)
            return CGSize(width: ceil(need.width) + 2, height: min(ceil(need.height), line * CGFloat(label.maximumNumberOfLines)))
        }
        // As wide as what it says, so a short error is a small card.
        let button: CGFloat = offer == nil ? 0 : 28, press = offer == nil ? 0 : action.intrinsicContentSize.width + 22
        let space = min(most, max(fit(text, in: most).width, fit(more, in: most).width, press, 170))
        let width = space + left + 38, top = fit(text, in: space).height, body = fit(more, in: space).height
        let size = CGSize(width: width, height: pad + top + 3 + body + (offer == nil ? 0 : 9 + button) + pad)
        text.frame = CGRect(x: left, y: size.height - pad - top, width: space, height: top)
        icon.frame = CGRect(x: 11, y: size.height - pad - 17, width: 18, height: 18)
        more.frame = CGRect(x: left, y: text.frame.minY - 3 - body, width: space, height: body)
        action.frame = CGRect(x: left, y: pad, width: min(space, press), height: button)
        dismiss.frame = CGRect(x: width - 36, y: size.height - 36, width: 32, height: 32)
        glass.cornerRadius = 20; root.layer?.cornerRadius = 20
        return size
    }
    private func pill(_ maxWidth: CGFloat) -> CGSize {
        let extra = offer == nil ? 0 : action.intrinsicContentSize.width + 12
        let space = max(32, maxWidth - 68 - extra)
        let content = text.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: space, height: 100)) ?? text.intrinsicContentSize
        let w = min(space, ceil(content.width) + 2), h = min(36, ceil(content.height))
        let size = CGSize(width: w + 68 + extra, height: max(36, h + 14))
        text.frame = CGRect(x: 32, y: floor((size.height - h)/2), width: w, height: h)
        icon.frame = CGRect(x: 10, y: (size.height - 18)/2, width: 18, height: 18)
        action.frame = CGRect(x: w + 34, y: (size.height - 32)/2, width: extra, height: 32)
        dismiss.frame = CGRect(x: size.width - 33, y: (size.height - 32)/2, width: 32, height: 32)
        glass.cornerRadius = size.height / 2; root.layer?.cornerRadius = glass.cornerRadius
        return size
    }
    func move(to frame: CGRect, animated: Bool) {
        if animated && isVisible && HaloInk.animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(frame, display: true)
            }
        } else { setFrame(frame, display: true) }
    }
    /// Long enough to read: a line as before, a card by how much it says.
    private var life: Double {
        guard warning || pending else { return 3 }
        guard card else { return 7 }
        let words = (text.stringValue + " " + more.stringValue).split(separator: " ").count
        return min(20, max(8, 3 + Double(words) * 0.4))
    }
    private func countdown(_ seconds: Double) {
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.closePill()
        }
    }
    override func mouseEntered(with event: NSEvent) { expiry?.cancel() }
    override func mouseExited(with event: NSEvent) { if isVisible, !ignoresMouseEvents { countdown(3) } }
    func appear() {
        orderFrontRegardless(); glass.reveal(-10)
        let spoken = card ? text.stringValue + ". " + more.stringValue : text.stringValue
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        countdown(life)
    }
    @objc private func closePill() { panel?.dismiss(self) }
    @objc private func openFix() {
        closePill()
        if let offer, let panel { offer.run(panel) }
    }
    func hide() {
        expiry?.cancel(); ignoresMouseEvents = true
        guard HaloInk.animate else { orderOut(nil); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            animator().alphaValue = 0
            animator().setFrameOrigin(CGPoint(x: frame.minX, y: frame.minY - 8))
        } completionHandler: { MainActor.assumeIsolated { self.orderOut(nil) } }
    }
}

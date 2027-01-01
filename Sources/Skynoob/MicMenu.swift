import Agent
import AppKit
import QuartzCore

enum MicPage: String {
    case addServer = "Add MCP server", token = "Server token", importSkills = "Import skills"
    case tools = "Tools", files = "Session files", skills = "Skills", servers = "MCP servers"
    case main = "Skynoob", models = "Model", voice = "Voice", sessions = "Sessions", settings = "Settings", drawings = "Erase drawings", timings = "Last request"
    case shortcut = "Start shortcut", help = "Help & feedback"
    case account = "Account"
    case requests = "Requests", updates = "Updates"
    case tasks = "Unfinished tasks", allSessions = "All sessions"

    static let tabs: [Self] = [.main, .sessions, .tools, .settings]
    var tabName: String { self == .main ? "Home" : rawValue }
    var parent: Self {
        switch self {
        case .files, .skills, .servers: .tools
        case .addServer, .token: .servers
        case .importSkills: .skills
        case .account: .models
        case .tasks, .allSessions: .sessions
        case .requests, .updates: .settings
        default: .main
        }
    }
    var tab: Self { Self.tabs.contains(self) ? self : parent.tab }
}

@MainActor struct MicItem {
    enum Kind {
        case button, link(MicPage), dropdown(ModelRankings.Role), toggle(Bool), check(Bool), separator, text, heading
        case session(id: String, stamp: String, current: Bool)
    }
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
        case .dropdown(let role): "dropdown " + role.rawValue
        case .link(let page): "link " + page.rawValue
        case .toggle(let on): "toggle \(on)"
        case .check(let on): "check \(on)"
        case .session(_, let stamp, let current): "session \(stamp) \(current)"
        case .separator: "separator"
        case .text: "text"
        case .heading: "heading"
        }
        return [state, title, detail ?? "", icon ?? "", String(enabled)].joined(separator: "\u{1}")
    }
    /// Which row of its page this is, so its view stays in place while what it shows changes.
    var slot: String {
        switch kind {
        case .separator: "separator"
        case .text, .heading: "text"
        case .link(let page): "link " + page.rawValue
        case .session(let id, _, _): "session " + id
        default: "row " + title
        }
    }
    var isHeading: Bool {
        switch kind {
        case .heading, .link(.allSessions): true
        default: false
        }
    }
    var isCurrent: Bool {
        switch kind {
        case .check(let selected), .session(_, _, let selected): selected
        default: false
        }
    }
    var height: CGFloat {
        switch kind {
        case .separator: 12
        case .heading, .link(.allSessions), .text: 30
        case .session: 36
        default: detail == nil ? 38 : 54
        }
    }
}

@MainActor private final class MenuContent: NSView {
    private var rules = [CGFloat]()
    private var rows = [String: [NSView]]()
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        MenuInk.secondary.setFill()
        for y in rules { CGRect(x: 14, y: y, width: bounds.width - 28, height: 0.5).fill() }
    }

    func render(_ items: [MicItem], actions: [MicItem], width: CGFloat, form: ToolSetup?) -> [MenuButton] {
        var old = rows, buttons = [MenuButton]()
        rows.removeAll(); rules.removeAll()
        var y: CGFloat = 0
        func row(_ item: MicItem, _ frame: CGRect, style: MenuButton.Style = .row) {
            let slot = style == .row ? item.slot : "action " + String(describing: style)
            let spare = old[slot]?.first
            if spare != nil { old[slot]?.removeFirst() }
            let view: NSView
            switch item.kind {
            case .text, .heading:
                let line = spare as? MenuLine ?? MenuLine()
                let heading = item.isHeading
                line.frame = frame.insetBy(dx: MenuInk.rowInset, dy: (frame.height - 18) / 2)
                line.show(item.title, font: heading ? SetupInk.strongSmall : SetupInk.small, ink: MenuInk.muted)
                view = line
            default:
                let button = spare as? MenuButton ?? MenuButton(item, style: style, frame: frame)
                button.show(item, style: style, frame: frame)
                if button.isEnabled { buttons.append(button) }
                view = button
            }
            if view.superview !== self { addSubview(view) }
            rows[slot, default: []].append(view)
        }
        if !actions.isEmpty {
            let half = (width - 10) / 2
            for (index, item) in actions.enumerated() {
                row(item, CGRect(x: CGFloat(index) * (half + 10), y: 0, width: half, height: 42), style: .action(index == 0))
            }
            y = 56
        }
        for item in items {
            if case .separator = item.kind { rules.append(y + item.height / 2) }
            else {
                if item.isHeading && y > 0 { y += 6 }
                row(item, CGRect(x: 0, y: y, width: width, height: item.height))
            }
            y += item.height
        }
        for view in old.values.joined() { view.removeFromSuperview() }
        if let form {
            if form.superview !== self { addSubview(form) }
            form.setFrameOrigin(CGPoint(x: 0, y: y))
            y += form.frame.height
        }
        frame = CGRect(x: 0, y: 0, width: width, height: y)
        needsDisplay = true
        return buttons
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

@MainActor final class MicMenu: NSPanel, @MainActor NSStatusItemExpandedInterfaceDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let root = MenuCanvas(), scroll = MenuScroll()
    private let mark = SetupMark(size: CGSize(width: 60, height: 60))
    private let heading = SetupInk.label("Skynoob", MenuInk.title, MenuInk.text, centered: false)
    private let activity = SetupInk.label("", SetupInk.small, MenuInk.muted, centered: false)
    private let tabs = MenuTabs()
    private let tabButtons = MicPage.tabs.map { MenuButton(MicItem($0.tabName, .link($0)), style: .tab(false)) }
    private let back = MenuButton(MicItem("Back", icon: "chevron.left"), style: .round)
    private let help = MenuButton(MicItem(MicPage.help.rawValue, .link(.help), icon: "questionmark"), style: .round)
    private let quit = MenuButton(MicItem("Quit Skynoob", icon: "power") { _ in NSApp.terminate(nil) }, style: .round)
    private var offsets = [MicPage: CGPoint]()
    private var buttons = [MenuButton]()
    private weak var selected: MenuButton?
    private weak var owner: App?
    private var monitors = [Any]()
    private var holding = false
    private var page: MicPage = .main
    private var beforeHelp: MicPage = .main
    private var setup: ToolSetup?
    private var parentPage: MicPage { page == .help ? beforeHelp : page.parent }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private final class MenuCanvas: NSView { override var isFlipped: Bool { true } }

    init(owner: App) {
        self.owner = owner
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .init(rawValue: NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false; isFloatingPanel = true; acceptsMouseMovedEvents = true
        backgroundColor = .clear; isOpaque = false; hasShadow = true; animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        contentView = root
        root.wantsLayer = true; root.layer?.cornerRadius = 24; root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true; root.layer?.backgroundColor = MenuInk.surface.cgColor
        root.layer?.borderWidth = 0.5; root.layer?.borderColor = MenuInk.edge.cgColor
        mark.setFrameOrigin(CGPoint(x: 8, y: 6))
        mark.place(CGPoint(x: 30, y: 30), scale: 0.27, glow: 0.24, seconds: 0)
        heading.wantsLayer = true
        scroll.wantsLayer = true; scroll.drawsBackground = false
        scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        scroll.verticalScroller?.controlSize = .small; scroll.scrollerKnobStyle = .light
        scroll.verticalScrollElasticity = .none; scroll.horizontalScrollElasticity = .none
        scroll.verticalLineScroll = 20
        for view in [mark, heading, activity, tabs, back, help, quit, scroll] { root.addSubview(view) }
        for button in tabButtons { tabs.addSubview(button) }
        if let button = status.button {
            button.image = Self.planet()
            button.toolTip = "Skynoob"; button.setAccessibilityLabel("Skynoob")
            status.expandedInterfaceDelegate = self
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reposition), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private static func planet() -> NSImage {
        let image = NSImage(size: CGSize(width: 20, height: 18), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.translateBy(x: 10, y: 9); c.rotate(by: OrbitArt.tilt)
            c.setFillColor(NSColor.black.cgColor); c.setStrokeColor(NSColor.black.cgColor)
            c.fillEllipse(in: CGRect(x: -6, y: -6, width: 12, height: 12))
            let ring = CGRect(x: -9.4, y: -2.9, width: 18.8, height: 5.8)
            c.saveGState(); c.clip(to: CGRect(x: -10, y: 0, width: 20, height: 8))
            c.setBlendMode(.clear); c.setLineWidth(3.6); c.strokeEllipse(in: ring); c.restoreGState()
            c.setLineWidth(1.4); c.strokeEllipse(in: ring)
            return true
        }
        image.isTemplate = true
        return image
    }
    func statusItem(_ statusItem: NSStatusItem, didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession) {
        show(.main)
    }
    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) { hide() }
    @objc private func reposition() { if isVisible { show(page) } }

    private func state(_ owner: App) -> String {
        let mode = owner.questioning ? "Waiting for reply" : owner.agent?.busy == true ? "Working" : owner.speech != nil ? "Listening" : "Ready"
        let temporary = owner.temporary != nil || owner.isolated || owner.defaults.bool(forKey: "temporarySession")
        return temporary ? mode + " · Temporary" : mode
    }
    func refreshModels() {
        if isVisible, !holding, [.main, .models, .requests, .account].contains(page) { show(page == .account ? .models : page) }
    }
    func updateActivity() {
        guard isVisible, !holding, let owner, activity.stringValue != state(owner) else { return }
        show(page)
    }
    private func header(_ owner: App, width: CGFloat) -> [MenuButton] {
        let nested = !MicPage.tabs.contains(page)
        mark.isHidden = nested; activity.isHidden = nested
        heading.stringValue = nested ? page.rawValue : "Skynoob"
        heading.frame = CGRect(x: 66, y: nested ? 22 : 12, width: width - 156, height: 28)
        activity.stringValue = state(owner)
        activity.frame = CGRect(x: 66, y: 40, width: width - 156, height: 18)
        if !nested { mark.show(owner.agent?.busy == true ? .working : owner.speech != nil ? .hearing : .rest) }
        back.isHidden = !nested; help.isHidden = page == .help || setup != nil
        let previous = MicItem("Back to " + parentPage.tabName, .link(parentPage), icon: "chevron.left")
        back.show(previous, style: .round, frame: CGRect(x: 18, y: 20, width: 32, height: 32))
        help.show(help.item, style: .round, frame: CGRect(x: width - 88, y: 20, width: 32, height: 32))
        quit.show(quit.item, style: .round, frame: CGRect(x: width - 48, y: 20, width: 32, height: 32))
        tabs.frame = CGRect(x: MenuInk.inset, y: 72, width: width - 2 * MenuInk.inset, height: 38)
        let active = page == .help ? nil : MicPage.tabs.firstIndex(of: page.tab)
        for (i, button) in tabButtons.enumerated() {
            let frame = HaloLayout.menuTab(i, count: tabButtons.count, in: tabs.bounds)
            button.show(button.item, style: .tab(i == active), frame: frame)
        }
        tabs.select(active.map { tabButtons[$0] })
        return tabButtons + [back, help, quit].filter { !$0.isHidden }
    }

    func show(_ destination: MicPage) {
        guard let owner, let button = status.button, let window = button.window, let screen = window.screen ?? NSScreen.main else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let frame = HaloLayout.menuFrame(below: anchor, in: screen.visibleFrame)
        let width = frame.width
        let top: CGFloat = 124
        let previous = page, returning = !MicPage.tabs.contains(page) && destination == parentPage
        let same = destination == page && isVisible
        if !same {
            if isVisible { offsets[page] = scroll.documentVisibleRect.origin } else { offsets.removeAll() }
            makeFirstResponder(nil); setup = nil; select(nil)
            if destination == .help { beforeHelp = page }
        }
        page = destination; title = page.rawValue
        if !same && page == .models { owner.modelMenu.update() }
        let inner = width - 2 * MenuInk.inset
        if !same {
            setup = owner.setup(page, width: inner)
        }
        let list = (same ? scroll.documentView as? MenuContent : nil) ?? MenuContent()
        let actions = page == .main ? owner.quickActions() : []
        let rows = list.render(owner.options(page), actions: actions, width: inner, form: setup)
        if self.frame != frame {
            setFrame(frame, display: false); invalidateShadow()
            // The native scroller expands on hover. Give it the entire trailing margin, never the rows.
            scroll.frame = CGRect(x: MenuInk.inset, y: top, width: inner + MenuInk.inset, height: max(0, frame.height - top - MenuInk.inset))
        }
        if scroll.documentView !== list { scroll.documentView = list }
        if !same { list.scroll(offsets[page] ?? .zero) }
        buttons = rows + header(owner, width: width)
        for button in buttons { button.target = self; button.action = #selector(choose(_:)) }
        if let selected, !buttons.contains(selected) { select(nil) }
        if !isVisible { present() }
        else {
            if !isKeyWindow && !holding { makeKey() }
            if !same {
                let nested = !MicPage.tabs.contains(page)
                let offset: CGFloat = returning ? -7 : nested ? 7 : 0
                MenuInk.arrive(scroll, from: offset)
                if nested || !MicPage.tabs.contains(previous) { MenuInk.arrive(heading, from: offset) }
            }
        }
        if !same, let setup, isKeyWindow { makeFirstResponder(setup.firstInput) }
    }
    private func present() {
        makeKeyAndOrderFront(nil)
        MenuInk.arrive(root, opacity: 0)
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window !== self, event.window !== self.status.button?.window else { return }
                self.hide()
            }
            return event
        }) { monitors.append(local) }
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
        status.expandedInterfaceSession?.cancel()
    }
    func hover(_ button: MenuButton?) {
        if selected?.keyboardFocus == true {
            guard NSApp.currentEvent?.type == .mouseMoved else { return }
            selected?.keyboardFocus = false
        }
        select(button)
    }
    private func select(_ button: MenuButton?) {
        if selected === button { return }
        selected?.keyboardFocus = false; selected?.selected = false; selected = button; button?.selected = true
    }
    @objc private func choose(_ button: MenuButton) {
        guard let owner, button.isEnabled else { return }
        var item = button.item
        if case .dropdown(let role) = item.kind {
            holding = true
            let choice = owner.modelMenu.pick(role, owner: owner, at: button)
            holding = false
            if !button.keyboardFocus {
                let hit = root.hitTest(mouseLocationOutsideOfEventStream)
                select(buttons.first { $0 === hit })
            }
            guard let choice else { return }
            item = choice
        }
        if case .link(let destination) = item.kind { item.run?(owner); owner.openMenu(destination); return }
        var stays = item.stay
        if case .toggle = item.kind { stays = true }
        if stays {
            holding = true
            item.run?(owner)
            holding = false
            let keyboard = button.keyboardFocus
            owner.openMenu(page)
            if !keyboard, case .dropdown = button.item.kind { return }
            let chosen = buttons.first { $0 === button } ?? buttons.first { $0.item.title == item.title }
            select(chosen)
            if let chosen, keyboard { chosen.keyboardFocus = true; scroll.reveal(chosen) }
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
        if event.type == .keyDown, event.modifierFlags.contains(.command), let digit = Int(event.charactersIgnoringModifiers ?? ""),
           MicPage.tabs.indices.contains(digit - 1) { show(MicPage.tabs[digit - 1]); return }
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
            scroll.move(to: scroll.documentVisibleRect.minY + dy)
        case 123: if page != .main { owner?.openMenu(parentPage) } else { hide() }
        case 124:
            if let selected {
                switch selected.item.kind {
                case .link, .dropdown: choose(selected)
                default: break
                }
            }
        case 36, 76, 49: if let selected { choose(selected) }
        case 125, 126, 48:
            guard !buttons.isEmpty else { return }
            let forward = event.keyCode == 125 || (event.keyCode == 48 && !event.modifierFlags.contains(.shift))
            let i = buttons.firstIndex { $0 === selected } ?? (forward ? -1 : 0)
            let next = buttons[(i + (forward ? 1 : -1) + buttons.count) % buttons.count]
            select(next); next.keyboardFocus = true; scroll.reveal(next)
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
    init(_ page: MicPage) { self.init(page.rawValue, leaves: false) { $0.owner?.openMenu(page) } }
    init?(_ fix: Fix?) {
        switch fix {
        case .models?: self.init(.models)
        case .settings?: self.init(.settings)
        case .open(let words, let address)?:
            guard URL(string: address) != nil else { return nil }
            self.init(words, leaves: true) { $0.owner?.openPage(address) }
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
    /// Up until it is taken down or closed, with no countdown.
    private let stays: Bool
    private var expiry: Task<Void, Never>?
    override var canBecomeKey: Bool { false }
    /// Its first line, which is what makes two notices the same one.
    var says: String { text.stringValue }
    private var card: Bool { !more.stringValue.isEmpty }

    init(_ title: String, detail: String = "", warning: Bool, pending: Bool = false, stays: Bool = false, action offer: NoticeAction?, panel: MicPanel) {
        self.panel = panel; self.warning = warning; self.pending = pending; self.stays = stays; self.offer = offer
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
        guard !stays else { return }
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

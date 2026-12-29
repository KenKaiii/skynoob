import Agent
import AppKit
import QuartzCore

/// Gets Skynoob a permission without the Mac's own request: opens its list in System Settings with the app's icon under it, to drop on the list.
/// It notices the permission arriving, and opens the app again when the Mac will not tell one that is already running.
@MainActor final class DropGuide {
    /// As the list in Settings has it: a copy built on this Mac is called Skynoob Dev there.
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Skynoob"
    private static let settings = "com.apple.systempreferences"
    private let busy: () -> Bool
    private let reopen: () -> Void
    private var tasks = [Task<Void, Never>]()
    private var panel: DropPanel?

    init(busy: @escaping () -> Bool, reopen: @escaping () -> Void) { self.busy = busy; self.reopen = reopen }

    /// `done` hears whether it was given; a restart or a newer request ends this one without a word.
    func open(_ need: Need, then done: @escaping (Bool) -> Void = { _ in }) {
        close()
        guard let page = URL(string: need.pane) else { return }
        // Dragging needs a pointer. The Mac's own request puts the app in the list, where VoiceOver can switch it on.
        if NSWorkspace.shared.isVoiceOverEnabled {
            if need == .screen { ScreenAccess().enable(allowRequest: true) } else { Permissions.askControl() }
        }
        NSWorkspace.shared.open(page)
        let panel = DropPanel()
        self.panel = panel
        tasks = [Task { [weak self] in
            let given = await Self.follow(panel, until: need)
            guard !Task.isCancelled else { return }
            self?.close(); done(given)
        }, Task { [weak self] in
            var asked = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                let now = ProcessInfo.processInfo.systemUptime
                guard let self, !Task.isCancelled else { return }
                // Asked at once after a drop, so the restart comes before the Mac's own offer of one is read.
                guard now - asked > (now - panel.dropped < 5 ? 0 : 1), !busy() else { continue }
                asked = now
                guard await Self.fresh().contains(need), !Task.isCancelled, !need.allowed else { continue }
                await Self.leaveSettings()
                close(); reopen(); return
            }
        }]
    }
    func close() {
        for task in tasks { task.cancel() }
        tasks = []
        panel?.orderOut(nil); panel = nil
    }

    /// Settings also offers to quit and reopen the app. Pressed after the restart, that closes the new copy and opens nothing, so Settings goes first.
    private static func leaveSettings() async {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: settings).first else { return }
        app.terminate()
        for _ in 0..<3 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
        // With that offer on screen it does not quit when asked. It has nothing unsaved.
        if !app.isTerminated { app.forceTerminate() }
    }
    /// Keeps the icon under the Settings window while that is in front. True once the permission is there, false when the window has gone.
    private static func follow(_ panel: DropPanel, until need: Need) async -> Bool {
        var seen = ProcessInfo.processInfo.systemUptime + 8, moved = 0.0
        while !Task.isCancelled {
            if need.allowed { return true }
            let now = ProcessInfo.processInfo.systemUptime
            if let window = window() {
                seen = max(seen, now)
                let screen = NSScreen.screens.max { $0.frame.intersection(window).width < $1.frame.intersection(window).width }
                let place = DropPlace.under(window, size: DropPanel.size, in: screen?.visibleFrame ?? window)
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != settings { panel.orderOut(nil) }
                else if !panel.isVisible { panel.arrive(at: place) }
                else if panel.frame != place { panel.setFrame(place, display: true); moved = now }
            } else {
                panel.orderOut(nil)
                if now - seen > 2 { return false }
            }
            try? await Task.sleep(for: .milliseconds(now - moved < 0.5 ? 8 : 80))
        }
        return false
    }
    /// The Settings window in this app's coordinates. Where a window is needs no permission to read.
    private static func window() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: settings).first?.processIdentifier, let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let frames = list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        // A sheet asking for a password is a window of its own, smaller than the one it belongs to.
        guard let frame = frames.max(by: { $0.width * $0.height < $1.width * $1.height }), frame.height > 200 else { return nil }
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
    /// What the Mac tells a copy of the app started now. A running one can go on hearing no after the owner has said yes.
    private nonisolated static func fresh() async -> Set<Need> {
        await Task.detached {
            let copy = Process(), said = Pipe()
            copy.executableURL = Bundle.main.executableURL; copy.arguments = ["--allowed"]
            copy.standardInput = FileHandle.nullDevice; copy.standardOutput = said; copy.standardError = FileHandle.nullDevice
            guard (try? copy.run()) != nil else { return [] }
            let words = said.fileHandleForReading.readDataToEndOfFile()
            copy.waitUntilExit()
            return Need.read(String(bytes: words, encoding: .utf8) ?? "")
        }.value
    }
}

/// The small window with the icon in it. It never takes the keyboard, so System Settings stays in front while the icon is dragged.
@MainActor private final class DropPanel: NSPanel {
    static let size = CGSize(width: 400, height: 120)
    private final class Back: NSView { override var isFlipped: Bool { true } }
    /// When the icon was last let go over something that took it.
    private(set) var dropped = -Double.infinity
    override var canBecomeKey: Bool { false }

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .floating; hidesOnDeactivate = false; isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        let back = Back(frame: CGRect(origin: .zero, size: Self.size))
        back.wantsLayer = true
        back.layer?.backgroundColor = Nimbus.night.cgColor
        back.layer?.cornerRadius = 24; back.layer?.cornerCurve = .continuous
        back.layer?.borderColor = SetupInk.rim.cgColor; back.layer?.borderWidth = 0.5
        let words = SetupInk.label("Drag \(DropGuide.name) into the list above", SetupInk.strongBody)
        words.sizeToFit()
        let start = (Self.size.width - words.frame.width - 24) / 2
        words.setFrameOrigin(CGPoint(x: start + 24, y: 16))
        let arrow = NSImageView(frame: CGRect(x: start, y: 16, width: 18, height: words.frame.height))
        arrow.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)
        arrow.symbolConfiguration = .init(pointSize: 14, weight: .bold); arrow.contentTintColor = Nimbus.accent
        arrow.wantsLayer = true
        let tile = DropTile(frame: CGRect(x: 12, y: 48, width: Self.size.width - 24, height: 60))
        tile.onDrop = { [weak self] in self?.dropped = ProcessInfo.processInfo.systemUptime }
        for view in [words, arrow, tile] { back.addSubview(view) }
        contentView = back
        guard HaloInk.animate else { return }
        let nudge = CABasicAnimation(keyPath: "transform.translation.y")
        nudge.fromValue = 2; nudge.toValue = -3; nudge.duration = 0.7
        nudge.autoreverses = true; nudge.repeatCount = .infinity; nudge.timingFunction = SetupInk.calm
        nudge.isRemovedOnCompletion = false
        arrow.layer?.add(nudge, forKey: "nudge")
    }

    func arrive(at place: CGRect) {
        setFrame(place, display: true)
        alphaValue = HaloInk.animate ? 0 : 1
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HaloInk.animate ? 0.25 : 0
            animator().alphaValue = 1
        }
    }
}

/// The app as it will look in the list. Dragging any part of it drags the app itself, as from the Finder.
@MainActor private final class DropTile: NSView, NSDraggingSource {
    var onDrop: (() -> Void)?
    private let icon = NSImageView(frame: CGRect(x: 14, y: 10, width: 40, height: 40))
    private var inside = false { didSet { layer?.backgroundColor = (inside ? SetupInk.strong : SetupInk.glass).cgColor } }
    override var isFlipped: Bool { true }

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14; layer?.cornerCurve = .continuous
        layer?.backgroundColor = SetupInk.glass.cgColor
        icon.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let name = SetupInk.label(DropGuide.name, SetupInk.strongBody, centered: false)
        name.frame = CGRect(x: 66, y: 20, width: 240, height: 20)
        let grip = NSImageView(frame: CGRect(x: bounds.width - 38, y: 20, width: 20, height: 20))
        grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)
        grip.symbolConfiguration = .init(pointSize: 14, weight: .medium); grip.contentTintColor = SetupInk.dim
        for view in [icon, name, grip] { view.setAccessibilityElement(false); addSubview(view) }
        setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("\(DropGuide.name). Drag it into the list above.")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with event: NSEvent) { inside = true }
    override func mouseExited(with event: NSEvent) { inside = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL), spot = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: spot.x - 28, y: spot.y - 28, width: 56, height: 56), contents: icon.image)
        beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { icon.alphaValue = 0.35 }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        icon.alphaValue = 1; inside = false
        if !operation.isEmpty { onDrop?() }
    }
}

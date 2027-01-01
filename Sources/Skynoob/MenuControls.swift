import Agent
import AppKit

@MainActor enum MenuInk {
    static let title = NSFont.systemFont(ofSize: 21, weight: .semibold)
    static let name = NSFont.systemFont(ofSize: 14, weight: .medium)
    static let action = NSFont.systemFont(ofSize: 14, weight: .semibold)
    static let stamp = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    static let surface = Nimbus.color(0x1d1d1f), track = Nimbus.color(0x131314)
    static let text = Nimbus.color(0xf5f5f5), muted = Nimbus.color(0xbcbcbf), disabled = Nimbus.color(0xa8a8ac)
    static let secondary = NSColor.white.withAlphaComponent(0.10), edge = NSColor.white.withAlphaComponent(0.21)
    static let fieldEdge = NSColor.white.withAlphaComponent(0.39)
    static let hover: Float = 0.075, active: Float = 0.14, tab: Float = 0.17
    static let inset: CGFloat = 16, rowInset: CGFloat = 12, focusWidth: CGFloat = 1.5
    static let quick = 0.15, settle = 0.20
    static let ease = CAMediaTimingFunction(controlPoints: 0, 0, 0.2, 1)

    static func arrive(_ view: NSView, from x: CGFloat = 0, opacity: Float = 0.45) {
        guard HaloInk.animate, let layer = view.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity; fade.toValue = 1; fade.duration = quick; fade.timingFunction = ease
        layer.add(fade, forKey: "arrive")
        guard x != 0 else { layer.removeAnimation(forKey: "slide"); return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = x; slide.toValue = 0; slide.duration = settle; slide.timingFunction = ease
        layer.add(slide, forKey: "slide")
    }

    static func fade(_ layer: CALayer, visible: Bool) {
        fade(layer, to: visible ? 1 : 0, duration: visible ? quick : settle)
    }
    static func fade(_ layer: CALayer, to end: Float, duration: Double = quick) {
        guard layer.opacity != end else { return }
        let start = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.opacity = end
        CATransaction.commit()
        if duration > 0 && HaloInk.animate {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = start; fade.toValue = end
            fade.duration = duration
            fade.timingFunction = ease
            layer.add(fade, forKey: "opacity")
        } else { layer.removeAnimation(forKey: "opacity") }
    }
}

@MainActor final class MenuTabs: NSView {
    private let indicator = CALayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = MenuInk.track.cgColor
        indicator.backgroundColor = NSColor.white.cgColor; indicator.opacity = 0
        layer?.addSublayer(indicator)
    }
    required init?(coder: NSCoder) { nil }

    func select(_ button: MenuButton?) {
        layer?.cornerRadius = bounds.height / 2
        let visible = window?.isVisible == true
        if let target = button?.frame, target != indicator.frame {
            let start = indicator.presentation()?.position.x ?? indicator.position.x
            let slide = visible && indicator.opacity > 0 && indicator.bounds.size == target.size && HaloInk.animate
            CATransaction.begin(); CATransaction.setDisableActions(true)
            indicator.frame = target; indicator.cornerRadius = target.height / 2
            CATransaction.commit()
            if slide {
                let move = CABasicAnimation(keyPath: "position.x")
                move.fromValue = start; move.toValue = target.midX; move.duration = MenuInk.settle
                move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                indicator.add(move, forKey: "move")
            } else { indicator.removeAnimation(forKey: "move") }
        }
        MenuInk.fade(indicator, to: button == nil ? 0 : MenuInk.tab, duration: visible ? MenuInk.quick : 0)
    }
}

// Supplied names, paths and errors can be any length. Keep the full line available to pan.
@MainActor final class MenuLine: NSView {
    private let label = NSTextField(labelWithString: "")
    private let edges = CAGradientLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        label.usesSingleLineMode = true
        addSubview(label)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ text: String, font: NSFont = SetupInk.small, ink: NSColor = MenuInk.muted, alignment: NSTextAlignment = .left) {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        label.stringValue = line
        label.font = font; label.textColor = ink
        label.alignment = alignment
        let width = ceil(label.intrinsicContentSize.width)
        label.frame = CGRect(x: 0, y: 0, width: max(width, bounds.width), height: bounds.height)
        toolTip = width > bounds.width ? text : nil
        if width > bounds.width {
            wantsLayer = true
            edges.frame = bounds
            edges.startPoint = CGPoint(x: 0, y: 0.5); edges.endPoint = CGPoint(x: 1, y: 0.5)
            edges.locations = [0, 0.06, 0.94, 1]
            layer?.mask = edges
            updateEdges()
        } else { layer?.mask = nil }
    }
    private func updateEdges() {
        let solid = NSColor.black.cgColor, clear = NSColor.clear.cgColor
        CATransaction.begin(); CATransaction.setDisableActions(true)
        edges.colors = [label.frame.minX < 0 ? clear : solid, solid, solid, label.frame.maxX > bounds.width ? clear : solid]
        CATransaction.commit()
    }
    func pan(_ delta: CGFloat) {
        guard label.frame.width > bounds.width else { return }
        label.setFrameOrigin(CGPoint(x: min(0, max(bounds.width - label.frame.width, label.frame.minX + delta)), y: 0))
        updateEdges()
    }
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { pan(event.scrollingDeltaX) }
        else { nextResponder?.scrollWheel(with: event) }
    }
}

@MainActor final class MenuButton: NSButton {
    enum Style: Equatable { case row, round, tab(Bool), action(Bool) }
    private(set) var item: MicItem
    private var style: Style
    private var hover: NSTrackingArea?
    private var toggle: NSSwitch?
    private let name = MenuLine(), detail = MenuLine()
    private let highlight = CALayer(), focus = CALayer(), dot = CALayer()
    var keyboardFocus = false { didSet { MenuInk.fade(focus, visible: keyboardFocus) } }
    var selected = false { didSet { updateHighlight() } }
    override var isFlipped: Bool { true }

    init(_ item: MicItem, style: Style = .row, frame: CGRect = .zero) {
        self.item = item; self.style = style
        super.init(frame: frame)
        title = ""; isBordered = false; focusRingType = .none; wantsLayer = true
        for part in [highlight, focus, dot] { part.opacity = 0; layer?.addSublayer(part) }
        dot.backgroundColor = Nimbus.accent.cgColor; dot.cornerRadius = 2
        focus.borderWidth = MenuInk.focusWidth
        build()
    }
    required init?(coder: NSCoder) { nil }
    func show(_ next: MicItem, style: Style = .row, frame: CGRect) {
        let changed = next.look != item.look || frame.size != self.frame.size || style != self.style
        item = next; self.frame = frame; self.style = style
        if changed { build() }
    }
    private func symbol(_ name: String, _ x: CGFloat, _ color: NSColor, size: CGFloat = 15) {
        let side: CGFloat = 18
        let image = NSImageView(frame: CGRect(x: x, y: (frame.height - side) / 2, width: side, height: side))
        image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image.symbolConfiguration = .init(pointSize: size, weight: .medium)
        image.contentTintColor = color
        addSubview(image)
    }
    private var shape: CGRect { style == .row ? bounds.insetBy(dx: 0, dy: 2) : bounds }
    private var radius: CGFloat { style == .row ? 10 : bounds.height / 2 }
    private func updateHighlight() {
        let hovered = selected && isEnabled && style != .tab(true)
        let opacity = item.isCurrent ? MenuInk.active : (hovered ? MenuInk.hover : 0)
        MenuInk.fade(highlight, to: opacity, duration: window?.isVisible == true ? MenuInk.quick : 0)
    }
    private func sessionLine(_ text: String) {
        let width = (text as NSString).size(withAttributes: [.font: MenuInk.stamp]).width + 5
        var line = bounds
        if item.isHeading {
            symbol("chevron.right", bounds.maxX - 30, MenuInk.muted, size: 10)
            line.size.width -= 16
        }
        let row = HaloLayout.sessionRow(in: line, stampWidth: width)
        name.frame = row.title; detail.frame = row.stamp.insetBy(dx: 0, dy: 1)
        name.show(item.title, font: item.isHeading ? SetupInk.strongSmall : HaloInk.body, ink: item.isHeading ? MenuInk.muted : MenuInk.text)
        detail.show(text, font: MenuInk.stamp, alignment: .right)
        if name.superview == nil { addSubview(name) }
        addSubview(detail)
    }
    private func showToggle(_ on: Bool) {
        setAccessibilityRole(.checkBox); setAccessibilityValue(on ? 1 : 0)
        let control = toggle ?? NSSwitch()
        control.controlSize = .small; control.isEnabled = isEnabled
        control.setAccessibilityElement(false); control.sizeToFit()
        control.setFrameOrigin(CGPoint(x: bounds.width - MenuInk.rowInset - control.frame.width, y: (bounds.height - control.frame.height) / 2))
        if control.superview == nil {
            toggle = control; control.state = on ? .on : .off
            addSubview(control)
        } else if control.state != (on ? .on : .off) {
            if HaloInk.animate { control.animator().state = on ? .on : .off }
            else { control.state = on ? .on : .off }
        }
    }
    private func build() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        highlight.frame = shape; highlight.cornerRadius = radius
        highlight.backgroundColor = (style == .action(true) ? NSColor.black : .white).cgColor
        focus.frame = shape; focus.cornerRadius = radius
        focus.borderColor = (style == .action(true) ? MenuInk.track : Nimbus.accent).cgColor
        dot.frame = CGRect(x: 5, y: bounds.midY - 2, width: 4, height: 4)
        CATransaction.commit()
        MenuInk.fade(dot, to: item.isCurrent ? 1 : 0, duration: window?.isVisible == true ? MenuInk.quick : 0)
        switch item.kind {
        case .toggle: break
        default: toggle = nil
        }
        for view in subviews where view !== toggle && view !== name { view.removeFromSuperview() }
        isEnabled = item.enabled; needsDisplay = true
        updateHighlight()
        setAccessibilityRole(.button); setAccessibilityValue(nil)
        let label = [item.title, item.detail].compactMap { $0 }.joined(separator: ", ")
        setAccessibilityLabel(label); toolTip = nil
        let middle = (frame.height - 18) / 2
        var left = MenuInk.rowInset, right = frame.width - MenuInk.rowInset
        switch style {
        case .round:
            if let icon = item.icon { symbol(icon, (frame.width - 18) / 2, MenuInk.text) }
            toolTip = item.title
            return
        case .tab(let current):
            setAccessibilityRole(.radioButton); setAccessibilityValue(current ? 1 : 0)
            name.frame = CGRect(x: 0, y: middle, width: frame.width, height: 18)
            name.show(item.title, font: SetupInk.strongSmall, ink: current ? MenuInk.text : MenuInk.muted, alignment: .center)
        case .action(let primary):
            let ink = primary ? MenuInk.track : MenuInk.text
            let width = ceil((item.title as NSString).size(withAttributes: [.font: MenuInk.action]).width) + 5
            let gap: CGFloat = item.icon == nil ? 0 : 24
            let start = floor((frame.width - width - gap) / 2)
            if let icon = item.icon { symbol(icon, start, ink, size: 14) }
            name.frame = CGRect(x: start + gap, y: middle, width: width, height: 18)
            name.show(item.title, font: MenuInk.action, ink: ink)
        case .row:
            if case .session(_, let stamp, let current) = item.kind {
                setAccessibilityRole(.radioButton); setAccessibilityValue(current ? 1 : 0)
                sessionLine(stamp); toolTip = label
                return
            }
            if item.isHeading, let line = item.detail { sessionLine(line); return }
            if let icon = item.icon { symbol(icon, left, isEnabled ? MenuInk.muted : MenuInk.disabled); left += 28 }
            switch item.kind {
            case .dropdown:
                setAccessibilityRole(.popUpButton)
                setAccessibilityValue(item.detail)
                symbol("chevron.up.chevron.down", right - 18, MenuInk.muted, size: 12); right -= 26
            case .link:
                if isEnabled { symbol("chevron.right", right - 18, MenuInk.disabled, size: 11) }
                right -= 22
            case .toggle(let on):
                showToggle(on); right -= 52
            case .check(let checked):
                setAccessibilityRole(.radioButton); setAccessibilityValue(checked ? 1 : 0)
            default: break
            }
            let width = max(0, right - left)
            name.frame = CGRect(x: left, y: item.detail == nil ? middle : middle - 10, width: width, height: 18)
            name.show(item.title, font: MenuInk.name, ink: isEnabled ? MenuInk.text : MenuInk.disabled)
            if let line = item.detail {
                detail.frame = CGRect(x: left, y: middle + 10, width: width, height: 18)
                detail.show(line, ink: isEnabled ? MenuInk.muted : MenuInk.disabled); addSubview(detail)
            }
            if name.toolTip != nil || (item.detail != nil && detail.toolTip != nil) { toolTip = label }
        }
        if name.superview == nil { addSubview(name) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hover = area
    }
    override func mouseEntered(with event: NSEvent) { if isEnabled { (window as? MicMenu)?.hover(self) } }
    override func mouseMoved(with event: NSEvent) { if isEnabled { (window as? MicMenu)?.hover(self) } }
    override func mouseExited(with event: NSEvent) { if selected { (window as? MicMenu)?.hover(nil) } }
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { name.pan(event.scrollingDeltaX); detail.pan(event.scrollingDeltaX) }
        else { super.scrollWheel(with: event) }
    }
    // Native :focus-visible outline when Tab moves through form controls.
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted && NSApp.currentEvent?.type == .keyDown { keyboardFocus = true }
        return accepted
    }
    override func resignFirstResponder() -> Bool { keyboardFocus = false; return super.resignFirstResponder() }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius)
        if case .action(let primary) = style {
            (primary ? MenuInk.text : MenuInk.secondary).setFill(); path.fill()
        }
        if isHighlighted {
            (style == .action(true) ? NSColor.black : NSColor.white).withAlphaComponent(0.06).setFill()
            path.fill()
        }
    }
}

@MainActor final class MenuScroll: NSScrollView {
    func move(to y: CGFloat) {
        let limit = max(0, (documentView?.bounds.height ?? 0) - contentSize.height)
        let point = CGPoint(x: 0, y: min(limit, max(0, y)))
        guard HaloInk.animate else { documentView?.scroll(point); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MenuInk.settle
            context.timingFunction = MenuInk.ease
            contentView.animator().setBoundsOrigin(point)
        }
    }
    func reveal(_ button: MenuButton) {
        guard button.superview === documentView else { return }
        let rect = documentVisibleRect
        if button.frame.minY < rect.minY { move(to: button.frame.minY) }
        else if button.frame.maxY > rect.maxY { move(to: button.frame.maxY - rect.height) }
    }
    override func scrollWheel(with event: NSEvent) {
        // The trackpad already provides a precise, decelerating stream of positions.
        if event.hasPreciseScrollingDeltas { super.scrollWheel(with: event) }
        else { move(to: documentVisibleRect.minY - event.scrollingDeltaY * verticalLineScroll) }
    }
}

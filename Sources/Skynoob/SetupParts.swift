import Agent
import AppKit
import QuartzCore

/// Ink for the setup window: light writing on the dark Ember sky.
@MainActor enum SetupInk {
    static func ink(_ alpha: CGFloat = 1) -> NSColor { alpha == 1 ? Nimbus.frost : Nimbus.frost.withAlphaComponent(alpha) }
    static let soft = ink(0.76), dim = ink(0.62), glass = ink(0.09), strong = ink(0.17), press = ink(0.26), rim = ink(0.2), rule = ink(0.1)
    static let pane = Nimbus.color(0x120601).withAlphaComponent(0.42), warn = Nimbus.color(0xffd161)
    static let display = NSFont.systemFont(ofSize: 40, weight: .semibold), title = NSFont.systemFont(ofSize: 26, weight: .semibold)
    static let body = NSFont.systemFont(ofSize: 15), strongBody = NSFont.systemFont(ofSize: 15, weight: .semibold)
    static let small = NSFont.systemFont(ofSize: 13), strongSmall = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let tiny = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let ease = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.3, 1)
    static let calm = CAMediaTimingFunction(controlPoints: 0.45, 0.05, 0.25, 1)

    static func label(_ text: String, _ font: NSFont, _ color: NSColor = ink(), centered: Bool = true) -> NSTextField {
        let label = SetupLabel(labelWithString: text)
        label.font = font; label.textColor = color
        label.alignment = centered ? .center : .left
        label.lineBreakMode = .byTruncatingTail
        return label
    }
    /// One element coming in: it fades up from a little below, later the further down the step it sits.
    static func rise(_ view: NSView, order: Int, lead: Double = 0.26, gap: Double = 0.085) {
        guard HaloInk.animate, let layer = view.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity"), lift = CABasicAnimation(keyPath: "transform.translation.y")
        // No end value: a button that is not ready yet stays dim as it comes in.
        fade.fromValue = 0
        lift.fromValue = 14; lift.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [fade, lift]; group.duration = 0.95
        group.beginTime = CACurrentMediaTime() + lead + Double(order) * gap
        group.fillMode = .backwards; group.timingFunction = ease
        layer.add(group, forKey: "rise")
    }
}

/// A small turning arc for "this is being checked".
/// Writing is part of the background: dragging it drags the window.
final class SetupLabel: NSTextField {
    override var mouseDownCanMoveWindow: Bool { true }
}

@MainActor final class SetupSpinner: NSView {
    private let arc = CAShapeLayer()
    init(side: CGFloat, color: NSColor = SetupInk.ink()) {
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        arc.frame = bounds
        arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
        arc.fillColor = nil; arc.lineWidth = 2; arc.lineCap = .round
        arc.strokeColor = color.cgColor; arc.strokeEnd = 0.7
        layer?.addSublayer(arc)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        arc.removeAllAnimations()
        guard window != nil, HaloInk.animate else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0; turn.toValue = -2 * Double.pi; turn.duration = 0.8; turn.repeatCount = .infinity
        arc.add(turn, forKey: "turn")
    }
}

@MainActor final class SetupButton: NSButton {
    enum Look { case primary, quiet, chip, round }
    private let look: Look
    private var inside = false
    private var hover: NSTrackingArea?
    private var spinner: SetupSpinner?
    private let halo = CAShapeLayer()
    var onPress: (() -> Void)?
    var busy = false { didSet { if busy != oldValue { refresh() } } }
    override var title: String { didSet { refresh() } }
    /// Opens a list, and says so with a small arrow.
    var opens = false { didSet { if opens != oldValue { refresh() } } }
    override var isEnabled: Bool { didSet { refresh() } }

    init(_ title: String, look: Look, symbol: String? = nil) {
        self.look = look
        super.init(frame: .zero)
        isBordered = false; wantsLayer = true
        // The Mac's own focus ring is blue; this one is ours, and only shows when Tab brought the focus here.
        focusRingType = .none
        halo.fillColor = nil; halo.strokeColor = Nimbus.accent.cgColor; halo.lineWidth = 2; halo.isHidden = true
        layer?.addSublayer(halo)
        self.title = title
        setAccessibilityLabel(title)
        if let symbol { show(symbol: symbol) }
        target = self; action = #selector(pressed)
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { nil }

    func show(symbol: String) {
        let look = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium).applying(.init(paletteColors: [SetupInk.ink()]))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look)
        needsDisplay = true
    }
    @objc private func pressed() { if !busy { onPress?() } }
    private var face: NSFont { look == .primary ? SetupInk.strongBody : look == .chip ? SetupInk.strongSmall : SetupInk.small }
    private var written: NSAttributedString {
        let text = NSMutableAttributedString(string: title, attributes: [.font: face, .foregroundColor: look == .primary ? Nimbus.night : SetupInk.ink()])
        let arrow = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold).applying(.init(paletteColors: [SetupInk.ink()]))
        guard opens, let image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(arrow) else { return text }
        let mark = NSTextAttachment()
        mark.image = image
        mark.bounds = CGRect(origin: CGPoint(x: 0, y: (face.capHeight - image.size.height) / 2), size: image.size)
        text.append(NSAttributedString(string: "  ", attributes: [.font: face]))
        text.append(NSAttributedString(attachment: mark))
        return text
    }
    override var intrinsicContentSize: NSSize {
        switch look {
        case .primary: NSSize(width: 184, height: 44)
        case .round: NSSize(width: 32, height: 32)
        case .chip: NSSize(width: ceil(written.size().width) + 28, height: 30)
        case .quiet: NSSize(width: ceil(written.size().width) + 24, height: 24)
        }
    }
    private func refresh() {
        spinner?.removeFromSuperview(); spinner = nil
        if busy {
            let turning = SetupSpinner(side: 14, color: Nimbus.night)
            addSubview(turning); spinner = turning
        }
        alphaValue = busy ? 0.82 : isEnabled ? 1 : look == .primary ? 0.36 : 0.4
        invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true
    }
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        let event = NSApp.currentEvent
        halo.isHidden = !(took && event?.type == .keyDown && event?.keyCode == 48)
        return took
    }
    override func resignFirstResponder() -> Bool { halo.isHidden = true; return super.resignFirstResponder() }
    override func layout() {
        super.layout()
        let around = bounds.insetBy(dx: -4, dy: -4)
        halo.frame = bounds
        halo.path = CGPath(roundedRect: around, cornerWidth: around.height / 2, cornerHeight: around.height / 2, transform: nil)
        guard let spinner else { return }
        let width = written.size().width + 22
        spinner.setFrameOrigin(CGPoint(x: (bounds.width - width) / 2, y: (bounds.height - 14) / 2))
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hover = area
    }
    override func mouseEntered(with event: NSEvent) { inside = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { inside = false; needsDisplay = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        let lit = isEnabled && (inside || isHighlighted)
        switch look {
        case .primary: (lit ? NSColor.white : SetupInk.ink()).setFill(); shape.fill()
        case .chip: (isHighlighted || lit ? SetupInk.press : SetupInk.strong).setFill(); shape.fill()
        case .round:
            (isHighlighted ? SetupInk.press : lit ? SetupInk.strong : SetupInk.glass).setFill(); shape.fill()
            SetupInk.rim.setStroke(); shape.lineWidth = 0.5; shape.stroke()
        case .quiet: if lit { SetupInk.glass.setFill(); shape.fill() }
        }
        if look == .round, let image {
            let size = image.size
            image.draw(in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
            return
        }
        let text = written, size = text.size()
        let shift: CGFloat = spinner == nil ? 0 : 11
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2 + shift, y: (bounds.height - size.height) / 2))
    }
}

/// One line of the setup: a permission or a model, with what it is for and the one thing to press.
@MainActor final class SetupRow: NSView {
    enum State: Equatable { case action(String, enabled: Bool = true), choice(String), waiting, done }
    private let name: String
    private let detail = SetupInk.label("", SetupInk.small, SetupInk.soft, centered: false)
    private let chip = SetupButton("", look: .chip)
    private let spinner = SetupSpinner(side: 16)
    private let check = NSView()
    var onPress: (() -> Void)? { get { chip.onPress } set { chip.onPress = newValue } }
    var state = State.action("") { didSet { if state != oldValue { show(popping: state == .done) } } }
    override var isFlipped: Bool { true }

    init(_ name: String, symbol: String, detail text: String = "", badge: String? = nil) {
        self.name = name
        super.init(frame: CGRect(x: 0, y: 0, width: 440, height: 64))
        wantsLayer = true
        layer?.cornerRadius = 16; layer?.cornerCurve = .continuous
        layer?.backgroundColor = SetupInk.pane.cgColor
        layer?.borderColor = SetupInk.rim.cgColor; layer?.borderWidth = 0.5
        let glyph = NSView(frame: CGRect(x: 14, y: 14, width: 36, height: 36))
        glyph.wantsLayer = true; glyph.layer?.cornerRadius = 18; glyph.layer?.backgroundColor = SetupInk.glass.cgColor
        let icon = NSImageView(frame: glyph.bounds)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium); icon.contentTintColor = SetupInk.ink()
        glyph.addSubview(icon)
        let title = SetupInk.label(name, SetupInk.strongBody, centered: false)
        title.frame = CGRect(x: 62, y: 12, width: 260, height: 20)
        detail.stringValue = text
        check.frame = CGRect(x: 396, y: 18, width: 28, height: 28)
        check.wantsLayer = true; check.layer?.cornerRadius = 14; check.layer?.backgroundColor = Nimbus.accent.cgColor
        let tick = NSImageView(frame: check.bounds)
        tick.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        tick.symbolConfiguration = .init(pointSize: 12, weight: .bold); tick.contentTintColor = Nimbus.night
        check.addSubview(tick)
        spinner.setFrameOrigin(CGPoint(x: 402, y: 24))
        for view in [glyph, title, detail, chip, spinner, check] { addSubview(view) }
        if let badge {
            // A small mark beside the name, for the way in the app suggests.
            let words = SetupInk.label(badge, SetupInk.tiny, Nimbus.accent)
            words.setAccessibilityElement(false)
            words.sizeToFit()
            let pill = NSView(frame: CGRect(x: 62 + ceil(title.intrinsicContentSize.width) + 8, y: 13, width: ceil(words.frame.width) + 14, height: 18))
            pill.wantsLayer = true; pill.layer?.cornerRadius = 9; pill.layer?.backgroundColor = Nimbus.accent.withAlphaComponent(0.16).cgColor
            words.setFrameOrigin(CGPoint(x: 7, y: (18 - words.frame.height) / 2))
            pill.addSubview(words)
            addSubview(pill)
        }
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(badge.map { "\(name), \($0)" } ?? name)
        show(popping: false)
    }
    required init?(coder: NSCoder) { nil }

    func describe(_ text: String) { detail.stringValue = text; needsLayout = true }
    /// Opens the list over the button, with the one picked under the pointer.
    func drop(_ menu: NSMenu) {
        menu.minimumWidth = chip.bounds.width
        menu.popUp(positioning: menu.items.first { $0.state == .on }, at: CGPoint(x: 0, y: chip.isFlipped ? 4 : chip.bounds.height - 4), in: chip)
    }
    private func show(popping: Bool) {
        var acting = false
        if case .action(let title, let enabled) = state {
            acting = true
            chip.title = title; chip.isEnabled = enabled
            chip.opens = false
            chip.setAccessibilityRole(.button); chip.setAccessibilityLabel("\(title) \(name)"); chip.setAccessibilityValue(nil)
        } else if case .choice(let title) = state {
            acting = true
            chip.title = title; chip.isEnabled = true; chip.opens = true
            chip.setAccessibilityRole(.popUpButton); chip.setAccessibilityLabel(name); chip.setAccessibilityValue(title)
        }
        chip.isHidden = !acting; spinner.isHidden = state != .waiting; check.isHidden = state != .done
        setAccessibilityValue(state == .done ? "Done" : state == .waiting ? "Waiting" : nil)
        needsLayout = true
        guard popping, HaloInk.animate, let mark = check.layer else { return }
        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.5; pop.toValue = 1; pop.damping = 11; pop.stiffness = 220; pop.duration = pop.settlingDuration
        mark.anchorPoint = CGPoint(x: 0.5, y: 0.5); mark.position = CGPoint(x: check.frame.midX, y: check.frame.midY)
        mark.add(pop, forKey: "pop")
    }
    override func layout() {
        super.layout()
        let size = chip.intrinsicContentSize
        chip.frame = CGRect(x: bounds.width - 16 - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        let edge = chip.isHidden ? check.frame.minX : chip.frame.minX
        detail.frame = CGRect(x: 62, y: 33, width: max(0, edge - 12 - 62), height: 18)
    }
}

/// Keys to remember, drawn as keycaps with what each does beside them, in the middle of whatever width it is given.
@MainActor final class SetupKeys: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    init(_ groups: [(caps: [String], use: String)], width: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 26))
        var x: CGFloat = 0, parts = [NSView]()
        for (index, group) in groups.enumerated() {
            if index > 0 { x += 28 }
            for cap in group.caps {
                let words = SetupInk.label(cap, SetupInk.strongSmall)
                words.sizeToFit()
                let key = NSView(frame: CGRect(x: x, y: 0, width: max(26, ceil(words.frame.width) + 14), height: 26))
                key.wantsLayer = true
                key.layer?.cornerRadius = 7; key.layer?.cornerCurve = .continuous
                key.layer?.backgroundColor = SetupInk.strong.cgColor
                key.layer?.borderColor = SetupInk.rim.cgColor; key.layer?.borderWidth = 0.5
                words.frame = CGRect(x: 0, y: (26 - words.frame.height) / 2, width: key.frame.width, height: words.frame.height)
                key.addSubview(words)
                parts.append(key); x += key.frame.width + 4
            }
            let use = SetupInk.label(group.use, SetupInk.small, SetupInk.soft, centered: false)
            use.sizeToFit()
            use.setFrameOrigin(CGPoint(x: x + 5, y: (26 - use.frame.height) / 2))
            parts.append(use); x = use.frame.maxX
        }
        let left = ((width - x) / 2).rounded()
        for part in parts {
            part.setFrameOrigin(CGPoint(x: part.frame.minX + left, y: part.frame.minY))
            addSubview(part)
        }
    }
    required init?(coder: NSCoder) { nil }
}

/// A plain or hidden text entry in the setup's own style.
@MainActor final class SetupEntry: NSView, NSTextFieldDelegate {
    private final class Plain: NSTextField {
        var focused: (() -> Void)?
        override func becomeFirstResponder() -> Bool {
            let took = super.becomeFirstResponder()
            if took { focused?() }
            return took
        }
    }
    private final class Hidden: NSSecureTextField {
        var focused: (() -> Void)?
        override func becomeFirstResponder() -> Bool {
            let took = super.becomeFirstResponder()
            if took { focused?() }
            return took
        }
    }
    let field: NSTextField
    /// One thing to press inside the entry, there only while it is empty.
    private let offer: SetupButton?
    var onSubmit: (() -> Void)?
    var text: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    override var isFlipped: Bool { true }

    init(_ name: String, hint: String, secret: Bool = false, offer: SetupButton? = nil) {
        let plain = Plain(), hidden = Hidden()
        field = secret ? hidden : plain
        self.offer = offer
        super.init(frame: CGRect(x: 0, y: 0, width: 440, height: 48))
        wantsLayer = true
        layer?.cornerRadius = 16; layer?.cornerCurve = .continuous
        layer?.backgroundColor = SetupInk.pane.cgColor
        ring(false)
        let label = SetupInk.label(name, SetupInk.small, SetupInk.soft, centered: false)
        label.frame = CGRect(x: 16, y: 15, width: 72, height: 18)
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = SetupInk.body; field.textColor = SetupInk.ink(); field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [.font: SetupInk.body, .foregroundColor: SetupInk.dim])
        field.setAccessibilityLabel(name)
        field.delegate = self
        plain.focused = { [weak self] in self?.ring(true) }; hidden.focused = { [weak self] in self?.ring(true) }
        addSubview(label); addSubview(field)
        if let offer { addSubview(offer) }
        fit()
    }
    required init?(coder: NSCoder) { nil }

    private func fit() {
        let size = offer?.intrinsicContentSize ?? .zero, empty = field.stringValue.isEmpty
        offer?.isHidden = !empty
        offer?.frame = CGRect(x: bounds.width - 9 - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        field.frame = CGRect(x: 92, y: 14, width: 332 - (offer != nil && empty ? size.width : 0), height: 20)
    }
    private func ring(_ on: Bool) {
        layer?.borderColor = (on ? Nimbus.accent : SetupInk.rim).cgColor
        layer?.borderWidth = on ? 1.5 : 0.5
        if on { (field.currentEditor() as? NSTextView)?.insertionPointColor = Nimbus.accent }
    }
    func clear() { field.stringValue = ""; fit() }
    func controlTextDidChange(_ obj: Notification) { fit() }
    func controlTextDidEndEditing(_ obj: Notification) { ring(false) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
        onSubmit?()
        return true
    }
}

/// The moving sky behind every step: a slow gradient with three pools of colour drifting through it and a glow on the horizon.
@MainActor final class SetupSky: NSView {
    struct Tones {
        let top: Int, mid: Int, low: Int, pools: [Int], glow: Int
        var shine = 0.5, stop = 0.58, shift = CGPoint.zero

        static func of(_ step: SetupStep) -> Tones {
            switch step {
            case .welcome: Tones(top: 0x090301, mid: 0x251002, low: 0x995600, pools: [0xa05000, 0x663124, 0xebc751], glow: 0xffeb9d)
            case .access:
                Tones(top: 0x0b0401, mid: 0x2b1401, low: 0x834700, pools: [0xa55800, 0x6e3524, 0xebc751], glow: 0xffeb9d, shine: 0.42, shift: CGPoint(x: -70, y: -24))
            case .model:
                Tones(top: 0x0e0301, mid: 0x310e04, low: 0x863709, pools: [0xa24019, 0x7a3336, 0xf0ba59], glow: 0xffe096, shine: 0.46, shift: CGPoint(x: 64, y: -46))
            case .practice:
                Tones(top: 0x0e0501, mid: 0x2d1701, low: 0x8c5500, pools: [0xa35f00, 0x6b3823, 0xead166], glow: 0xf9e99a, shift: CGPoint(x: -36, y: 14))
            case .ready:
                Tones(top: 0x140801, mid: 0x391b01, low: 0xd49824, pools: [0xa55800, 0x753a24, 0xf0ce65], glow: 0xfff2bd, shine: 0.92, stop: 0.68, shift: CGPoint(x: 0, y: -78))
            }
        }
    }
    private let wash = CAGradientLayer(), drift = CALayer(), glow = CAGradientLayer(), grain = CALayer()
    private var pools = [CAGradientLayer]()
    override var isFlipped: Bool { true }

    init(size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.masksToBounds = true
        wash.frame = bounds
        wash.startPoint = CGPoint(x: 0.5, y: 0); wash.endPoint = CGPoint(x: 0.5, y: 1)
        drift.frame = bounds.insetBy(dx: -0.2 * size.width, dy: -0.2 * size.height)
        let wide = drift.bounds.size
        // Where each pool lies in the drifting sheet, how strong it is, and how far it wanders.
        let plan: [(CGRect, Float, [(CGFloat, CGFloat, CGFloat)], Double)] = [
            (CGRect(x: 0.02, y: 0.02, width: 0.62, height: 0.74), 0.7, [(-0.1, -0.06, 1), (0.14, 0.1, 1.2), (0.34, -0.04, 0.92)], 19),
            (CGRect(x: 0.44, y: 0.12, width: 0.56, height: 0.7), 0.52, [(0.08, 0.08, 1.1), (-0.18, -0.08, 0.9), (-0.36, 0.1, 1.16)], 25),
            (CGRect(x: 0.16, y: 0.4, width: 0.6, height: 0.58), 0.32, [(-0.18, 0.06, 0.92), (0.1, -0.12, 1.16), (0.28, 0.04, 1)], 31)
        ]
        for (place, strength, path, seconds) in plan {
            let pool = CAGradientLayer()
            pool.type = .radial
            pool.startPoint = CGPoint(x: 0.5, y: 0.5); pool.endPoint = CGPoint(x: 1, y: 1)
            pool.locations = [0, 0.49, 1]
            pool.frame = CGRect(x: place.minX * wide.width, y: place.minY * wide.height, width: place.width * wide.width, height: place.height * wide.height)
            pool.opacity = strength
            drift.addSublayer(pool); pools.append(pool)
            guard HaloInk.animate else { continue }
            let wander = CAKeyframeAnimation(keyPath: "transform")
            wander.values = path.map { step in
                CATransform3DScale(CATransform3DMakeTranslation(step.0 * pool.bounds.width, step.1 * pool.bounds.height, 0), step.2, step.2, 1)
            }
            wander.duration = seconds; wander.autoreverses = true; wander.repeatCount = .infinity
            wander.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            pool.add(wander, forKey: "wander")
        }
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5); glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.42, 0.74, 1]
        glow.frame = CGRect(x: -0.15 * size.width, y: size.height * (1 + 0.52 - 0.84), width: 1.3 * size.width, height: 0.84 * size.height)
        if HaloInk.animate {
            let swell = CABasicAnimation(keyPath: "transform")
            swell.fromValue = CATransform3DMakeScale(1, 0.94, 1); swell.toValue = CATransform3DMakeScale(1.06, 1.06, 1)
            swell.duration = 11; swell.autoreverses = true; swell.repeatCount = .infinity
            swell.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glow.add(swell, forKey: "swell")
        }
        grain.frame = bounds
        grain.backgroundColor = Self.speckle.map { NSColor(patternImage: $0).cgColor }
        grain.opacity = 0.05
        for part in [wash, drift, glow, grain] { layer?.addSublayer(part) }
    }
    required init?(coder: NSCoder) { nil }

    /// Fine noise, so the wide gradients do not band.
    private static let speckle: NSImage? = {
        let side = 128
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var seed: UInt32 = 0x1234_5678
        for index in 0..<(side * side) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let alpha = UInt8(seed >> 24)
            for part in 0..<4 { bytes[index * 4 + part] = alpha }
        }
        return c.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
    }()

    func show(_ tones: Tones, animated: Bool) {
        func rgb(_ value: Int, _ alpha: CGFloat = 1) -> CGColor { Nimbus.color(value).withAlphaComponent(alpha).cgColor }
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && HaloInk.animate ? 2 : 0)
        CATransaction.setAnimationTimingFunction(SetupInk.calm)
        wash.colors = [rgb(tones.top), rgb(tones.mid), rgb(tones.low)]
        wash.locations = [0, NSNumber(value: tones.stop), 1]
        let strengths: [(CGFloat, CGFloat)] = [(0.72, 0.34), (0.72, 0.32), (0.7, 0.3)]
        for (index, pool) in pools.enumerated() {
            pool.colors = [rgb(tones.pools[index], strengths[index].0), rgb(tones.pools[index], strengths[index].1), rgb(tones.pools[index], 0)]
        }
        glow.colors = [rgb(tones.glow, 0.92), rgb(tones.glow, 0.46), rgb(tones.glow, 0.12), rgb(tones.glow, 0)]
        glow.opacity = Float(tones.shine)
        CATransaction.setAnimationDuration(animated && HaloInk.animate ? 2.6 : 0)
        drift.position = CGPoint(x: bounds.midX + tones.shift.x, y: bounds.midY + tones.shift.y)
        CATransaction.commit()
    }
}

/// The mark as the setup shows it: large on the first step, small above the others, with a soft light behind it.
@MainActor final class SetupMark: NSView {
    let mark = OrbitMark()
    private let halo = CAGradientLayer(), stage = CALayer()
    private var link: CADisplayLink?
    /// Sound for the mark to move with, 0 to 1, or nil to stand still.
    var level: (() -> Double)? { didSet { listen() } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true; layerUsesCoreImageFilters = true
        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5); halo.endPoint = CGPoint(x: 1, y: 1)
        halo.colors = [Nimbus.accent.withAlphaComponent(0.4).cgColor, Nimbus.color(0xee921a).withAlphaComponent(0.14).cgColor, Nimbus.color(0xee921a).withAlphaComponent(0).cgColor]
        halo.locations = [0, 0.62, 1]
        halo.bounds = CGRect(x: 0, y: 0, width: 340, height: 340)
        stage.bounds = OrbitArt.canvas
        stage.addSublayer(mark.layer)
        stage.shadowColor = Nimbus.color(0x050200).cgColor; stage.shadowOpacity = 0.6; stage.shadowRadius = 14; stage.shadowOffset = CGSize(width: 0, height: 8)
        layer?.addSublayer(halo); layer?.addSublayer(stage)
        setAccessibilityElement(false)
        if HaloInk.animate {
            let pulse = CABasicAnimation(keyPath: "transform.scale.xy")
            pulse.fromValue = 0.94; pulse.toValue = 1.1; pulse.duration = 6; pulse.autoreverses = true; pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            halo.add(pulse, forKey: "pulse")
        }
    }
    required init?(coder: NSCoder) { nil }

    func place(_ center: CGPoint, scale: CGFloat, glow: Float, seconds: Double, curve: CAMediaTimingFunction = SetupInk.ease, shadow: Float = 0.6) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(HaloInk.animate ? seconds : 0)
        CATransaction.setAnimationTimingFunction(curve)
        for part in [halo, stage] { part.position = center }
        stage.shadowOpacity = shadow
        stage.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        halo.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        halo.opacity = glow
        CATransaction.commit()
    }
    func fade(_ shown: Bool, seconds: Double = 0.25) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(HaloInk.animate ? seconds : 0)
        stage.opacity = shown ? 1 : 0
        CATransaction.commit()
    }
    func show(_ pace: OrbitMark.Pace) { mark.show(pace, dots: pace == .working, sparse: pace == .working, animate: HaloInk.animate) }

    private func listen() {
        link?.invalidate(); link = nil
        guard level != nil, HaloInk.animate, window != nil else { return }
        link = displayLink(target: self, selector: #selector(tick(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link?.add(to: .main, forMode: .common)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        listen()
    }
    @objc private func tick(_ link: CADisplayLink) {
        guard let level, window?.occlusionState.contains(.visible) == true else { return }
        mark.hear(level(), at: link.timestamp)
    }
}

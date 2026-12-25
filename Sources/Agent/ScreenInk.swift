import AppKit
import QuartzCore

@MainActor enum InkStyle {
    static let glass = Nimbus.color(0x170a02)
    static let text = NSColor.white
    static let rim = NSColor.black.withAlphaComponent(0.78)
    static let focus = Nimbus.accent
    static let replyFont = NSFont.systemFont(ofSize: 17, weight: .regular)
    static let labelFont = NSFont.systemFont(ofSize: 15, weight: .medium)
    static var animate: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func color(_ pen: Ink.Pen) -> NSColor {
        switch pen {
        case .pen1: return focus
        case .pen2: return NSColor(srgbRed: 1, green: 0.32, blue: 0.35, alpha: 1)
        case .pen3: return NSColor(srgbRed: 0.25, green: 0.93, blue: 0.63, alpha: 1)
        // Sky blue, where yellow used to be: the first pen is gold now and the seven have to stay easy to tell apart.
        case .pen4: return NSColor(srgbRed: 0.27, green: 0.79, blue: 1, alpha: 1)
        case .pen5: return NSColor(srgbRed: 0.78, green: 0.55, blue: 1, alpha: 1)
        case .pen6: return NSColor(srgbRed: 1, green: 0.58, blue: 0.18, alpha: 1)
        case .pen7: return text
        }
    }
}

extension Ink.Content {
    var path: CGPath? {
        guard case .path(let shape, _, let width, let points) = self, let start = points.first, let end = points.last else { return nil }
        let box = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized
        let path = CGMutablePath()
        switch shape {
        case .circle: path.addEllipse(in: box)
        case .box:
            let radius = min(9, min(box.width, box.height) / 4)
            path.addRoundedRect(in: box, cornerWidth: radius, cornerHeight: radius)
        case .line, .shape:
            path.addLines(between: points)
            if shape == .shape { path.closeSubpath() }
        case .arrow:
            path.addLines(between: [start, end])
            let angle = atan2(start.y - end.y, start.x - end.x), length = min(max(14, width * 4), hypot(start.x - end.x, start.y - end.y) * 0.42)
            for side in [angle - 0.5, angle + 0.5] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x + cos(side) * length, y: end.y + sin(side) * length))
            }
        case .stroke, .highlight:
            path.move(to: start)
            for (p, q) in zip(points.dropFirst(), points.dropFirst(2)) {
                path.addQuadCurve(to: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), control: p)
            }
            path.addLine(to: end)
        }
        return path
    }
}

/// A card's colours: the opposite of what lies behind it, so that it stands out there. A question is gold on any screen.
@MainActor enum InkLook {
    case dark, light, question
    var fill: NSColor {
        switch self {
        case .dark: InkStyle.glass
        case .light: Nimbus.frost
        case .question: Nimbus.accent
        }
    }
    var text: NSColor { self == .dark ? InkStyle.text : Nimbus.night }
    /// `behind` is the brightness of that part of the screen, 0 to 255 a cell; without it the Mac's own appearance is the guess.
    static func over(_ behind: [UInt8]?, asking: Bool) -> InkLook {
        if asking { return .question }
        if let behind, !behind.isEmpty { return behind.reduce(0) { $0 + Int($1) } / behind.count < 128 ? .light : .dark }
        return NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .light : .dark
    }
}

enum InkLayout {
    static func flip(_ rect: CGRect, height: CGFloat = CGDisplayBounds(CGMainDisplayID()).height) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    static func anchor(near point: CGPoint?, pointer: CGPoint, in display: CGRect) -> CGPoint {
        if let point, display.contains(point) { return point }
        if display.contains(pointer) { return pointer }
        return CGPoint(x: display.midX, y: display.midY)
    }

    static func place(_ size: CGSize, near point: CGPoint, in area: CGRect, avoiding occupied: [CGRect], reply: Bool = false) -> CGRect {
        let w = size.width, h = size.height
        let target = occupied.first(where: { $0.contains(point) && $0.width < area.width / 2 && $0.height < area.height / 2 }) ?? CGRect(origin: point, size: .zero)
        let gap: CGFloat = reply ? 24 : 14
        // An unmarked control usually extends well beyond its centre point.
        let side = reply && target.isEmpty ? min(88, area.width / 8) : gap
        let right = CGPoint(x: target.maxX + side, y: point.y - h / 2)
        let left = CGPoint(x: target.minX - w - side, y: point.y - h / 2)
        let below = CGPoint(x: point.x - w / 2, y: target.maxY + gap)
        let above = CGPoint(x: point.x - w / 2, y: target.minY - h - gap)
        // Grow toward free space without switching sides mid-sentence.
        var candidates = reply && point.x > area.midX ? [left, right] : [right, left]
        candidates += reply && point.y > area.midY ? [above, below] : [below, above]
        for rect in occupied where rect.insetBy(dx: -w, dy: -h).contains(point) {
            candidates.append(CGPoint(x: rect.minX, y: rect.maxY + 8))
            candidates.append(CGPoint(x: rect.minX, y: rect.minY - h - 8))
        }
        let frames = candidates.map { p in
            CGRect(x: max(area.minX, min(p.x, area.maxX - w)).rounded(), y: max(area.minY, min(p.y, area.maxY - h)).rounded(), width: w, height: h)
        }
        return frames.first { frame in
            if frame.insetBy(dx: -5, dy: -5).contains(point) { return false }
            return !occupied.contains { $0.intersects(frame) }
        } ?? frames.first(where: { !$0.contains(point) }) ?? frames[0]
    }

    /// Where a card that is still growing goes next: its top left corner stays, until there is no room left or it would cover something.
    static func grown(_ size: CGSize, from home: CGPoint, near point: CGPoint, in area: CGRect, avoiding occupied: [CGRect]) -> CGRect? {
        let frame = CGRect(x: home.x, y: max(area.minY, min(home.y, area.maxY - size.height)), width: size.width, height: size.height)
        guard frame.maxX <= area.maxX, !frame.insetBy(dx: -5, dy: -5).contains(point), !occupied.contains(where: { $0.intersects(frame) }) else { return nil }
        return frame
    }

    static func closeBox(for frame: CGRect, in area: CGRect) -> CGRect {
        let side: CGFloat = 24
        return CGRect(x: min(max(frame.minX - 8, area.minX), area.maxX - side),
                      y: min(max(frame.minY - 8, area.minY), area.maxY - side), width: side, height: side)
    }
}

/// Draws a key of the keyboard round the words marked as one.
final class KeyLayout: NSLayoutManager {
    static let mark = NSAttributedString.Key("skynoob.key")
    static var font: NSFont { .systemFont(ofSize: 14, weight: .medium) }
    static let side: CGFloat = 11, height: CGFloat = 25, lip: CGFloat = 2.5

    /// The key and what it does, on a line of its own under a question.
    static func caption(_ key: String, _ does: String, font: NSFont) -> NSAttributedString {
        let line = NSMutableParagraphStyle()
        line.firstLineHeadIndent = side; line.headIndent = side
        line.minimumLineHeight = height + lip + 3; line.paragraphSpacingBefore = 4
        let shared: [NSAttributedString.Key: Any] = [.paragraphStyle: line, .baselineOffset: 6]
        let text = NSMutableAttributedString(string: "\n" + key, attributes: shared.merging([.font: Self.font]) { $1 })
        text.addAttribute(mark, value: true, range: NSRange(location: 1, length: text.length - 1))
        // Room for the right half of the key.
        text.addAttribute(.kern, value: side + 4, range: NSRange(location: text.length - 1, length: 1))
        text.append(NSAttributedString(string: " " + does, attributes: shared.merging([.font: font]) { $1 }))
        return text
    }

    override func drawBackground(forGlyphRange range: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: range, at: origin)
        guard let textStorage else { return }
        textStorage.enumerateAttribute(Self.mark, in: characterRange(forGlyphRange: range, actualGlyphRange: nil)) { marked, span, _ in
            guard marked != nil else { return }
            let glyph = glyphIndexForCharacter(at: span.location)
            let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil), start = location(forGlyphAt: glyph)
            let width = (textStorage.string as NSString).substring(with: span).size(withAttributes: [.font: Self.font]).width
            let middle = origin.y + line.minY + start.y - Self.font.xHeight / 2
            let top = CGRect(x: origin.x + line.minX + start.x - Self.side, y: middle - Self.height / 2, width: width + Self.side * 2, height: Self.height)
            NSColor(white: 0, alpha: 1).setFill()
            NSBezierPath(roundedRect: top.offsetBy(dx: 0, dy: Self.lip), xRadius: 6, yRadius: 6).fill()
            NSGradient(starting: NSColor(white: 0.27, alpha: 1), ending: NSColor(white: 0.17, alpha: 1))?
                .draw(in: NSBezierPath(roundedRect: top, xRadius: 6, yRadius: 6), angle: 90)
        }
    }
}

@MainActor final class GlassText: NSGlassEffectView {
    private let clip = NSClipView()
    private let storage = NSTextStorage()
    private let layout = KeyLayout()
    private let container = NSTextContainer(size: .zero)
    private let label: NSTextView
    private let tint = NSView()
    private var source = ""
    private var page = 0
    private var pages = [CGRect]()
    private var padding = CGSize.zero
    var hasPrevious: Bool { page > 0 }
    var hasNext: Bool { page + 1 < pages.count }
    var text: String { label.string }
    var look = InkLook.dark { didSet { if look != oldValue { color() } } }

    init() {
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        label = NSTextView(frame: .zero, textContainer: container)
        super.init(frame: .zero)
        tint.wantsLayer = true
        tint.layer?.masksToBounds = true
        contentView = tint
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isVerticallyResizable = false
        label.textContainerInset = .zero
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        clip.drawsBackground = false
        clip.documentView = label
        tint.addSubview(clip)
    }
    required init?(coder: NSCoder) { nil }

    private func color() {
        let workspace = NSWorkspace.shared, sharp = workspace.accessibilityDisplayShouldIncreaseContrast
        appearance = NSAppearance(named: look == .dark ? .darkAqua : .aqua)
        tint.layer?.backgroundColor = look.fill.withAlphaComponent(sharp || workspace.accessibilityDisplayShouldReduceTransparency ? 1 : 0.94).cgColor
        tint.layer?.borderColor = look.text.cgColor
        tint.layer?.borderWidth = sharp ? 1 : 0
        let whole = NSRange(location: 0, length: storage.length)
        storage.addAttribute(.foregroundColor, value: look.text, range: whole)
        storage.enumerateAttribute(.backgroundColor, in: whole) { fill, range, _ in
            if fill != nil { storage.addAttribute(.backgroundColor, value: look.text.withAlphaComponent(0.12), range: range) }
        }
        storage.enumerateAttribute(KeyLayout.mark, in: whole) { key, range, _ in
            if key != nil { storage.addAttribute(.foregroundColor, value: InkStyle.text, range: range) }
        }
    }

    static func width(in area: CGRect, reply: Bool) -> CGFloat { max(1, min(reply ? 560 : 316, area.width - (reply ? 36 : 28))) }
    /// Whether an answer still being written has gone past its first line.
    static func wraps(_ text: String, in area: CGRect) -> Bool {
        let size = CGSize(width: width(in: area, reply: true), height: .greatestFiniteMagnitude)
        let value = InkMarkdown.render(text, font: InkStyle.replyFont, streaming: true)
        return value.boundingRect(with: size, options: .usesLineFragmentOrigin).height > InkStyle.replyFont.pointSize * 2
    }

    func turn(_ direction: Int) {
        if direction < 0 && hasPrevious { page -= 1 }
        if direction > 0 && hasNext { page += 1 }
        guard pages.indices.contains(page) else { return }
        let slice = pages[page]
        let size = CGSize(width: label.frame.width + padding.width * 2, height: slice.height + padding.height * 2)
        // Only the size: where it lies is the window's to say, and a change of place in between would be seen.
        setFrameSize(size)
        tint.frame = bounds
        cornerRadius = min(size.height / 2, 23)
        tint.layer?.cornerRadius = cornerRadius
        clip.frame = CGRect(x: padding.width, y: padding.height, width: label.frame.width, height: slice.height)
        clip.scroll(to: CGPoint(x: 0, y: slice.minY))
    }

    func fit(_ text: String, in area: CGRect, reply: Bool, asking: Bool, streaming: Bool = false, full: Bool = false, key: String? = nil) -> CGSize {
        let font = reply ? InkStyle.replyFont : InkStyle.labelFont
        let pad: CGFloat = reply ? 18 : 14, inset: CGFloat = reply ? 12 : 9
        let width = Self.width(in: area, reply: reply)
        if source != text { page = 0; source = text }
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        storage.setAttributedString(InkMarkdown.render(text, font: font, streaming: streaming))
        if let key { storage.append(KeyLayout.caption(key, "for yes", font: font)) }
        layout.ensureLayout(for: container)
        // Use actual line fragments: headings, list spacing and code do not share one line height.
        let limit = max(ceil(layout.defaultLineHeight(for: font)), floor(area.height * 0.72) - inset * 2)
        var paragraphs = [CGRect](), paragraph = CGRect.null
        let characters = label.string as NSString
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { [layout] _, used, _, glyphs, _ in
            if !paragraph.isNull, used.maxY - paragraph.minY > limit {
                paragraphs.append(paragraph.integral)
                paragraph = .null
            }
            paragraph = paragraph.union(used)
            if glyphs.length > 0, characters.character(at: layout.characterIndexForGlyph(at: NSMaxRange(glyphs) - 1)) == 10 {
                paragraphs.append(paragraph.integral)
                paragraph = .null
            }
        }
        if !paragraph.isNull { paragraphs.append(paragraph.integral) }
        pages.removeAll(keepingCapacity: true)
        for rect in paragraphs {
            if let last = pages.last, rect.maxY - last.minY <= limit { pages[pages.count - 1] = last.union(rect) }
            else { pages.append(rect) }
        }
        if pages.isEmpty { pages.append(CGRect(x: 0, y: 0, width: 1, height: ceil(layout.defaultLineHeight(for: font)))) }
        page = min(page, pages.count - 1)
        let w = full ? width : min(width, ceil(layout.usedRect(for: container).maxX) + 1)
        label.frame = CGRect(x: 0, y: 0, width: w, height: pages[pages.count - 1].maxY)
        padding = CGSize(width: pad, height: inset)
        turn(0)
        color()
        return frame.size
    }
}

@MainActor private final class InkPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let root = NSView()
    private(set) var glass: GlassText?
    private var ink: Ink.Content?
    private var box = CGRect.zero
    private var region = CGRect.zero
    private var selection: CAShapeLayer?
    /// Room round a card for its shadow and its glow, which the window's own shadow would draw with an edge.
    private static let margin: CGFloat = 40
    private let shade = CALayer(), glow = CALayer()
    /// The card itself, without that room.
    var card: CGRect { glass == nil ? frame : frame.insetBy(dx: Self.margin, dy: Self.margin) }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        root.wantsLayer = true
        contentView = root
    }

    private var wasStreaming = false
    func prepare(_ content: Ink.Content, in area: CGRect, reply: Bool = false, asking: Bool = false, streaming: Bool = false, full: Bool = false,
                 key: String? = nil) -> CGRect {
        if !reply, content == ink, area == region, streaming == wasStreaming { return box }
        wasStreaming = streaming
        region = area
        ink = content
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        switch content {
        case .label(_, let text):
            hasShadow = false
            let view = glass ?? GlassText()
            if glass == nil {
                root.layer?.sublayers = nil
                shade.shadowColor = NSColor.black.cgColor; shade.shadowOpacity = 0.45; shade.shadowRadius = 16; shade.shadowOffset = CGSize(width: 0, height: -6)
                glow.shadowColor = InkStyle.focus.cgColor; glow.shadowOpacity = 0; glow.shadowRadius = 14; glow.shadowOffset = .zero
                root.layer?.addSublayer(shade); root.layer?.addSublayer(glow)
                view.setFrameOrigin(CGPoint(x: Self.margin, y: Self.margin))
                root.addSubview(view)
                glass = view
            }
            box = CGRect(origin: .zero, size: view.fit(text, in: area, reply: reply, asking: asking, streaming: streaming, full: full, key: key))
            setAccessibilityLabel(view.text)
        case .path(let shape, let pen, let width, _):
            hasShadow = false
            glass?.removeFromSuperview(); glass = nil
            root.layer?.sublayers = nil
            guard let path = content.path else { break }
            let pad = 9 + width / 2
            box = path.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad).integral
            var local = CGAffineTransform(translationX: -box.minX, y: box.maxY).scaledBy(x: 1, y: -1)
            let drawing = path.copy(using: &local)
            let duration = min(0.65, max(0.18, hypot(box.width, box.height) / 1300))
            for outline in [true, false] {
                let layer = CAShapeLayer()
                layer.path = drawing
                layer.strokeColor = (outline ? InkStyle.rim : InkStyle.color(pen)).cgColor
                layer.fillColor = nil
                layer.lineCap = .round; layer.lineJoin = .round
                layer.lineWidth = width + (outline ? 2.5 : 0)
                if shape == .highlight { layer.opacity = outline ? 0.16 : 0.45 }
                root.layer?.addSublayer(layer)
                if InkStyle.animate {
                    let motion = CABasicAnimation(keyPath: "strokeEnd")
                    motion.fromValue = 0; motion.toValue = 1; motion.duration = duration
                    motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    layer.add(motion, forKey: "write")
                }
            }
            setAccessibilityLabel("\(pen.rawValue) \(shape.rawValue)")
        }
        selection?.removeFromSuperlayer(); selection = nil
        return box
    }

    func show(_ rect: CGRect, selected: Bool = false, calling: Bool = false) {
        let room = glass == nil ? 0 : -Self.margin
        let frame = InkLayout.flip(rect).insetBy(dx: room, dy: room)
        if let glass {
            let path = CGPath(roundedRect: glass.frame, cornerWidth: glass.cornerRadius, cornerHeight: glass.cornerRadius, transform: nil)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            shade.shadowPath = path; glow.shadowPath = path
            CATransaction.commit()
        }
        if self.frame != frame { setFrame(frame, display: true) }
        if selected, selection == nil {
            let outline = CAShapeLayer()
            let radius = glass?.cornerRadius ?? 8
            outline.path = CGPath(roundedRect: (glass?.frame ?? root.bounds).insetBy(dx: 2, dy: 2), cornerWidth: radius, cornerHeight: radius, transform: nil)
            outline.fillColor = nil
            outline.strokeColor = InkStyle.focus.cgColor
            outline.lineWidth = 2.5; outline.lineDashPattern = [5, 4]
            outline.shadowColor = InkStyle.rim.cgColor; outline.shadowOpacity = 1; outline.shadowRadius = 1; outline.shadowOffset = .zero
            root.layer?.addSublayer(outline)
            selection = outline
        } else if !selected { selection?.removeFromSuperlayer(); selection = nil }
        if !isVisible {
            orderFrontRegardless()
            if glass != nil { appear(calling: calling) }
        }
    }

    private func appear(calling: Bool) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.18
        root.layer?.add(fade, forKey: "appear")
        guard InkStyle.animate else { return }
        let center = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        let small = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(center.x, center.y - 8, 0), 0.92, 0.92, 1), -center.x, -center.y, 0)
        let rise = CASpringAnimation(perceptualDuration: 0.34, bounce: 0.2)
        rise.keyPath = "transform"; rise.fromValue = small; rise.toValue = CATransform3DIdentity
        root.layer?.add(rise, forKey: "rise")
        guard calling else { return }
        let call = CAKeyframeAnimation(keyPath: "shadowOpacity")
        call.values = [0, 1, 1, 0]; call.keyTimes = [0, 0.2, 0.45, 1]; call.duration = 1.5
        call.repeatCount = glass?.look == .question ? 3 : 1
        glow.add(call, forKey: "call")
    }

    /// Fades out and goes. Nothing is waited for: whoever let go of it is done with it.
    func leave() {
        guard isVisible, glass != nil else { orderOut(nil); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            animator().alphaValue = 0
        } completionHandler: { MainActor.assumeIsolated { self.orderOut(nil) } }
    }
}

@MainActor package final class ScreenInk: ScreenWriting {
    private weak var mic: NSWindow?
    private var board = InkBoard()
    private var panels = [String: InkPanel]()
    private var tracking: Task<Void, Never>?
    private var temporary: Annotation?
    private var reply: InkPanel?
    private var streaming = false, question = false, closedReply = false, closedAnswer = false
    /// The reply on screen is whole. One being written after it is another card, and takes its place once it has something to show.
    private var whole = false
    private var drafted = ""
    private var closedLabel: String?
    private var replyAnchor: CGPoint?
    /// The top left corner of the reply since it was first put up.
    private var home: CGPoint?
    /// How bright a part of the screen is, a value a cell, without this app's own windows.
    package var behind: ((CGRect) -> [UInt8]?)?
    /// How the place a drawing was made on looks now. Nil when that cannot be told.
    var glance: ((Footing, Footing.Spot) -> Footing.Glance?)?
    private(set) var closeControl: InkClose?
    /// The first-run setup shows what happened itself, so an answer there is not also written on screen. A question still is.
    package var quiet = false
    /// The key that says yes, named under a question that yes can answer. Nil when no key does.
    package var yesKey: String?
    var onCloseQuestion: (() -> Void)?
    var inventory: String {
        let gone = board.items.filter { $0.ground?.hold.gone == true }.map(\.mark.id)
        return [board.inventory, gone.isEmpty ? "" : "hidden since what they were drawn on is not in that place now: " + gone.joined(separator: " "),
                closedAnswer ? "the user closed your last answer" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    package var drawings: [(id: String, name: String)] { board.items.map { ($0.mark.id, $0.mark.name) } }
    func ground(_ id: String) -> InkGround? { board.items.first { $0.mark.id == id }?.ground }
    package var hasReply: Bool { reply != nil }
    package var previous: Bool { reply?.glass?.hasPrevious == true }
    package var next: Bool { reply?.glass?.hasNext == true }
    package func page(_ direction: Int) {
        guard let reply, let glass = reply.glass, let anchor = replyAnchor else { return }
        home = nil
        together {
            glass.turn(direction)
            place(reply, size: glass.frame.size, near: anchor, in: area(at: anchor))
        }
    }
    package init(avoiding mic: NSWindow? = nil) { self.mic = mic }
    /// Cards take their look from what is behind them, and drawings are hidden while what they were made on is out of sight.
    package func watch(with eyes: Eyes) {
        behind = { [weak eyes] in eyes?.patch($0) }
        glance = { [weak eyes] in eyes?.glance(at: $0, of: $1) }
    }

    /// The words, the card and its window change in the same frame: one before the other shows as a jump.
    private func together(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private func area(at point: CGPoint) -> CGRect {
        let screen = NSScreen.screens.first { InkLayout.flip($0.frame).contains(point) } ?? NSScreen.main
        return InkLayout.flip(screen?.visibleFrame ?? CGDisplayBounds(CGMainDisplayID())).insetBy(dx: 12, dy: 12)
    }
    private var obstacles: [CGRect] { mic.map { [InkLayout.flip($0.frame)] } ?? [] }

    func apply(_ command: Ink, over windows: [WindowKey], from picture: Shot? = nil) throws {
        var ground: InkGround?
        if case .put(let mark) = command { ground = self.ground(of: mark, in: picture) }
        temporary = nil
        defer { refresh() }
        if case .put(let mark) = command, mark.id == closedLabel {
            closedLabel = nil
            return
        }
        try board.apply(command, over: windows, on: ground)
    }
    /// A drawing and the draft of it, made from one picture, are followed as one.
    private func ground(of mark: Ink.Mark, in picture: Shot?) -> InkGround? {
        guard let picture, let source = picture.sketch else { return nil }
        if let temporary, temporary.mark.id == mark.id, temporary.mark.content.place == mark.content.place,
           let known = temporary.ground, known.source == source { return known }
        let ground = InkGround(source, display: picture.bounds)
        Task { [weak self] in
            ground.footing = Footing(sketch: await source.value, display: ground.display)
            self?.refresh()
        }
        return ground
    }
    private func stands(_ item: Annotation, moved delta: CGPoint, in windows: [WindowKey]) -> Bool {
        guard let ground = item.ground, let glance else { return true }
        guard let footing = ground.footing else { return false }
        let pointer = InkLayout.flip(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin
        let window = item.window.flatMap { owner in windows.first { $0.id == owner.id }?.bounds } ?? ground.display
        let drift = ground.hold.drift, moved = CGPoint(x: delta.x, y: delta.y - drift)
        let spot = Footing.Spot(place: item.place, home: item.window?.bounds ?? ground.display, moved: moved, drift: drift, window: window)
        ground.hold.judge(glance(footing, spot),
                          scrolling: window.contains(pointer) && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .scrollWheel) < 0.3)
        return ground.hold.shows
    }
    package func erase(_ id: String) {
        if let temporary, id == temporary.mark.id || id == "all" { closedLabel = temporary.mark.id }
        try? apply(.erase(id), over: WindowKey.desktop())
    }
    func clear() {
        board = InkBoard()
        closedAnswer = false
        resetReply()
        refresh()
    }
    func resetReply() {
        closedLabel = nil
        closedReply = false
        hideReply()
        if temporary != nil { temporary = nil; refresh() }
    }
    private func hideReply() {
        if closeControl?.item == .reply { closeControl?.hide() }
        reply?.leave(); reply = nil; replyAnchor = nil; home = nil
        streaming = false; question = false; whole = false; drafted = ""
        track()
    }
    package func dismissReply() {
        let cancel = question
        closedReply = streaming && !whole
        closedAnswer = !cancel
        hideReply()
        if cancel { onCloseQuestion?() }
    }
    func draft(_ move: Move?, on display: CGRect, over windows: [WindowKey], from picture: Shot? = nil) {
        switch move {
        case .done(let text, let point):
            guard !closedReply else { return }
            streaming = true
            // A word shows once it is whole.
            guard let end = text.lastIndex(where: \.isWhitespace) else { return }
            let words = String(text[..<end])
            guard words != drafted else { return }
            drafted = words
            write(words, on: display, near: point, asking: false)
        case .ink(.put(let mark)):
            guard mark.id != closedLabel else { return }
            temporary = Annotation(mark, over: windows, on: ground(of: mark, in: picture))
            refresh()
        default:
            if whole { streaming = false; drafted = "" } else if streaming { hideReply() }
            if temporary != nil { temporary = nil; refresh() }
        }
    }
    func answer(_ text: String, on display: CGRect, near point: CGPoint? = nil, asking: Bool) {
        if temporary != nil { temporary = nil; refresh() }
        if closedReply && !asking { closedReply = false; return }
        guard !text.isEmpty else { hideReply(); return }
        if whole || !streaming { hideReply() }
        streaming = false; question = asking
        write(text, on: display, near: point, asking: asking)
        whole = reply != nil
        if let reply {
            NSAccessibility.post(element: reply, notification: .announcementRequested,
                                 userInfo: [.announcement: replyText ?? text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }
    private func write(_ text: String, on display: CGRect, near point: CGPoint?, asking: Bool) {
        guard asking || !quiet else { return }
        let bounds = display.isEmpty ? CGDisplayBounds(CGMainDisplayID()) : display
        let pointer = InkLayout.flip(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin
        let prior = whole ? nil : replyAnchor.flatMap { bounds.contains($0) ? $0 : nil }
        let anchor = InkLayout.anchor(near: prior ?? point, pointer: pointer, in: bounds)
        if !whole { replyAnchor = anchor }
        let area = area(at: anchor)
        // One line is written in a moment and would only be seen growing sideways: it shows once it is whole.
        if streaming, whole || reply == nil, !GlassText.wraps(text, in: area) { return }
        if whole { hideReply(); streaming = true; drafted = text; replyAnchor = anchor }
        closedAnswer = false
        let panel = reply ?? InkPanel()
        together {
            let box = panel.prepare(.label(anchor, text), in: area, reply: true, asking: asking, streaming: streaming, full: streaming || reply != nil,
                                    key: asking && !quiet && text.takesYes ? yesKey : nil)
            reply = panel
            place(panel, size: box.size, near: anchor, in: area)
        }
        track()
    }
    private func place(_ panel: InkPanel, size: CGSize, near anchor: CGPoint, in area: CGRect) {
        let occupied = obstacles + panels.values.filter(\.isVisible).map { InkLayout.flip($0.card) }
        // Placed with room for the lines still to come, so that they push nothing about.
        let room = CGSize(width: size.width, height: streaming ? max(size.height, min(200, area.height * 0.4)) : size.height)
        let frame = home.flatMap { InkLayout.grown(size, from: $0, near: anchor, in: area, avoiding: occupied) }
            ?? CGRect(origin: InkLayout.place(room, near: anchor, in: area, avoiding: occupied, reply: true).origin, size: size)
        home = home ?? frame.origin
        if !panel.isVisible { panel.glass?.look = .over(behind?(frame), asking: question) }
        panel.show(frame, calling: true)
    }

    private func refresh() {
        var items = board.items
        if let temporary { items.removeAll { $0.mark.id == temporary.mark.id }; items.append(temporary) }
        let ids = Set(items.map(\.mark.id))
        for id in panels.keys where !ids.contains(id) { panels.removeValue(forKey: id)?.orderOut(nil) }
        defer { track() }
        guard !items.isEmpty else { return }
        let windows = WindowKey.desktop()
        var occupied = obstacles
        if let reply { occupied.append(InkLayout.flip(reply.card)) }
        for item in items {
            let mark = item.mark
            let panel = panels[mark.id] ?? InkPanel()
            panels[mark.id] = panel
            guard let delta = item.offset(in: windows, drift: item.ground?.hold.drift ?? 0) else {
                if item.ground?.hold.drift != 0 { item.ground?.hold.lose() }
                if panel.isVisible { panel.orderOut(nil) }
                // Ordered-out and minimized windows still exist; closed ones must not keep the tracker alive.
                if let owner = item.window, !owner.exists { try? board.apply(.erase(mark.id), over: []) }
                continue
            }
            let anchor = mark.content.anchor
            let point = CGPoint(x: anchor.x + delta.x, y: anchor.y + delta.y)
            guard NSScreen.screens.contains(where: { InkLayout.flip($0.frame).contains(point) }) else { panel.orderOut(nil); continue }
            let area = area(at: point)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let box = panel.prepare(mark.content, in: area, streaming: temporary?.mark.id == mark.id)
            let rect: CGRect
            switch mark.content {
            case .path: rect = box.offsetBy(dx: delta.x, dy: delta.y)
            case .label: rect = InkLayout.place(box.size, near: point, in: area, avoiding: occupied)
            }
            guard item.exposed(rect, in: windows) else {
                if panel.isVisible { panel.orderOut(nil) }
                continue
            }
            guard stands(item, moved: delta, in: windows) else {
                if panel.isVisible { panel.orderOut(nil) }
                continue
            }
            if !panel.isVisible { panel.glass?.look = .over(behind?(rect), asking: false) }
            panel.show(rect, selected: board.selection == mark.id)
            occupied.append(rect)
        }
    }

    private func track() {
        guard reply != nil || !panels.isEmpty else {
            tracking?.cancel(); tracking = nil
            closeControl?.hide()
            return
        }
        if let item = closeControl?.item, panel(for: item)?.isVisible != true { closeControl?.hide() }
        guard tracking == nil else { return }
        tracking = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                tick = (tick + 1) % 3
                if tick == 0, !panels.isEmpty { refresh() }
                hover(at: NSEvent.mouseLocation)
            }
        }
    }

    private func panel(for item: InkClose.Item) -> InkPanel? {
        switch item {
        case .reply: return reply
        case .mark(let id): return panels[id]
        }
    }
    var replyFrame: CGRect? { reply?.card }
    var replyText: String? { reply?.glass?.text }

    func hover(at pointer: CGPoint) {
        if let control = closeControl, let item = control.item, let panel = panel(for: item), panel.isVisible,
           control.frame.insetBy(dx: -3, dy: -3).contains(pointer), panel.card.intersects(control.frame) { return }
        var hit: InkClose.Item?
        if reply?.card.contains(pointer) == true { hit = .reply }
        else if let temporary, panels[temporary.mark.id]?.card.contains(pointer) == true { hit = .mark(temporary.mark.id) }
        else if let note = board.items.last(where: { panels[$0.mark.id]?.card.contains(pointer) == true && panels[$0.mark.id]?.isVisible == true }) {
            hit = .mark(note.mark.id)
        }
        guard let hit, let panel = panel(for: hit), panel.isVisible, let screen = panel.screen else { closeControl?.hide(); return }
        let box = InkLayout.closeBox(for: InkLayout.flip(panel.card), in: InkLayout.flip(screen.visibleFrame))
        if closeControl == nil {
            closeControl = InkClose { [weak self] item in
                switch item {
                case .reply: self?.dismissReply()
                case .mark(let id): self?.erase(id)
                }
            }
        }
        closeControl?.show(hit, frame: InkLayout.flip(box), look: panel.glass?.look ?? .dark)
    }
}

// Only this small window receives clicks. Ink and text stay click-through.
@MainActor final class InkClose: NSPanel {
    enum Item: Equatable { case reply, mark(String) }
    private(set) var item: Item?
    private let remove: (Item) -> Void
    private let control = CloseButton()
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private final class CloseButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var needsPanelToBecomeKey: Bool { false }
    }

    init(remove: @escaping (Item) -> Void) {
        self.remove = remove
        super.init(contentRect: CGRect(x: 0, y: 0, width: 24, height: 24), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hidesOnDeactivate = false
        animationBehavior = .none
        control.title = ""
        control.isBordered = false
        control.wantsLayer = true
        control.layer?.cornerRadius = 12
        control.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .bold))
        control.imagePosition = .imageOnly
        control.target = self
        control.action = #selector(dismiss)
        contentView = control
    }
    func show(_ item: Item, frame: CGRect, look: InkLook) {
        if self.item == item, self.frame == frame, isVisible { return }
        self.item = item
        control.layer?.backgroundColor = look.text.cgColor
        control.contentTintColor = look.fill
        let label = item == .reply ? "Dismiss reply" : "Erase this drawing"
        control.setAccessibilityLabel(label)
        control.toolTip = label
        setFrame(frame, display: true)
        if !isVisible { orderFrontRegardless() }
    }
    func hide() {
        if isVisible { orderOut(nil) }
        item = nil
    }
    @objc private func dismiss() {
        guard let item else { return }
        hide()
        remove(item)
    }
}

package extension String {
    /// Whether a bare yes answers this question. In doubt it does not: a yes to “which one?” or “this or that?” says nothing.
    var takesYes: Bool {
        // Words in quotes are what would be sent or pressed, not part of the question.
        let asked = replacing(/“[^”]*”|"[^"]*"/, with: " ")
        let open: Set = ["what", "which", "who", "whom", "whose", "where", "when", "why", "how", "or"]
        return asked.contains { $0 == "?" || $0 == "？" } && open.isDisjoint(with: asked.tokens)
    }
}

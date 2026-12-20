import Agent
import AppKit
import CoreImage
import QuartzCore

@MainActor private enum Lens {
    static let canvas = CGRect(x: 0, y: 0, width: 200, height: 200)
    static let center = CGPoint(x: 100, y: 100)
    static let shape: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 60, y: 33))
        p.addCurve(to: CGPoint(x: 140, y: 33), control1: CGPoint(x: 76, y: 1), control2: CGPoint(x: 124, y: 1))
        p.addQuadCurve(to: CGPoint(x: 151, y: 41), control: CGPoint(x: 144, y: 40))
        p.addCurve(to: CGPoint(x: 176, y: 117), control1: CGPoint(x: 187, y: 46), control2: CGPoint(x: 202, y: 92))
        p.addQuadCurve(to: CGPoint(x: 172, y: 131), control: CGPoint(x: 171, y: 122))
        p.addCurve(to: CGPoint(x: 107, y: 178), control1: CGPoint(x: 178, y: 166), control2: CGPoint(x: 139, y: 194))
        p.addQuadCurve(to: CGPoint(x: 93, y: 178), control: CGPoint(x: 100, y: 174))
        p.addCurve(to: CGPoint(x: 28, y: 131), control1: CGPoint(x: 61, y: 194), control2: CGPoint(x: 22, y: 166))
        p.addQuadCurve(to: CGPoint(x: 24, y: 117), control: CGPoint(x: 29, y: 123))
        p.addCurve(to: CGPoint(x: 49, y: 41), control1: CGPoint(x: -2, y: 92), control2: CGPoint(x: 13, y: 46))
        p.addQuadCurve(to: CGPoint(x: 60, y: 33), control: CGPoint(x: 56, y: 40))
        p.closeSubpath()
        return p
    }()

    // Bake the soft edges once at Retina resolution; only transforms and the waveform change while listening.
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static func image(blur: Double = 0, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: 400); c.scaleBy(x: 2, y: -2)
        draw(c)
        let bitmap = c.makeImage()
        guard let raw = bitmap, blur > 0 else { return bitmap }
        let source = CIImage(cgImage: raw)
        return CIContext().createCGImage(source.applyingGaussianBlur(sigma: 2 * blur), from: source.extent) ?? raw
    }

    static let water = image { c in
        guard let gradient = CGGradient(colorsSpace: space, colors: Nimbus.water as CFArray, locations: [0, 0.45, 0.86, 1]) else { return }
        let origin = CGPoint(x: 127, y: 58)
        c.drawRadialGradient(gradient, startCenter: origin, startRadius: 0, endCenter: origin, endRadius: 128, options: .drawsAfterEndLocation)
    }
    static let pigment = image(blur: 17) { c in
        for (rgb, rect) in [(0x2056d7, CGRect(x: 19, y: 110, width: 114, height: 72)),
                            (0x69ffdb, CGRect(x: 93, y: 28, width: 104, height: 84)),
                            (0x83deff, CGRect(x: 6, y: 21, width: 108, height: 60))] {
            c.setFillColor(Nimbus.color(rgb).cgColor); c.fillEllipse(in: rect)
        }
    }
    private static func edge(_ c: CGContext, width: CGFloat) {
        let colors = [0xf6ffff, 0xacf7ff, 0x568ce6, 0xe8fcff].map { Nimbus.color($0).cgColor }
        guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.35, 0.76, 1]) else { return }
        c.saveGState()
        c.addPath(shape); c.setLineWidth(width); c.replacePathWithStrokedPath(); c.clip()
        c.drawLinearGradient(gradient, start: CGPoint(x: 10, y: 9), end: CGPoint(x: 82, y: 183), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    private static let glow = image(blur: 5) { c in
        c.setAlpha(0.59); edge(c, width: 23)
        c.setAlpha(1); c.setStrokeColor(.white); c.setLineWidth(9)
        c.setLineDash(phase: 0, lengths: [74, 61, 20, 78, 63, 94, 62, 53])
        c.addPath(shape); c.strokePath()
        c.setFillColor(.white); c.setAlpha(0.67)
        c.move(to: CGPoint(x: 68, y: 35)); c.addCurve(to: CGPoint(x: 133, y: 34), control1: CGPoint(x: 85, y: 7), control2: CGPoint(x: 122, y: 14))
        c.addQuadCurve(to: CGPoint(x: 68, y: 35), control: CGPoint(x: 101, y: 19))
        c.move(to: CGPoint(x: 26, y: 99)); c.addQuadCurve(to: CGPoint(x: 52, y: 53), control: CGPoint(x: 14, y: 63))
        c.addQuadCurve(to: CGPoint(x: 26, y: 99), control: CGPoint(x: 29, y: 66)); c.fillPath()
    }
    static let rim = image { c in
        c.saveGState()
        c.addPath(shape); c.clip()
        c.translateBy(x: 0, y: 200); c.scaleBy(x: 1, y: -1)
        if let glow { c.draw(glow, in: canvas) }
        c.restoreGState()
        edge(c, width: 2.5)
        c.setLineCap(.round); c.setLineWidth(2.3); c.setStrokeColor(.white); c.setAlpha(0.8)
        c.move(to: CGPoint(x: 65, y: 32)); c.addQuadCurve(to: CGPoint(x: 103, y: 12), control: CGPoint(x: 79, y: 9))
        c.move(to: CGPoint(x: 21, y: 65)); c.addQuadCurve(to: CGPoint(x: 39, y: 48), control: CGPoint(x: 25, y: 55))
        c.move(to: CGPoint(x: 112, y: 177)); c.addQuadCurve(to: CGPoint(x: 161, y: 165), control: CGPoint(x: 140, y: 190))
        c.move(to: CGPoint(x: 186, y: 83)); c.addQuadCurve(to: CGPoint(x: 176, y: 117), control: CGPoint(x: 192, y: 100))
        c.strokePath()
    }
}

@MainActor final class NimbusOrb: NSButton {
    private let art = CALayer(), lens = CAShapeLayer(), tide = CALayer(), bars = CAShapeLayer()
    private var link: CADisplayLink?
    private var meter = 0.0
    private var mode = MicMode.idle
    weak var hearing: Hearing?
    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init() {
        super.init(frame: .zero)
        title = ""; isBordered = false; focusRingType = .none
        wantsLayer = true; layerUsesCoreImageFilters = true
        let water = CALayer(), mask = CAShapeLayer(), rim = CALayer()
        for part in [art, lens, water, mask, tide, rim, bars] { part.frame = Lens.canvas; part.contentsScale = 2 }
        lens.path = Lens.shape; lens.fillColor = nil; lens.lineWidth = 4; lens.strokeColor = Nimbus.color(0x12345a).cgColor
        mask.path = Lens.shape; water.mask = mask
        water.contents = Lens.water; tide.contents = Lens.pigment; rim.contents = Lens.rim
        bars.fillColor = Nimbus.night.cgColor
        water.addSublayer(tide); lens.addSublayer(water); lens.addSublayer(rim)
        art.addSublayer(lens); art.addSublayer(bars); layer?.addSublayer(art)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motion), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        motion()
    }

    func show(_ state: MicMode, in rect: CGRect) {
        let name = "Type a request"
        let changed = state != mode || toolTip == nil
        mode = state
        frame = rect
        let help = "Drag to move. Right-click for options."
        setAccessibilityLabel(name); setAccessibilityHelp(help)
        toolTip = name + " · " + help
        CATransaction.begin(); CATransaction.setDisableActions(true)
        art.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        fold(0)
        if changed { motion() }
    }

    func fold(_ amount: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // The outermost petal reaches 95 units from the center at full expansion.
        let scale = bounds.width / 190 * (1 - 0.55 * amount)
        art.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()
    }

    @objc private func motion() {
        link?.invalidate(); link = nil
        guard window != nil else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        lens.removeAllAnimations(); tide.removeAllAnimations()
        if mode.composer { return }
        let muted = mode == .alert || mode == .starting
        lens.filters = muted ? [CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: 0.18])].compactMap { $0 } : nil
        meter = 0; tide.opacity = 1; waveform(at: nil)
        guard HaloInk.animate else { return }
        func oscillate(_ target: CALayer, _ key: String, _ start: Double, _ end: Double, _ duration: Double, loop: Bool = false) {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = start; animation.toValue = end; animation.duration = duration
            animation.autoreverses = !loop; animation.repeatCount = .infinity
            animation.timingFunction = .init(name: loop ? .linear : .easeInEaseOut)
            target.add(animation, forKey: key)
        }
        if mode == .working {
            oscillate(lens, "transform.rotation.z", 0, 2 * .pi, 5, loop: true)
        } else {
            oscillate(lens, "transform.rotation.z", -13 * .pi / 180, .pi / 180, 3)
            oscillate(lens, "transform.scale", 1, 1.045, 3)
        }
        oscillate(tide, "transform.translation.x", 0, 10, 4)
        oscillate(tide, "transform.translation.y", 0, -6, 4)
        oscillate(tide, "transform.rotation.z", 0, .pi / 45, 4)
        if mode == .listening {
            link = displayLink(target: self, selector: #selector(tick(_:)))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard window?.occlusionState.contains(.visible) == true else { return }
        let input = Double(hearing?.meter(at: ProcessInfo.processInfo.systemUptime) ?? 0)
        let peak = min(1, sqrt(max(0, input - 0.0005)) * 4)
        meter += (peak - meter) * (peak > meter ? 0.52 : 0.14)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tide.opacity = Float(0.42 + 0.58 * meter)
        waveform(at: link.timestamp)
        CATransaction.commit()
    }

    private func waveform(at time: Double?) {
        let dots = mode == .working || mode == .menu || mode == .alert || mode == .starting
        let heights = [18.0, 36, 47, 31, 14], delays = [0.0, 0.45, 0.8, 0.25, 0.66]
        let path = CGMutablePath(), width = dots ? 7.0 : 6.0
        for i in heights.indices where mode != .working || i.isMultiple(of: 2) {
            var h = dots ? width : heights[i]
            if let time {
                let wave = 0.5 - 0.5 * cos((time + delays[i]) * .pi)
                h *= 0.44 + 0.56 * wave + meter * (0.55 + 0.36 * sin(13 * time + Double(i) * 2))
            }
            let x = Double(i - 2) * (width + 4)
            let rect = CGRect(x: x - width / 2, y: -h / 2, width: width, height: h)
            path.addRoundedRect(in: rect, cornerWidth: width / 2, cornerHeight: width / 2)
        }
        let ratio = 200.0 / 154
        var transform = CGAffineTransform(translationX: Lens.center.x, y: Lens.center.y).scaledBy(x: ratio, y: ratio)
        bars.path = path.copy(using: &transform)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let panel = window as? MicPanel else { return false }
        panel.showMenu()
        return true
    }

    override func mouseDown(with event: NSEvent) { (window as? MicPanel)?.trackPress() }
}

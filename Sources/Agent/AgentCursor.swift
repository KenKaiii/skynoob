import AppKit
import QuartzCore

/// Where the cursor is and how it looks at any moment, worked out from the moves and presses it was given.
struct CursorMotion: Sendable {
    enum Sample: Sendable { case move, down, drag, up }
    struct Ripple: Sendable, Equatable { var point: CGPoint, progress: Double }
    struct Frame: Sendable {
        var position: CGPoint, animating: Bool, ripples: [Ripple]
        /// 0 at rest, 1 with the button fully down.
        var press: Double
        /// How far the arrow is drawn out by its own speed, and the direction it is going in.
        var stretch: Double, heading: Double
        /// Where it has just been while carrying something, newest first, measured from `position`.
        var tail: [CGPoint]
    }
    private struct Leg {
        var start: Double, duration: Double, from: CGPoint, to: CGPoint, carrying: Bool
        var end: Double { start + duration }
        func point(at time: Double) -> CGPoint {
            guard time < end else { return to }
            let part = max(time - start, 0) / duration
            return CursorMotion.between(from, to, carrying ? part : CursorMotion.ease(part))
        }
    }

    private static let dip = 0.06, rise = 0.16, ringing = 0.45
    /// While dragging, the arrow keeps this far behind the newest point, which evens out the steps between points.
    private static let lag = 0.024
    private static let tailTime = 0.14, tailLength = 64.0, tailFade = 0.12

    private var legs: [Leg] = []
    private var button: (down: Double, up: Double?)?
    private var carry: (start: Double, end: Double?)?
    private var rings: [(point: CGPoint, start: Double)] = []
    private var holding = false, still = false

    /// Starts and stops gently.
    static func ease(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }
    static func between(_ a: CGPoint, _ b: CGPoint, _ part: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
    }
    /// Seconds a glide takes. Speeding up and slowing down evenly takes time by the square root of the distance; long ones are capped.
    static func travel(_ distance: Double) -> Double { min(0.0045 * max(distance, 0).squareRoot(), 0.2) }

    /// When the cursor reaches where it is heading.
    var arrival: Double { legs.last?.end ?? 0 }
    func location(at time: Double) -> CGPoint? { (legs.last { $0.start <= time } ?? legs.first)?.point(at: time) }

    private mutating func go(to point: CGPoint, at time: Double, taking duration: Double = 0, carrying: Bool = false) {
        guard point != legs.last?.to else { return }
        legs.append(Leg(start: time, duration: max(duration, 0), from: location(at: time) ?? point, to: point, carrying: carrying))
        if legs.count > 64 { legs.removeFirst(legs.count - 64) }
    }

    mutating func feed(_ kind: Sample, at point: CGPoint, time: Double, duration: Double? = nil) {
        let now = max(time, legs.last?.start ?? time)
        switch kind {
        case .move:
            still = false
            if !holding { carry = nil }
            go(to: point, at: now, taking: duration ?? 0)
        case .down:
            guard !holding else { return }
            // A press sent while the arrow is still on its way there shows when it arrives.
            let shown = legs.last?.to == point ? max(now, arrival) : now
            holding = true; still = true; carry = nil
            button = (shown, nil)
            go(to: point, at: now)
        case .drag:
            button = (holding ? min(button?.down ?? now, now) : now, nil)
            holding = true; still = false
            if carry == nil { carry = (now, nil) }
            go(to: point, at: now, taking: Self.lag, carrying: true)
        case .up:
            guard holding, let down = button?.down else { return }
            holding = false
            button = (down, max(down + Self.dip, now))
            if let start = carry?.start { carry = (start, now) }
            if still, legs.last?.to == point { rings.append((point, down + Self.dip)) }
            go(to: point, at: now)
        }
    }

    mutating func frame(at time: Double) -> Frame? {
        guard let leg = legs.last, let position = location(at: time) else { return nil }
        rings.removeAll { $0.start + Self.ringing <= time }

        var press = 0.0, pressing = false
        if let button {
            press = Self.ease((time - button.down) / Self.dip) * (1 - (button.up.map { Self.ease((time - $0) / Self.rise) } ?? 0))
            pressing = time < (button.up.map { $0 + Self.rise } ?? button.down + Self.dip)
        }
        let before = location(at: time - 0.004) ?? position
        let speed = leg.carrying ? 0 : hypot(position.x - before.x, position.y - before.y) / 0.004
        let tail = tail(at: time, behind: position)
        return Frame(position: position, animating: time < leg.end || pressing || !rings.isEmpty || !tail.isEmpty,
                     ripples: rings.filter { $0.start <= time }.map { Ripple(point: $0.point, progress: (time - $0.start) / Self.ringing) },
                     press: press, stretch: 0.2 * speed / (speed + 5000), heading: atan2(position.y - before.y, position.x - before.x), tail: tail)
    }

    private func tail(at time: Double, behind position: CGPoint) -> [CGPoint] {
        guard let carry else { return [] }
        let left = carry.end.map { 1 - Self.ease((time - $0) / Self.tailFade) } ?? 1
        let oldest = max(carry.start, time - Self.tailTime * left)
        var points = [CGPoint.zero], length = 0.0, at = time
        while at > oldest, length < Self.tailLength {
            at = max(at - 0.004, oldest)
            guard let spot = location(at: at), let last = points.last else { break }
            let next = CGPoint(x: spot.x - position.x, y: spot.y - position.y), piece = hypot(next.x - last.x, next.y - last.y)
            guard piece > 0.25 else { continue }
            points.append(Self.between(last, next, min((Self.tailLength - length) / piece, 1)))
            length += piece
        }
        return length > 2 ? points : []
    }
}

struct CursorDrag {
    let from: CGPoint, to: CGPoint
    /// A moment for the app to notice that a drag has begun, then a steady 6,000 points a second.
    var duration: Duration { .seconds(0.03 + hypot(to.x - from.x, to.y - from.y) / 6000) }

    func point(at fraction: Double) -> CGPoint { CursorMotion.between(from, to, CursorMotion.ease(fraction)) }

    @MainActor func run(_ move: (CGPoint) throws -> Void) async throws {
        let start = ContinuousClock.now, span = duration, end = start + span
        var next = start
        // Sample the clock, not the number of events: a slow frame must not stretch the drag.
        while next < end {
            next = min(next + .milliseconds(8), end)
            try await Task.sleep(until: next, clock: .continuous)
            let now = ContinuousClock.now
            guard now < end else { break }
            try move(point(at: (now - start) / span))
            if next + .milliseconds(8) < now { next = now }
        }
        try Task.checkCancellation()
        try move(to)
    }
}

/// The cursor's outline. Its tip is the origin, the exact point a click lands on, and y points down.
enum CursorShape {
    /// Leans a little left of upright, as the Mac's own pointer does.
    private static let lean = 64 * Double.pi / 180
    private static let spread = 27 * Double.pi / 180

    private static func away(_ angle: Double, _ distance: Double) -> CGPoint { CGPoint(x: cos(angle) * distance, y: sin(angle) * distance) }

    /// A dart with soft corners and a notch in its back.
    static func arrow() -> CGPath {
        let round = 1.5
        // Rounding a corner takes its point off. The dart is moved up by as much, so what is left still ends on the origin.
        let lost = round / sin(spread) - round, tip = away(lean, -lost)
        func corner(_ angle: Double, _ distance: Double) -> CGPoint {
            let point = away(angle, distance)
            return CGPoint(x: point.x + tip.x, y: point.y + tip.y)
        }
        let left = corner(lean + spread, 25), notch = corner(lean, 17), right = corner(lean - spread, 25)
        let path = CGMutablePath()
        path.move(to: CursorMotion.between(right, tip, 0.5))
        path.addArc(tangent1End: tip, tangent2End: left, radius: round)
        path.addArc(tangent1End: left, tangent2End: notch, radius: 2)
        path.addArc(tangent1End: notch, tangent2End: right, radius: 2.5)
        path.addArc(tangent1End: right, tangent2End: tip, radius: 2)
        path.closeSubpath()
        return path
    }

    /// A ribbon that starts under the arrow and narrows to nothing over the way it came.
    static func ribbon(_ tail: [CGPoint]) -> CGPath {
        let path = CGMutablePath(), body = away(lean, 10)
        guard tail.count > 1 else { return path }
        var left = [CGPoint](), right = [CGPoint]()
        for (index, point) in tail.enumerated() {
            let ahead = tail[max(index - 1, 0)], behind = tail[min(index + 1, tail.count - 1)]
            let dx = behind.x - ahead.x, dy = behind.y - ahead.y, run = max(hypot(dx, dy), 0.001)
            let half = 4 * (1 - Double(index) / Double(tail.count - 1))
            let middle = CGPoint(x: point.x + body.x, y: point.y + body.y)
            left.append(CGPoint(x: middle.x - dy / run * half, y: middle.y + dx / run * half))
            right.append(CGPoint(x: middle.x + dy / run * half, y: middle.y - dx / run * half))
        }
        path.addLines(between: left + right.reversed())
        path.closeSubpath()
        return path
    }

    /// Everything happens around the tip, so it stays on its point: a press shrinks the arrow and speed draws it out along its way.
    static func pose(press: Double, stretch: Double, heading: Double) -> CGAffineTransform {
        let size = 1 - 0.16 * press
        return CGAffineTransform(rotationAngle: -heading)
            .concatenating(CGAffineTransform(scaleX: size * (1 + stretch), y: size * (1 - stretch / 2)))
            .concatenating(CGAffineTransform(rotationAngle: heading))
    }

    static func outline(_ frame: CursorMotion.Frame) -> CGPath {
        var pose = pose(press: frame.press, stretch: frame.stretch, heading: frame.heading)
        return arrow().copy(using: &pose) ?? arrow()
    }
}

@MainActor final class CursorView: NSView {
    private(set) var motion = CursorMotion()
    /// Moves the surrounding window to a screen position and answers where that lands in this view.
    var place: ((CGPoint) -> CGPoint)?
    private let tail = CAShapeLayer(), sprite = CAShapeLayer(), fill = CAGradientLayer(), rim = CAShapeLayer(), silhouette = CAShapeLayer()
    private var rings: [CAShapeLayer] = []
    private var link: CADisplayLink?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        sprite.isHidden = true
        sprite.fillColor = nil
        sprite.strokeColor = Nimbus.night.cgColor
        sprite.lineJoin = .round
        sprite.lineWidth = 2
        sprite.shadowColor = Nimbus.night.cgColor
        sprite.shadowOpacity = 0.4
        sprite.shadowOffset = CGSize(width: 0, height: -1)
        sprite.shadowRadius = 2
        rim.fillColor = nil
        rim.strokeColor = Nimbus.frost.cgColor
        rim.lineJoin = .round
        rim.lineWidth = 2
        // Lit from the tip down, evenly through the app's four golds.
        fill.colors = Nimbus.water
        fill.startPoint = CGPoint(x: 0, y: 1)
        fill.endPoint = CGPoint(x: 1, y: 0)
        fill.mask = silhouette
        fill.addSublayer(rim)
        sprite.addSublayer(fill)
        tail.fillColor = Nimbus.accent.withAlphaComponent(0.6).cgColor
        tail.shadowColor = Nimbus.night.cgColor
        tail.shadowOffset = .zero
        tail.shadowOpacity = 0.5
        tail.shadowRadius = 1.5
        layer?.addSublayer(tail)
        layer?.addSublayer(sprite)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 1
        for layer in [tail, sprite, fill, rim, silhouette] + rings { layer.contentsScale = scale }
    }

    func feed(_ kind: CursorMotion.Sample, at point: CGPoint, duration: Double? = nil) {
        motion.feed(kind, at: point, time: CACurrentMediaTime(), duration: duration)
        run()
    }
    /// Starts over at a point with nothing carried from before.
    func restart(at point: CGPoint) {
        motion = CursorMotion()
        feed(.move, at: point)
    }
    func halt() {
        link?.invalidate(); link = nil
        sprite.removeAnimation(forKey: "reveal")
        sprite.isHidden = true
        tail.path = nil
        for ring in rings { ring.removeFromSuperlayer() }
        rings = []
    }

    private func run() {
        if link == nil {
            link = displayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }
        draw()
    }
    @objc private func tick(_ link: CADisplayLink) { draw() }
    private func draw() {
        guard let frame = motion.frame(at: CACurrentMediaTime()) else { return }
        render(frame)
        if !frame.animating { link?.invalidate(); link = nil }
    }

    /// Fades in while growing to its size.
    func reveal() {
        func change(_ key: String, from: Double) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = from; animation.toValue = 1
            return animation
        }
        let group = CAAnimationGroup()
        group.animations = [change("opacity", from: 0), change("transform.scale", from: 0.6)]
        group.duration = 0.18
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        sprite.add(group, forKey: "reveal")
    }

    func render(_ frame: CursorMotion.Frame) {
        let anchor = place?(frame.position) ?? CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.isHidden = false
        ripple(frame.ripples, around: frame.position, anchor: anchor)
        let path = CursorShape.outline(frame), box = path.boundingBoxOfPath.insetBy(dx: -1, dy: -1).integral
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -box.minX, ty: box.maxY)
        let local = path.copy(using: &flip)
        sprite.frame = CGRect(x: box.minX + anchor.x, y: anchor.y - box.maxY, width: box.width, height: box.height)
        for layer in [fill, rim, silhouette] { layer.frame = sprite.bounds }
        sprite.path = local
        sprite.shadowPath = local
        silhouette.path = local
        rim.path = local
        var drop = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: anchor.x, ty: anchor.y)
        tail.path = frame.tail.isEmpty ? nil : CursorShape.ribbon(frame.tail).copy(using: &drop)
        CATransaction.commit()
    }

    private func ripple(_ ripples: [CursorMotion.Ripple], around position: CGPoint, anchor: CGPoint) {
        while rings.count > ripples.count { rings.removeLast().removeFromSuperlayer() }
        while rings.count < ripples.count {
            let ring = CAShapeLayer()
            ring.contentsScale = window?.backingScaleFactor ?? 1
            ring.fillColor = nil
            ring.strokeColor = Nimbus.accent.cgColor
            ring.shadowColor = Nimbus.night.cgColor
            ring.shadowOffset = .zero
            ring.shadowOpacity = 0.7
            ring.shadowRadius = 1.5
            layer?.insertSublayer(ring, below: sprite)
            rings.append(ring)
        }
        for (ring, ripple) in zip(rings, ripples) {
            // Opens quickly, then slows while it thins out and fades.
            let left = 1 - ripple.progress, radius = 18 - 14 * left * left * left
            let x = anchor.x + ripple.point.x - position.x, y = anchor.y - (ripple.point.y - position.y)
            ring.frame = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            ring.path = CGPath(ellipseIn: ring.bounds, transform: nil)
            ring.lineWidth = 0.5 + 1.5 * left
            ring.opacity = Float(left)
        }
    }
}

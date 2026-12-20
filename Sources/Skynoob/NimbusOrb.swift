import Agent
import AppKit
import CoreImage
import QuartzCore

/// Orbit, the app's mark: a small glass world with weather on it, its tilted rings and a moon that goes round. Drawn on a 200-unit canvas, y down.
@MainActor enum OrbitArt {
    static let canvas = CGRect(x: 0, y: 0, width: 200, height: 200)
    static let center = CGPoint(x: 100, y: 100)
    static let tilt = -20 * Double.pi / 180
    /// The rings lie flat round the world and are seen from a little above, so any circle round it shows this much shorter than wide.
    static let lean = 0.344
    static let radius = 54.0, rings = 86.0
    /// The moon rides just outside the rings.
    static let reach = CGSize(width: 92, height: 92 * lean)
    static let world = CGPath(ellipseIn: CGRect(x: 46, y: 46, width: 108, height: 108), transform: nil)
    static let heights = [18.0, 36, 47, 31, 14], delays = [0.0, 0.45, 0.8, 0.25, 0.66]

    struct Plates { let aura, water, belts, cast, tide, shade, rim, far, near, moon, spark, storm, spot: CGImage? }
    /// Soft edges are baked once; only transforms and the waveform change while the mark moves.
    static let plates = bake(scale: 3)

    /// The moon is a glass bead with a short tail of light behind it: each entry is how far back on its path, how large and how bright.
    static let tail: [(lag: Double, size: Double, alpha: Double)] = [
        (0, 1, 1), (0.022, 0.84, 0.85), (0.046, 0.68, 0.62), (0.072, 0.54, 0.42), (0.1, 0.42, 0.26), (0.13, 0.32, 0.13)
    ]
    static let bead = CGRect(x: -20, y: -20, width: 40, height: 40)
    /// Where a bead is after `lap` of a turn, whether it is on the near side, and how large it looks from there.
    static func moon(_ lap: Double) -> (point: CGPoint, near: Bool, depth: Double) {
        let angle = 2 * Double.pi * lap
        return (CGPoint(x: center.x + reach.width * cos(angle), y: center.y + reach.height * sin(angle)), sin(angle) > 0, 0.9 + 0.2 * sin(angle))
    }
    /// Weather carried round with the world: how far down from its middle (-1 the top, 1 the bottom), where in the turn it starts, and its kind and size.
    static let storms: [(lat: Double, start: Double, dark: Bool, size: Double)] = [
        (-0.46, 0.04, false, 1.1), (-0.1, 0.42, true, 1.2), (0.33, 0.68, false, 1), (0.56, 0.24, false, 0.8), (-0.7, 0.58, false, 0.7),
        (-0.26, 0.8, false, 0.8), (0.08, 0.14, false, 1.25), (0.44, 0.94, true, 0.8)
    ]
    /// A place on the world's surface after `lap` of its turn, and how squarely it faces us there: below nought it is round the back.
    static func surface(_ lat: Double, _ lap: Double) -> (point: CGPoint, facing: Double) {
        let wide = radius * (1 - lat * lat).squareRoot(), angle = 2 * Double.pi * lap
        let y = center.y + radius * lat * (1 - lean * lean).squareRoot() + wide * lean * sin(angle)
        return (CGPoint(x: center.x + wide * cos(angle), y: y), sin(angle))
    }
    /// Where the light that runs round the rings is after `lap` of its turn. It goes the other way from the moon.
    static func glint(_ lap: Double) -> CGPoint {
        let angle = -2 * Double.pi * lap
        return CGPoint(x: center.x + 0.93 * rings * cos(angle), y: center.y + 0.93 * rings * lean * sin(angle))
    }

    /// The dots while it thinks: each swells and lifts a little in its turn, `beat` of the way through one slow round.
    static func thinking(sparse: Bool, beat: Double) -> CGPath {
        let path = CGMutablePath()
        for i in heights.indices where !sparse || i.isMultiple(of: 2) {
            let wave = 0.5 - 0.5 * cos(2 * Double.pi * (beat - Double(i) * 0.09)), lift = wave * wave
            let side = 7 * (0.76 + 0.52 * lift), x = Double(i - 2) * 11, y = -3.4 * lift
            path.addRoundedRect(in: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side), cornerWidth: side / 2, cornerHeight: side / 2)
        }
        var transform = CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: 0.95, y: 0.95)
        return path.copy(using: &transform) ?? path
    }

    static func bars(dots: Bool = false, sparse: Bool = false, at time: Double? = nil, meter: Double = 0) -> CGPath {
        let path = CGMutablePath(), width = dots ? 7.0 : 6.0
        for i in heights.indices where !sparse || i.isMultiple(of: 2) {
            var h = dots ? width : heights[i]
            if let time, !dots {
                let wave = 0.5 - 0.5 * cos((time + delays[i]) * .pi)
                h *= 0.44 + 0.56 * wave + meter * (0.55 + 0.36 * sin(13 * time + Double(i) * 2))
            }
            let x = Double(i - 2) * (width + 4)
            path.addRoundedRect(in: CGRect(x: x - width / 2, y: -h / 2, width: width, height: h), cornerWidth: width / 2, cornerHeight: width / 2)
        }
        var transform = CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: 0.95, y: 0.95)
        return path.copy(using: &transform) ?? path
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static func image(_ scale: CGFloat, blur: Double = 0, units: CGFloat = 200, _ draw: (CGContext) -> Void) -> CGImage? {
        let side = Int(units * scale)
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(side)); c.scaleBy(x: scale, y: -scale)
        draw(c)
        let bitmap = c.makeImage()
        guard let raw = bitmap, blur > 0 else { return bitmap }
        let source = CIImage(cgImage: raw)
        return CIContext().createCGImage(source.applyingGaussianBlur(sigma: scale * blur), from: source.extent) ?? raw
    }
    /// A baked plate is y down already; undo the canvas flip while placing it.
    private static func place(_ plate: CGImage?, in c: CGContext, at box: CGRect = canvas) {
        guard let plate else { return }
        c.saveGState()
        c.translateBy(x: 0, y: box.maxY + box.minY); c.scaleBy(x: 1, y: -1)
        c.draw(plate, in: box)
        c.restoreGState()
    }
    private static func tone(_ rgb: Int, _ alpha: Double = 1) -> CGColor { Nimbus.color(rgb).withAlphaComponent(alpha).cgColor }
    private static func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient? {
        CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)
    }
    /// The half of a circle round the world that faces us, `lat` of the way down it, as it is seen leaning.
    private static func belt(_ lat: Double, shift: Double = 0, reach: Double = radius) -> CGPath {
        let wide = reach * (1 - lat * lat).squareRoot(), path = CGMutablePath()
        let middle = CGPoint(x: center.x, y: center.y + radius * lat * (1 - lean * lean).squareRoot() + shift)
        path.addArc(center: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: false,
                    transform: CGAffineTransform(translationX: middle.x, y: middle.y).scaledBy(x: wide, y: wide * lean))
        return path
    }

    /// Rings as they are: bands of different weight with dark gaps between, wide at the sides and thin where they pass in front and behind.
    private static let bands: [(at: CGFloat, color: Int, alpha: Double)] = [
        (0.648, 0x8a4310, 0), (0.656, 0xd98a22, 0.4), (0.684, 0xe09a2c, 0.34), (0.692, 0x3a1803, 0.1), (0.706, 0x3a1803, 0.2),
        (0.714, 0xd9861a, 0.86), (0.738, 0xf2ae3a, 0.93), (0.762, 0xdc9122, 0.8), (0.786, 0xf8c250, 0.96), (0.812, 0xe39a26, 0.82),
        (0.84, 0xfbd063, 0.97), (0.856, 0xfbd063, 0.97), (0.862, 0x3a1803, 0.26), (0.878, 0x3a1803, 0.26), (0.886, 0xfcdc72, 0.98),
        (0.928, 0xfff6cf, 1), (0.962, 0xf9c955, 0.98), (0.988, 0xd68a1f, 0.94), (0.996, 0x5a2a06, 0.5), (1, 0x5a2a06, 0)
    ]
    private static func ring(_ c: CGContext, near: Bool) {
        guard let across = gradient(bands.map { tone($0.color, $0.alpha) }, bands.map(\.at)) else { return }
        c.saveGState()
        c.clip(to: CGRect(x: 0, y: near ? 100 : 0, width: 200, height: 100))
        c.saveGState()
        c.translateBy(x: center.x, y: center.y); c.scaleBy(x: 1, y: lean)
        c.drawRadialGradient(across, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: rings, options: [])
        c.restoreGState()
        // Light falls from the upper right: the rings are brightest where they face it and fall away at the far tips.
        c.setBlendMode(.sourceAtop)
        let lit = [tone(0x2a0f02, 0.22), tone(0x2a0f02, 0), tone(0xffffff, 0), tone(0xffffff, 0.42), tone(0xffffff, 0), tone(0x2a0f02, 0.12)]
        if let along = gradient(lit, [0, 0.26, 0.52, 0.68, 0.84, 1]) {
            c.drawLinearGradient(along, start: CGPoint(x: 14, y: 100), end: CGPoint(x: 186, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // The half behind the world is further off and partly in its shadow.
        if !near { c.setFillColor(tone(0x2a0f02, 0.24)); c.fill(canvas) }
        c.restoreGState()
    }

    static func bake(scale: CGFloat) -> Plates {
        let aura = image(scale) { c in
            guard let halo = gradient([tone(0xffb648, 0.32), tone(0xffb648, 0.11), tone(0xffb648, 0)], [0.52, 0.74, 1]) else { return }
            c.drawRadialGradient(halo, startCenter: center, startRadius: 0, endCenter: center, endRadius: 98, options: [])
        }
        let water = image(scale) { c in
            guard let fill = gradient([0xfff7cd, 0xfdd65a, 0xf3a022, 0xc96a12, 0x7a3408].map { tone($0) }, [0, 0.3, 0.6, 0.84, 1]) else { return }
            c.drawRadialGradient(fill, startCenter: CGPoint(x: 118, y: 74), startRadius: 0, endCenter: CGPoint(x: 106, y: 92), endRadius: 76, options: .drawsAfterEndLocation)
        }
        let tide = image(scale, blur: 9) { c in
            for (color, rect) in [(0x984a1a, CGRect(x: 51, y: 106, width: 68, height: 43)), (0xfef4b6, CGRect(x: 96, y: 57, width: 62, height: 50)),
                                  (0xfdce4e, CGRect(x: 44, y: 53, width: 65, height: 36))] {
                c.setFillColor(tone(color, 0.8)); c.fillEllipse(in: rect)
            }
        }
        // Cloud belts follow the lean of the rings, lighter and darker by turns.
        let belts = image(scale, blur: 2) { c in
            for (lat, width, color, alpha) in [(-0.62, 9.0, 0xfff3bd, 0.36), (-0.36, 11, 0xb85c0e, 0.36), (-0.12, 8, 0xfff3bd, 0.32),
                                               (0.12, 12, 0xa9500c, 0.4), (0.4, 9, 0xfff3bd, 0.3), (0.63, 10, 0x8f400a, 0.38)] {
                c.setStrokeColor(tone(color, alpha)); c.setLineWidth(width)
                c.addPath(belt(lat)); c.strokePath()
            }
        }
        // The rings' shadow falls across the world just below where they pass in front of it.
        let cast = image(scale, blur: 1.7) { c in
            c.setStrokeColor(tone(0x2a0f02, 0.4)); c.setLineWidth(8)
            c.addPath(belt(0, shift: 7.5, reach: 0.9 * rings)); c.strokePath()
        }
        // The side away from the light, and the edge all round, fall off into shadow: this is what makes it a ball.
        let shade = image(scale) { c in
            guard let fall = gradient([0, 0, 0.3, 0.68].map { tone(0x2a0f02, $0) }, [0, 0.52, 0.82, 1]) else { return }
            c.drawRadialGradient(fall, startCenter: CGPoint(x: 112, y: 84), startRadius: 0, endCenter: CGPoint(x: 108, y: 90), endRadius: 68, options: .drawsAfterEndLocation)
        }
        let gloss = image(scale, blur: 2.6) { c in
            // A broad soft light on the lit shoulder, and the glow that comes back up from below.
            c.saveGState()
            c.translateBy(x: 119, y: 70); c.rotate(by: 0.62)
            c.setFillColor(tone(0xffffff, 0.56)); c.fillEllipse(in: CGRect(x: -21, y: -10, width: 42, height: 20))
            c.restoreGState()
            c.setStrokeColor(tone(0xffc35a, 0.6)); c.setLineWidth(5); c.setLineCap(.round)
            c.addArc(center: center, radius: 48.5, startAngle: 0.6 * .pi, endAngle: 1.06 * .pi, clockwise: false); c.strokePath()
        }
        let rim = image(scale) { c in
            c.saveGState()
            c.addPath(world); c.clip()
            place(gloss, in: c)
            // The thin bright line where the glass turns away, strongest toward the light.
            if let turn = gradient([tone(0xfffbe6, 0.95), tone(0xfff0b4, 0.5), tone(0xf0a030, 0.42)], [0, 0.5, 1]) {
                c.addEllipse(in: CGRect(x: 47, y: 47, width: 106, height: 106)); c.setLineWidth(1.5); c.replacePathWithStrokedPath(); c.clip()
                c.drawLinearGradient(turn, start: CGPoint(x: 140, y: 56), end: CGPoint(x: 62, y: 146), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            c.restoreGState()
            // The light itself, small and sharp, and a second one beside it.
            c.saveGState()
            c.translateBy(x: 124.5, y: 65.5); c.rotate(by: 0.62)
            c.setFillColor(tone(0xffffff, 0.95)); c.fillEllipse(in: CGRect(x: -5.2, y: -2.3, width: 10.4, height: 4.6))
            c.restoreGState()
            c.setFillColor(tone(0xffffff, 0.7)); c.fillEllipse(in: CGRect(x: 132.6, y: 76.4, width: 3.2, height: 3.2))
        }
        // Beads are drawn around their own middle on a 40-unit square.
        let moon = image(scale, units: 40) { c in
            c.translateBy(x: 20, y: 20)
            if let halo = gradient([0.62, 0.18, 0].map { tone(0xffd152, $0) }, [0.3, 0.62, 1]) {
                c.drawRadialGradient(halo, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 17, options: [])
            }
            let round = CGRect(x: -6.6, y: -6.6, width: 13.2, height: 13.2)
            c.saveGState()
            c.addEllipse(in: round); c.clip()
            // Paler than the world it circles, lit from the same side and dark on the other.
            if let glassy = gradient([0xffffff, 0xfff6d8, 0xf0cc86, 0xa8651f, 0x5a2a06].map { tone($0) }, [0, 0.26, 0.58, 0.86, 1]) {
                let light = CGPoint(x: 2.4, y: -2.8), middle = CGPoint(x: 0.6, y: -0.6)
                c.drawRadialGradient(glassy, startCenter: light, startRadius: 0, endCenter: middle, endRadius: 8.6, options: .drawsAfterEndLocation)
            }
            // Light from the world, caught on the dark edge.
            c.setStrokeColor(tone(0xffc35a, 0.7)); c.setLineWidth(1.1)
            c.addArc(center: .zero, radius: 5.6, startAngle: 0.62 * .pi, endAngle: 1.08 * .pi, clockwise: false); c.strokePath()
            c.restoreGState()
            c.setStrokeColor(tone(0x3a1803, 0.8)); c.setLineWidth(0.7); c.addEllipse(in: round); c.strokePath()
            c.setFillColor(tone(0xffffff, 0.95)); c.fillEllipse(in: CGRect(x: 1.2, y: -4.6, width: 3, height: 2.2))
        }
        let spark = image(scale, units: 40) { c in
            c.translateBy(x: 20, y: 20)
            guard let glow = gradient([tone(0xffffff), tone(0xfcf9ea, 0.8), tone(0xffd152, 0.36), tone(0xffd152, 0)], [0, 0.24, 0.56, 1]) else { return }
            c.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 10, options: [])
        }
        func cloud(_ color: Int, _ alpha: Double, _ size: CGSize) -> CGImage? {
            image(scale, units: 40) { c in
                c.translateBy(x: 20, y: 20); c.scaleBy(x: 1, y: size.height / size.width)
                guard let puff = gradient([tone(color, alpha), tone(color, alpha * 0.6), tone(color, 0)], [0, 0.5, 1]) else { return }
                c.drawRadialGradient(puff, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: size.width, options: [])
            }
        }
        return Plates(aura: aura, water: water, belts: belts, cast: cast, tide: tide, shade: shade, rim: rim,
                      far: image(scale) { ring($0, near: false) }, near: image(scale) { ring($0, near: true) },
                      moon: moon, spark: spark, storm: cloud(0xfff6d2, 0.92, CGSize(width: 16, height: 5)), spot: cloud(0x8f3f08, 0.72, CGSize(width: 11, height: 5.4)))
    }

    /// The whole mark standing still, for pictures that never move: the app icon and the disk image.
    static func draw(in c: CGContext, scale: CGFloat, turn: Double = -6 * .pi / 180, lap: Double = 0.08) {
        let plates = scale == 3 ? plates : bake(scale: scale)
        func turned(_ extra: Double = 0, _ draw: () -> Void) {
            c.saveGState()
            c.translateBy(x: 100, y: 100); c.rotate(by: turn + extra); c.translateBy(x: -100, y: -100)
            draw()
            c.restoreGState()
        }
        func stamp(_ plate: CGImage?, at point: CGPoint, wide: Double, high: Double, alpha: Double) {
            c.saveGState()
            c.setAlpha(alpha)
            place(plate, in: c, at: CGRect(x: point.x - wide / 2, y: point.y - high / 2, width: wide, height: high))
            c.restoreGState()
        }
        func beads(near: Bool) {
            for (index, part) in tail.enumerated().reversed() {
                let spot = moon(lap - part.lag + 1), size = 40 * part.size * spot.depth
                if spot.near == near { stamp(index == 0 ? plates.moon : plates.spark, at: spot.point, wide: size, high: size, alpha: part.alpha * (near ? 1 : 0.8)) }
            }
        }
        func rings(near: Bool) {
            place(near ? plates.near : plates.far, in: c)
            c.saveGState()
            c.clip(to: CGRect(x: 0, y: near ? 100 : 0, width: 200, height: 100))
            c.setBlendMode(.sourceAtop)
            stamp(plates.spark, at: glint(0.86), wide: 72, high: 72, alpha: 0.9)
            c.restoreGState()
            beads(near: near)
        }
        place(plates.aura, in: c)
        // Each half of the rings is drawn on its own so the light on it stays on it.
        turned(tilt) { c.beginTransparencyLayer(auxiliaryInfo: nil); rings(near: false); c.endTransparencyLayer() }
        turned {
            c.setStrokeColor(tone(0x3a1803, 0.85)); c.setLineWidth(1.6); c.addPath(world); c.strokePath()
            c.saveGState()
            c.addPath(world); c.clip()
            place(plates.water, in: c); place(plates.tide, in: c)
            c.translateBy(x: 100, y: 100); c.rotate(by: tilt); c.translateBy(x: -100, y: -100)
            place(plates.belts, in: c)
            for storm in storms {
                let spot = surface(storm.lat, storm.start)
                guard spot.facing > 0 else { continue }
                let size = 40 * storm.size
                stamp(storm.dark ? plates.spot : plates.storm, at: spot.point, wide: size * max(0.1, spot.facing), high: size, alpha: pow(spot.facing, 0.7))
            }
            place(plates.cast, in: c)
            c.restoreGState()
            c.saveGState()
            c.addPath(world); c.clip()
            place(plates.shade, in: c)
            c.restoreGState()
            place(plates.rim, in: c)
        }
        var lower = CGAffineTransform(translationX: 0.9, y: 1.3)
        c.setFillColor(tone(0xfcf9ea, 0.45)); c.addPath(bars().copy(using: &lower) ?? bars()); c.fillPath()
        c.setFillColor(tone(0x2a0f02)); c.addPath(bars()); c.fillPath()
        turned(tilt) { c.beginTransparencyLayer(auxiliaryInfo: nil); rings(near: true); c.endTransparencyLayer() }
    }
}

/// The moving mark as layers. The owner sets `layer`'s size and place; everything inside is in canvas units.
@MainActor final class OrbitMark {
    enum Pace: Equatable { case rest, hearing, working }
    let layer = CALayer()
    private let body = CALayer(), back = CALayer(), front = CALayer(), aura = CALayer()
    private let farRing = CALayer(), nearRing = CALayer()
    /// The moon and its tail, once for each half of the rings: a bead shows on the near copy or the far one, never both.
    private var beads = [(layer: CALayer, near: Bool, part: Int)]()
    private var storms = [CALayer](), glints = [CALayer]()
    private let lens = CAShapeLayer(), tide = CALayer(), bars = CAShapeLayer(), etch = CAShapeLayer()
    private var dots = false, sparse = false
    private var meter = 0.0
    private var lap = (start: CACurrentMediaTime(), from: 0.08, period: 9.0, moving: false)
    /// One clock for every mark, so two at the same pace sway together and one can take over from another unseen.
    private static let epoch = CACurrentMediaTime()

    init() {
        let water = CALayer(), mask = CAShapeLayer(), rim = CALayer(), shade = CALayer(), spin = CALayer(), belts = CALayer(), cast = CALayer()
        let farBand = CALayer(), nearBand = CALayer(), farTilt = CALayer(), nearTilt = CALayer()
        let whole = [layer, body, aura, back, front, farRing, nearRing, lens, water, mask, tide, rim, shade, spin, belts, cast, bars, etch, farBand, nearBand, farTilt, nearTilt]
        for part in whole { part.frame = OrbitArt.canvas; part.contentsScale = 2 }
        let plates = OrbitArt.plates
        lens.path = OrbitArt.world; lens.fillColor = nil; lens.lineWidth = 1.6; lens.strokeColor = Nimbus.color(0x3a1803).withAlphaComponent(0.85).cgColor
        mask.path = OrbitArt.world; water.mask = mask
        aura.contents = plates.aura; water.contents = plates.water; tide.contents = plates.tide; shade.contents = plates.shade; rim.contents = plates.rim
        belts.contents = plates.belts; cast.contents = plates.cast
        farBand.contents = plates.far; nearBand.contents = plates.near
        // The weather turns with the world, under the rings' shadow and under the shading that makes it round.
        spin.addSublayer(belts)
        for storm in OrbitArt.storms {
            let cloud = CALayer()
            cloud.bounds = OrbitArt.bead; cloud.contentsScale = 2; cloud.contents = storm.dark ? plates.spot : plates.storm
            spin.addSublayer(cloud); storms.append(cloud)
        }
        spin.addSublayer(cast)
        for part in [tide, spin, shade] { water.addSublayer(part) }
        for near in [false, true] {
            let ring = near ? nearRing : farRing, light = CALayer(), shape = CALayer(), glint = CALayer()
            ring.addSublayer(near ? nearBand : farBand)
            // A light goes round the rings and shows only on them.
            for part in [light, shape] { part.frame = OrbitArt.canvas; part.contentsScale = 2 }
            shape.contents = near ? plates.near : plates.far; light.mask = shape
            glint.bounds = OrbitArt.bead; glint.contentsScale = 2; glint.contents = plates.spark
            light.addSublayer(glint)
            // Two more lights follow the first while it works.
            for _ in 1..<3 {
                let chaser = CALayer()
                chaser.bounds = OrbitArt.bead; chaser.contentsScale = 2; chaser.contents = plates.spark
                light.addSublayer(chaser); glints.append(chaser)
            }
            ring.addSublayer(light); glints.insert(glint, at: glints.count - 2)
            for one in glints.suffix(3) { one.setAffineTransform(CGAffineTransform(scaleX: 1.8, y: 1.8)) }
        }
        for part in OrbitArt.tail.indices.reversed() {
            for near in [false, true] {
                let bead = CALayer()
                bead.bounds = OrbitArt.bead; bead.contentsScale = 2
                bead.contents = part == 0 ? plates.moon : plates.spark
                (near ? nearRing : farRing).addSublayer(bead)
                beads.append((bead, near, part))
            }
        }
        for tilt in [farTilt, nearTilt, spin] { tilt.setAffineTransform(CGAffineTransform(rotationAngle: OrbitArt.tilt)) }
        bars.fillColor = Nimbus.color(0x2a0f02).cgColor
        // A line of light under each bar, as if it were cut into the glass.
        etch.fillColor = Nimbus.frost.withAlphaComponent(0.45).cgColor; etch.setAffineTransform(CGAffineTransform(translationX: 0.9, y: 1.3))
        farTilt.addSublayer(farRing); nearTilt.addSublayer(nearRing)
        lens.addSublayer(water); lens.addSublayer(rim)
        back.addSublayer(farTilt); back.addSublayer(lens); front.addSublayer(nearTilt)
        for part in [aura, back, etch, bars, front] { body.addSublayer(part) }
        layer.addSublayer(body)
        show(.rest, animate: false)
    }

    /// `dots` swaps the waveform for resting dots; `sparse` keeps every other one, as while working.
    func show(_ pace: Pace, dots: Bool = false, sparse: Bool = false, muted: Bool = false, animate: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.dots = dots; self.sparse = sparse
        for part in [back, front, tide, body, aura, farRing, nearRing, bars, etch] { part.removeAllAnimations() }
        let dull = muted ? [CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: 0.18])].compactMap { $0 } : nil
        back.filters = dull; front.filters = dull
        aura.isHidden = muted
        meter = 0; tide.opacity = 1
        for ring in [farRing, nearRing] { ring.setAffineTransform(.identity) }
        body.setAffineTransform(.identity)
        bars.path = OrbitArt.bars(dots: dots, sparse: sparse); etch.path = bars.path
        circle(every: pace == .working ? 2.2 : pace == .hearing ? 5 : 9, animate: animate)
        weather(pace, animate: animate)
        guard animate else { return }
        func oscillate(_ targets: [CALayer], _ key: String, _ start: Double, _ end: Double, _ duration: Double) {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = start; animation.toValue = end; animation.duration = duration
            animation.autoreverses = true; animation.repeatCount = .infinity
            animation.timingFunction = .init(name: .easeInEaseOut)
            for target in targets {
                animation.beginTime = target.convertTime(Self.epoch, from: nil)
                target.add(animation, forKey: key)
            }
        }
        // The world keeps its place whatever it is doing: a ringed world turned like a wheel makes no sense.
        // Work shows in the rings, which swell in time while lights chase round them and the moon hurries.
        oscillate([back, front], "transform.rotation.z", -6 * .pi / 180, 5 * .pi / 180, 4.5)
        oscillate([back, front], "transform.scale", 1, 1.03, 4.5)
        if pace == .working {
            oscillate([farRing, nearRing], "transform.scale", 1, 1.055, 0.65)
            // The world is not idle while its rings work: it turns a little faster, the light inside it comes and goes,
            // and the dots on its face rise one after another. All of it slow.
            oscillate([tide], "opacity", 0.6, 1, 1.3)
            let round = (0...36).map { OrbitArt.thinking(sparse: sparse, beat: Double($0) / 36) }
            for part in [bars, etch] where dots {
                let wave = CAKeyframeAnimation(keyPath: "path")
                wave.values = round; wave.duration = 1.9; wave.repeatCount = .infinity
                wave.beginTime = part.convertTime(Self.epoch, from: nil)
                part.add(wave, forKey: "path")
            }
        }
        // It hangs in the air rather than sitting on the screen, and its glow breathes with it.
        oscillate([body], "transform.translation.y", 1.3, -1.9, 3.4)
        oscillate([aura], "opacity", 0.55, 1, 3.4)
        oscillate([tide], "transform.translation.x", 0, 6, 4)
        oscillate([tide], "transform.translation.y", 0, -3.6, 4)
        oscillate([tide], "transform.rotation.z", 0, .pi / 45, 4)
    }

    /// Sends a layer round a closed path for good, `start` of the way along it, in time with every other mark.
    private func loop(_ layer: CALayer, _ tracks: [(key: String, values: [Double])], every period: Double, from start: Double, animate: Bool) {
        layer.removeAllAnimations()
        for (key, values) in tracks {
            layer.setValue(values[min(values.count - 1, Int((start * Double(values.count - 1)).rounded()))], forKeyPath: key)
            guard animate else { continue }
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values; animation.duration = period; animation.repeatCount = .infinity
            animation.beginTime = layer.convertTime(Self.epoch, from: nil); animation.timeOffset = start * period
            layer.add(animation, forKey: key)
        }
    }

    /// The world turns under its weather and a light goes round the rings: quicker while it listens, quicker still while it works.
    private func weather(_ pace: Pace, animate: Bool) {
        let steps = 72, day = pace == .working ? 8.0 : pace == .hearing ? 12 : 20
        for (cloud, storm) in zip(storms, OrbitArt.storms) {
            let turn = (0...steps).map { OrbitArt.surface(storm.lat, Double($0) / Double(steps)) }
            let across: [Double] = turn.map { Double($0.point.x) }, down: [Double] = turn.map { Double($0.point.y) }
            let wide: [Double] = turn.map { storm.size * max(0.1, $0.facing) }, high = [Double](repeating: storm.size, count: turn.count)
            let seen: [Double] = turn.map { pow(max(0, $0.facing), 0.7) }
            let place: [(key: String, values: [Double])] = [("position.x", across), ("position.y", down), ("opacity", seen)]
            loop(cloud, place + [("transform.scale.x", wide), ("transform.scale.y", high)], every: day, from: storm.start, animate: animate)
        }
        let sweep = (0...steps).map { OrbitArt.glint(Double($0) / Double(steps)) }
        let round: [(key: String, values: [Double])] = [("position.x", sweep.map { Double($0.x) }), ("position.y", sweep.map { Double($0.y) })]
        // Each half of the rings has three lights; only the first shows unless it is working.
        for (index, glint) in glints.enumerated() {
            let place = index % 3, lead = (0.86 + Double(place) / 3).truncatingRemainder(dividingBy: 1)
            loop(glint, round, every: pace == .working ? 1.5 : pace == .hearing ? 4.5 : 7.5, from: lead, animate: animate)
            glint.opacity = place == 0 || (pace == .working && animate) ? 0.9 : 0
        }
    }

    /// Carries on from where another mark's moon is, for a mark that is about to stand in for it.
    func take(after other: OrbitMark) { lap = other.lap }

    /// The moon keeps its place on its path when the pace changes, so it never jumps.
    private func circle(every period: Double, animate: Bool) {
        let now = CACurrentMediaTime()
        let from = lap.moving && animate ? (lap.from + (now - lap.start) / lap.period).truncatingRemainder(dividingBy: 1) : 0.08
        lap = (now, from, period, animate)
        let steps = 72
        let laps = (0...steps).map { OrbitArt.moon(Double($0) / Double(steps)) }
        for (bead, near, index) in beads {
            let part = OrbitArt.tail[index], start = (from - part.lag + 1).truncatingRemainder(dividingBy: 1), spot = OrbitArt.moon(start)
            let alpha = part.alpha * (near ? 1 : 0.8)
            bead.removeAllAnimations()
            bead.position = spot.point; bead.opacity = spot.near == near ? Float(alpha) : 0
            bead.setAffineTransform(CGAffineTransform(scaleX: part.size * spot.depth, y: part.size * spot.depth))
            guard animate else { continue }
            let x = CAKeyframeAnimation(keyPath: "position.x"), y = CAKeyframeAnimation(keyPath: "position.y")
            let size = CAKeyframeAnimation(keyPath: "transform.scale"), seen = CAKeyframeAnimation(keyPath: "opacity")
            x.values = laps.map(\.point.x); y.values = laps.map(\.point.y); size.values = laps.map { part.size * $0.depth }
            seen.values = near ? [alpha, 0] : [0, alpha]; seen.keyTimes = [0, 0.5, 1]; seen.calculationMode = .discrete
            for (key, animation) in [("position.x", x), ("position.y", y), ("transform.scale", size), ("opacity", seen)] {
                animation.duration = period; animation.repeatCount = .infinity; animation.timeOffset = start * period
                bead.add(animation, forKey: key)
            }
        }
    }

    /// One frame of sound: the waveform moves, the rings widen and the colour inside brightens with the level.
    func hear(_ level: Double, at time: Double) {
        meter += (level - meter) * (level > meter ? 0.52 : 0.14)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tide.opacity = Float(0.42 + 0.58 * meter)
        let wide = 1 + 0.06 * meter, whole = 1 + 0.03 * meter
        for ring in [farRing, nearRing] { ring.setAffineTransform(CGAffineTransform(scaleX: wide, y: wide)) }
        body.setAffineTransform(CGAffineTransform(scaleX: whole, y: whole))
        bars.path = OrbitArt.bars(dots: dots, sparse: sparse, at: time, meter: meter); etch.path = bars.path
        CATransaction.commit()
    }
}

@MainActor final class NimbusOrb: NSButton {
    private let mark = OrbitMark()
    private var link: CADisplayLink?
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
        layer?.addSublayer(mark.layer)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motion), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        motion()
    }

    func updateLabel() {
        let name = (window as? MicPanel)?.typeLabel ?? "Type a request"
        let help = "Drag to move. Right-click for options."
        setAccessibilityLabel(name); setAccessibilityHelp(help)
        toolTip = name + " · " + help
    }
    func show(_ state: MicMode, in rect: CGRect) {
        let changed = state != mode || toolTip == nil
        mode = state
        frame = rect
        updateLabel()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        mark.layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        fold(0)
        if changed { motion() }
    }

    /// Takes up another mark's motion where that one is, so this one can replace it unseen.
    func follow(_ other: OrbitMark) { mark.take(after: other); motion() }

    func fold(_ amount: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let scale = bounds.width / 200 * (1 - 0.55 * amount)
        mark.layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()
    }

    @objc private func motion() {
        link?.invalidate(); link = nil
        guard window != nil, !mode.composer else { return }
        let dots = mode == .working || mode == .menu || mode == .alert || mode == .starting
        mark.show(mode == .working ? .working : mode == .listening ? .hearing : .rest, dots: dots, sparse: mode == .working,
                  muted: mode == .alert || mode == .starting, animate: HaloInk.animate)
        guard HaloInk.animate, mode == .listening else { return }
        link = displayLink(target: self, selector: #selector(tick(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard window?.occlusionState.contains(.visible) == true else { return }
        let input = Double(hearing?.meter(at: ProcessInfo.processInfo.systemUptime) ?? 0)
        mark.hear(min(1, sqrt(max(0, input - 0.0005)) * 4), at: link.timestamp)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let panel = window as? MicPanel else { return false }
        panel.showMenu()
        return true
    }

    override func mouseDown(with event: NSEvent) { (window as? MicPanel)?.trackPress() }
}

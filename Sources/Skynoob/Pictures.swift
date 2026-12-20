import Agent
import AppKit
import UniformTypeIdentifiers

/// Still pictures made from the same drawing as the live mark: the app icon and the disk image's window.
/// `--art FOLDER` writes them for build.sh and dmg.sh, so no picture is kept in the repository.
@MainActor enum Pictures {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static func canvas(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(height)); c.scaleBy(x: 1, y: -1)
        draw(c)
        return c.makeImage()
    }
    private static func gradient(_ colors: [(Int, CGFloat)], _ stops: [CGFloat]) -> CGGradient? {
        CGGradient(colorsSpace: space, colors: colors.map { Nimbus.color($0.0).withAlphaComponent($0.1).cgColor } as CFArray, locations: stops)
    }
    /// A soft pool of one colour, as wide and tall as given, fading to nothing at its edge.
    private static func pool(_ c: CGContext, _ rgb: Int, _ alpha: CGFloat, center: CGPoint, radii: CGSize, fade: CGFloat = 0.7) {
        guard let glow = gradient([(rgb, alpha), (rgb, 0)], [0, fade]) else { return }
        c.saveGState()
        c.translateBy(x: center.x, y: center.y); c.scaleBy(x: radii.width, y: radii.height)
        c.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        c.restoreGState()
    }
    private static func mark(_ c: CGContext, center: CGPoint, side: CGFloat) {
        let scale = side / 200
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -0.04 * side), blur: 0.07 * side, color: Nimbus.color(0x050200).withAlphaComponent(0.6).cgColor)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.translateBy(x: center.x - side / 2, y: center.y - side / 2); c.scaleBy(x: scale, y: scale)
        OrbitArt.draw(in: c, scale: max(1, scale.rounded(.up)))
        c.endTransparencyLayer()
        c.restoreGState()
    }

    /// The icon follows the Mac's grid: an 824-point tile on a 1024-point canvas, with the still mark in the middle.
    static func icon(_ side: Int) -> CGImage? {
        canvas(side, side) { c in
            let unit = CGFloat(side) / 1024
            c.scaleBy(x: unit, y: unit)
            let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
            let shape = CGPath(roundedRect: tile, cornerWidth: 185.4, cornerHeight: 185.4, transform: nil)
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 22 * unit, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            c.setFillColor(Nimbus.color(0x251002).cgColor); c.addPath(shape); c.fillPath()
            c.restoreGState()
            c.saveGState()
            c.addPath(shape); c.clip()
            if let sky = gradient([(0x623404, 1), (0x251002, 1), (0x090301, 1)], [0, 0.55, 1]) {
                c.drawLinearGradient(sky, start: CGPoint(x: 370, y: 100), end: CGPoint(x: 654, y: 924), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            pool(c, 0xffd152, 0.4, center: CGPoint(x: 512, y: 100 + 824 * 1.12), radii: CGSize(width: 824 * 0.9, height: 824 * 0.6))
            c.restoreGState()
            c.setStrokeColor(Nimbus.frost.withAlphaComponent(0.2).cgColor); c.setLineWidth(4)
            c.addPath(CGPath(roundedRect: tile.insetBy(dx: 2, dy: 2), cornerWidth: 183.4, cornerHeight: 183.4, transform: nil)); c.strokePath()
            mark(c, center: CGPoint(x: 512, y: 512), side: 586)
        }
    }

    /// Finder cannot animate a disk image's window, so this is a still of the same sky: 660 by 400 points,
    /// and 40 more of the same below in case a Finder with a shorter title bar shows a little further down.
    static func backdrop(scale: Int) -> CGImage? {
        canvas(660 * scale, 440 * scale) { c in
            c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            if let sky = gradient([(0x0f0501, 1), (0x341600, 1), (0x9f5c0c, 1), (0x9f5c0c, 1), (0xe7bf57, 1)], [0, 0.36, 0.54, 0.6, 1]) {
                c.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 400), options: [.drawsAfterEndLocation])
            }
            pool(c, 0x984a1a, 0.34, center: CGPoint(x: 145, y: 72), radii: CGSize(width: 462, height: 240))
            pool(c, 0xee921a, 0.4, center: CGPoint(x: 554, y: 120), radii: CGSize(width: 396, height: 200))
            pool(c, 0xffd152, 0.8, center: CGPoint(x: 330, y: 436), radii: CGSize(width: 594, height: 184), fade: 0.72)
            // Finder writes the names in black whatever the appearance, so the sky is already light where they sit.
            c.setStrokeColor(Nimbus.frost.withAlphaComponent(0.8).cgColor); c.setLineWidth(2); c.setLineCap(.round); c.setLineJoin(.round)
            c.translateBy(x: 300, y: 176)
            c.move(to: CGPoint(x: 4, y: 14)); c.addLine(to: CGPoint(x: 54, y: 14))
            c.move(to: CGPoint(x: 43, y: 5)); c.addLine(to: CGPoint(x: 54, y: 14)); c.addLine(to: CGPoint(x: 43, y: 23))
            c.strokePath()
        }
    }

    private static func save(_ image: CGImage?, _ file: URL) throws {
        guard let image, let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Issue("could not draw \(file.lastPathComponent)") }
        CGImageDestinationAddImage(out, image, nil)
        guard CGImageDestinationFinalize(out) else { throw Issue("could not write \(file.lastPathComponent)") }
    }
    static func write(to folder: URL) throws {
        let icons = folder.appendingPathComponent("Skynoob.iconset")
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        for side in [16, 32, 128, 256, 512] {
            try save(icon(side), icons.appendingPathComponent("icon_\(side)x\(side).png"))
            try save(icon(side * 2), icons.appendingPathComponent("icon_\(side)x\(side)@2x.png"))
        }
        try save(backdrop(scale: 1), folder.appendingPathComponent("background.png"))
        try save(backdrop(scale: 2), folder.appendingPathComponent("background@2x.png"))
    }
}

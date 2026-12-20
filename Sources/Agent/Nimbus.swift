import AppKit

@MainActor package enum Nimbus {
    package static func color(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    package static let water = [0xa5fff1, 0x44d6ee, 0x3a8bfb, 0x997efe].map { color($0).cgColor }
    package static let night = color(0x092a41)
    package static let frost = color(0xf6fbff)
    package static let aqua = color(0x89f8ed)
}

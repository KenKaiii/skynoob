import AppKit

/// The app's colours. Ember: warm gold to amber on a near-black brown.
@MainActor package enum Nimbus {
    package static func color(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    package static let water = [0xfef4b6, 0xfdce4e, 0xee921a, 0x984a1a].map { color($0).cgColor }
    package static let night = color(0x110702)
    package static let frost = color(0xfcf9ea)
    package static let accent = color(0xffd152)
    package static let line = color(0x251203)
}

/// The words the app was started with. Any program on the Mac can start it, and the checking switches would lend that program this app's
/// permissions, so a copy signed for handing out takes only the ones it starts itself with.
package enum Switches {
    private static let handedOut: Set = ["--setup", "--practice", "--update", "--tag", "--from", "--allowed"]

    package static func kept(_ words: [String], published: @autoclosure () -> Bool) -> [String] {
        guard words.dropFirst().contains(where: { $0.hasPrefix("--") }), published() else { return words }
        var keeping = false
        return words.prefix(1) + words.dropFirst().filter { word in
            if word.hasPrefix("--") { keeping = handedOut.contains(word) }
            return keeping
        }
    }
}

import Foundation

/// A release number such as 1.2.3. Compared number by number, so 1.2.10 comes after 1.2.9 and 1.0 is the same as 1.0.0.
package struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    package let parts: [Int]

    /// `1.2.3`, `1.2` or `v1.2.3`: one to four whole numbers with dots between them and nothing else.
    package init?(_ text: String) {
        var text = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if text.first == "v" { text.removeFirst() }
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(pieces.count) else { return nil }
        var parts = [Int]()
        for piece in pieces {
            guard (1...9).contains(piece.count), piece.allSatisfy({ ("0"..."9").contains($0) }), let number = Int(piece) else { return nil }
            parts.append(number)
        }
        self.parts = parts
    }
    private func part(_ index: Int) -> Int { index < parts.count ? parts[index] : 0 }
    package static func < (a: Self, b: Self) -> Bool {
        for index in 0..<max(a.parts.count, b.parts.count) where a.part(index) != b.part(index) { return a.part(index) < b.part(index) }
        return false
    }
    package static func == (a: Self, b: Self) -> Bool { !(a < b) && !(b < a) }
    package var description: String { parts.map(String.init).joined(separator: ".") }
}

/// A published version: its page, and the archive a running copy installs from.
package struct Release: Equatable, Sendable {
    package let version: AppVersion
    package let page: URL
    package let archive: URL
    package let size: Int
}

package enum UpdateFault: Error, Equatable, Sendable {
    /// Not the feed's format, or no usable version or size in it.
    case unreadable
    /// The release carries no archive for the app.
    case noArchive
    /// A page or an archive somewhere other than this project's own releases.
    case elsewhere
}

/// Where new versions are announced and what counts as one. Nothing here touches the network or the disk.
package enum UpdateFeed {
    package static let project = "https://github.com/KenKaiii/skynoob"
    package static let archive = "Skynoob.zip"
    /// The newest full release. GitHub leaves drafts and pre-releases out of it.
    package static let latest = "https://api.github.com/repos/KenKaiii/skynoob/releases/latest"
    package static let every: TimeInterval = 24 * 60 * 60
    /// Far above the app's real size. A larger archive is never downloaded.
    package static let limit = 400_000_000

    /// One named release, pre-releases included. Only the `--update` probe asks for it.
    package static func tagged(_ tag: String) -> String? {
        AppVersion(tag) == nil ? nil : "https://api.github.com/repos/KenKaiii/skynoob/releases/tags/" + tag
    }

    /// Reads GitHub's description of one release. Addresses are only believed when they lie inside this project's releases.
    package static func release(from data: Data) throws -> Release {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = root["tag_name"] as? String, let version = AppVersion(tag) else { throw UpdateFault.unreadable }
        guard let page = (root["html_url"] as? String).flatMap({ place($0, under: project + "/releases/") }) else { throw UpdateFault.elsewhere }
        let assets = root["assets"] as? [[String: Any]] ?? []
        guard let asset = assets.first(where: { $0["name"] as? String == archive }) else { throw UpdateFault.noArchive }
        guard let address = asset["browser_download_url"] as? String, let url = place(address, under: project + "/releases/download/"),
              url.pathComponents.count == 7, url.lastPathComponent == archive else { throw UpdateFault.elsewhere }
        guard let size = asset["size"] as? Int, (1...limit).contains(size) else { throw UpdateFault.unreadable }
        return Release(version: version, page: page, archive: url, size: size)
    }
    /// An address that starts with `prefix` and goes on in plain path characters only, so it cannot climb out or carry anything along.
    private static func place(_ address: String, under prefix: String) -> URL? {
        guard address.hasPrefix(prefix) else { return nil }
        let rest = address.dropFirst(prefix.count)
        let plain = rest.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-/".contains($0)) }
        guard !rest.isEmpty, plain, !rest.contains(".."), !rest.contains("//") else { return nil }
        return URL(string: address)
    }

    package static func newer(_ release: Release, than running: AppVersion) -> Bool { release.version > running }
    /// A downloaded copy is only put in place when it is the version that was announced and that version is ahead of the running one.
    package static func accepts(inside: AppVersion?, announced: AppVersion, running: AppVersion) -> Bool {
        inside == announced && announced > running
    }
    /// Whether it is time to ask again. A clock that has gone backwards counts as time passed.
    package static func due(last: Date?, now: Date, every: TimeInterval = every) -> Bool {
        guard let last else { return true }
        let gap = now.timeIntervalSince(last)
        return gap >= every || gap < 0
    }
}

/// Whether this copy may replace itself, and what the menu says when it may not.
package enum UpdateStanding: Equatable, Sendable {
    case ready
    /// Not signed with a Developer ID: built on this Mac, so no published version is the same app.
    case source
    /// Still on its disk image, or where macOS runs a download that has not been moved yet.
    case unmoved
    /// Its folder cannot be changed from this account.
    case locked

    package static func judge(developerID: Bool, path: String, readOnly: Bool, writable: Bool) -> Self {
        guard developerID else { return .source }
        if readOnly || path.contains("/AppTranslocation/") { return .unmoved }
        return writable ? .ready : .locked
    }
    package var reason: String? {
        switch self {
        case .ready: nil
        case .source: "Built from source"
        case .unmoved: "Move Skynoob to Applications to get updates"
        case .locked: "This account can’t change Skynoob’s folder"
        }
    }
}

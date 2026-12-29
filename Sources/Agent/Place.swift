import Foundation

/// Where this copy keeps what it saves. Only the released app reads the owner's logins and sessions: a copy built on this Mac,
/// which build.sh gives an ID of its own, and a test tool without one keep theirs apart.
package enum Place {
    package static let released = "local.skynoob.mac", built = "local.skynoob.dev"
    package static let id = id(of: Bundle.main.bundleIdentifier)
    package static let folder = folder(for: id)

    package static func id(of bundle: String?) -> String { bundle == released ? released : built }
    package static func folder(for id: String) -> URL {
        .applicationSupportDirectory.appending(path: id == released ? "Skynoob" : "Skynoob Dev", directoryHint: .isDirectory)
    }
    /// Emptied at every launch, so a copy may only ever have its own.
    package static func updates(for id: String) -> URL { .cachesDirectory.appending(path: id + "/Update", directoryHint: .isDirectory) }
}

import Foundation

struct InstalledApp: Sendable, Equatable {
    let name: String
    let url: URL
    static let catalog: [InstalledApp] = {
        let roots = ["/System/Applications", "/System/Applications/Utilities", "/Applications"]
        return roots.flatMap { root in
            let entries = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            return (entries ?? []).compactMap { file -> InstalledApp? in
                guard file.pathExtension == "app", file != Bundle.main.bundleURL, file.resolvingSymlinksInPath().deletingLastPathComponent().path == root else { return nil }
                return InstalledApp(name: file.deletingPathExtension().lastPathComponent, url: file)
            }
        }
    }()
    static func named(_ name: String) -> InstalledApp? {
        let matches = catalog.filter { $0.name == name }
        return matches.count == 1 ? matches[0] : nil
    }
}

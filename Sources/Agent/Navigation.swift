import Foundation

enum Navigation {
    static func safe(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host, url.user == nil, url.password == nil,
              url.port == nil, host.range(of: #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,24}$"#, options: .regularExpression) != nil else { return false }
        return !host.lowercased().hasSuffix(".local") && !host.lowercased().hasSuffix(".localhost")
    }
    static func destination(_ literal: String, from turn: String) -> URL? {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "!?;,()\\\""))
        guard turn.components(separatedBy: separators).contains(where: { $0 == literal || $0 == literal + "." }),
              let url = URL(string: "https://" + literal + "/"), safe(url), url.host == literal,
              url.path == "/", url.query == nil, url.fragment == nil else { return nil }
        return url
    }
    // Optional system metadata supplies candidates, not permission to navigate.
    static let installedSites: Set<String> = {
        let root = URL(fileURLWithPath: "/System/Library/PrivateFrameworks", isDirectory: true)
        let safari = root.appendingPathComponent("SafariShared.framework/Resources/SitesAllowedToAutoplay.plist")
        let web = root.appendingPathComponent("WebContentAnalysis.framework/Resources/metasites.txt")
        var names = Set<String>()
        if let data = try? Data(contentsOf: safari),
           let hosts = try? PropertyListDecoder().decode([String].self, from: data) {
            names.formUnion(hosts)
        }
        if let lines = try? String(contentsOf: web, encoding: .utf8) {
            names.formUnion(lines.split(whereSeparator: \.isNewline).map(String.init))
        }
        return names.filter { $0.split(separator: ".").count == 2 && destination($0, from: $0) != nil }
    }()

    static func sites(in turn: String, verified: Set<String>, catalog: Set<String> = installedSites) -> [String] {
        let parts = turn.components(separatedBy: .whitespacesAndNewlines.union(.init(charactersIn: "!?;,()\"")))
            .map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
        var explicit = Set(parts.filter { $0.contains(".") && destination($0, from: turn) != nil })
        // Speech recognition can leave a dictated separator as a word.
        for i in parts.indices where i > 0 && i + 1 < parts.count && parts[i].lowercased() == "dot" {
            let host = parts[i-1] + "." + parts[i+1]
            guard (i < 2 || parts[i-2].lowercased() != "dot"),
                  (i+2 >= parts.count || parts[i+2].lowercased() != "dot"),
                  destination(host, from: host) != nil else { continue }
            explicit.insert(host)
        }
        guard explicit.isEmpty else { return explicit.sorted() }
        guard !parts.contains(where: { $0.contains(".") || $0.lowercased() == "dot" }) else { return [] }
        let words = Set(parts.map { $0.lowercased() })
        let matches = verified.union(catalog).filter { host in
            let labels = host.split(separator: ".")
            guard labels.count == 2, let name = labels.first, name.count >= 3,
                  words.contains(name.lowercased()) else { return false }
            return destination(host, from: host) != nil
        }
        return matches.count == 1 ? Array(matches) : []
    }

    static func destination(_ host: String, request: String, memory: AgentMemory) -> URL? {
        guard sites(in: request, verified: memory.verifiedSites).contains(host) else { return nil }
        return destination(host, from: host)
    }

    static func reached(_ page: URL, destination: URL) -> Bool {
        guard safe(page), safe(destination), let current = page.host?.lowercased(), let expected = destination.host?.lowercased() else { return false }
        return current == expected || current == "www." + expected || expected == "www." + current
    }

    static func results(_ next: Screen, after previous: Screen, query: String) -> Bool {
        guard next.page?.host == previous.page?.host, next.page.map(safe) == true else { return false }
        let changed = next.blocks.filter { line in
            line.kind != .pixel && line.kind != .icon && !previous.blocks.contains(where: { $0.text == line.text })
        }
        if changed.contains(where: { $0.text.mentions(query) && ($0.kind == .heading || $0.text.mentions("results")) }),
           changed.contains(where: { !$0.text.mentions("results") && $0.kind != .heading }) { return true }
        // Some sites echo the search in the URL and title rather than a results heading.
        guard let page = next.page, page != previous.page, next.window.mentions(query),
              let params = URLComponents(url: page, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems,
              params.contains(where: {
                  $0.value?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding?.caseInsensitiveCompare(query) == .orderedSame
              }) else { return false }
        let terms = Set(query.tokens)
        return changed.contains { line in
            guard line.kind == .link, let url = line.url, safe(url), url != page,
                  !previous.links.values.contains(url) else { return false }
            return terms.intersection(line.text.tokens).count >= min(2, terms.count)
        }
    }
}

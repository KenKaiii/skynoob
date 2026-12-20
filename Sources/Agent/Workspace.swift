import Foundation

extension String {
    func page(offset: Int, bytes: Int) throws -> String {
        guard (0...unicodeScalars.count).contains(offset), bytes >= 48 else { throw Issue("Invalid page offset or size") }
        var text = "", next = offset
        for scalar in unicodeScalars.dropFirst(offset) {
            if text.utf8.count + scalar.utf8.count > bytes - 40 { return "More: offset \(next)\n" + text }
            text.unicodeScalars.append(scalar)
            next += 1
        }
        return text
    }
}

package struct Workspace: Codable, Sendable {
    package struct File: Codable, Sendable, Equatable {
        package var name: String
        package var revision = 0
        package var text = ""
        package var trashed = false
    }
    var revision = 0
    private(set) var files = [String: File]()
    var sorted: [File] { files.values.sorted { $0.name < $1.name } }
    private func path(_ raw: String) throws -> String {
        let name = raw.precomposedStringWithCanonicalMapping
        guard !name.hasPrefix("~"), !name.contains(":"), !name.contains("\\"), name.utf8.count <= 180,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw Issue("Use a short session-relative name without empty, . or .. components")
        }
        return name
    }
    mutating func apply(_ args: [String: Any], bytes: Int) throws -> String {
        let op = try args.string("op"), offset = try args.integer("offset", default: 0)
        if op == "list" {
            let lines = sorted.map { "\($0.trashed ? "Trash " : "")r\($0.revision) \($0.text.utf8.count) bytes \($0.name.debugDescription)" }
            return try (lines.isEmpty ? "No files" : lines.joined(separator: "\n")).page(offset: offset, bytes: bytes)
        }
        let name = try path(args.string("name"))
        guard var file = files[name] ?? (op == "write" ? File(name: name) : nil) else { throw Issue("No such session file") }
        if op == "read" {
            if args["revision"] != nil, try args.integer("revision") != file.revision { throw Issue("Revision changed; restart reading") }
            let header = "revision \(file.revision)\(file.trashed ? " (Trash)" : "")\n"
            return try header + file.text.page(offset: offset, bytes: bytes - header.utf8.count)
        }
        guard try args.integer("revision") == file.revision else { throw Issue("Revision changed; read again before editing") }
        guard file.trashed == (op == "restore") else { throw Issue("Check file trash status") }
        switch op {
        case "write": file.text = try args.string("text")
        case "append": file.text += try args.string("text")
        case "patch":
            let old = try args.string("old")
            guard !old.isEmpty, let match = file.text.range(of: old, options: .literal),
                  file.text.range(of: old, options: [.literal, .backwards]) == match else { throw Issue("Expected exactly one literal match") }
            file.text.replaceSubrange(match, with: try args.string("text"))
        case "rename":
            file.name = try path(args.string("to"))
            guard files[file.name] == nil else { throw Issue("That name is in use, including in Trash") }
        case "trash": file.trashed = true
        case "restore": file.trashed = false
        default: throw Issue("Unknown file operation")
        }
        let other = files.values.reduce(0) { $0 + ($1.name == name ? 0 : $1.text.utf8.count) }
        guard file.text.utf8.count <= 524_288, other + file.text.utf8.count <= 4_194_304, files.count < 512 || files[name] != nil else {
            throw Issue("Session limit: 512 files, 512 KiB each, 4 MiB total including Trash")
        }
        revision += 1; file.revision = revision
        files[name] = nil; files[file.name] = file
        return "\(op) completed, revision \(file.revision)"
    }
}

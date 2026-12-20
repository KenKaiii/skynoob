import Foundation
import Darwin

package struct Skill: Codable, Sendable, Identifiable {
    package let id: URL
    package let name: String
    package let detail: String
    package var enabled = false
    private var temporaryText: String?

    static func workflow(_ args: [String: Any], folder: URL?) throws -> Skill {
        let name = try args.string("name"), detail = try args.string("description"), body = try args.string("instructions")
        guard validName(name), !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, detail.utf8.count <= 512,
              detail.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !body.contains("\0") else { throw Issue("Use a short skill name, single-line description and nonempty instructions") }
        let header = "---\nname: \(name)\ndescription: \(detail)\n---\n"
        let data = Data((header + body).utf8)
        guard data.count <= 262_144 else { throw Issue("Skill exceeds 256 KiB") }
        let directory = (folder ?? URL.temporaryDirectory).appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let file = directory.appending(path: "SKILL.md")
        if let folder {
            let manager = FileManager.default
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .withoutOverwriting)
            var skill = try read(file.resolvingSymlinksInPath(), full: true).0
            skill.enabled = true
            return skill
        }
        return Skill(id: file, name: name, detail: detail, enabled: true, temporaryText: body)
    }
    private static func validName(_ name: String) -> Bool {
        (1...64).contains(name.count) && name.allSatisfy { $0.isLetter || $0.isNumber || "-_".contains($0) }
    }

    private static func read(_ url: URL, full: Bool) throws -> (Skill, String) {
        guard url.isFileURL, url.lastPathComponent == "SKILL.md", url.resolvingSymlinksInPath().path == url.standardizedFileURL.path else {
            throw Issue("Select a regular SKILL.md file")
        }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Issue("Skill file unavailable") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 262_144 else { throw Issue("Use a regular SKILL.md up to 256 KiB") }
        let data = try handle.read(upToCount: full ? 262_145 : 8192) ?? Data()
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---\n") else { throw Issue("Missing skill front matter") }
        var fields = [String: String]()
        for line in text[..<end.lowerBound].split(separator: "\n") {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2 { fields[String(pair[0])] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")) }
        }
        guard let name = fields["name"], validName(name),
              let detail = fields["description"], !detail.isEmpty else { throw Issue("Skill needs a name and description") }
        let body = full ? String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if full, body.isEmpty { throw Issue("Skill instructions are empty") }
        return (Skill(id: url, name: name, detail: detail.clipped(512)), body)
    }
    static func discover(in folder: URL) throws -> [Skill] {
        let base = folder.resolvingSymlinksInPath()
        if base.lastPathComponent == "SKILL.md" { return [try read(base, full: false).0] }
        let direct = base.appending(path: "SKILL.md")
        if FileManager.default.fileExists(atPath: direct.path) { return [try read(direct, full: false).0] }
        let children = try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        let found = children.compactMap { try? read($0.appending(path: "SKILL.md"), full: false).0 }
        guard !found.isEmpty else { throw Issue("No readable SKILL.md workflows here") }
        return found.sorted { $0.name < $1.name }
    }
    func instructions() throws -> String {
        if let temporaryText { return temporaryText }
        let (current, text) = try Self.read(id, full: true)
        guard current.name == name, current.detail == detail else { throw Issue("Skill metadata changed. Re-add it in Tools.") }
        return text
    }
}

@MainActor package final class DesktopTools {
    private struct Settings: Codable {
        var skills = [Skill]()
        var servers = [MCPServer]()
    }
    private let defaults: UserDefaults?
    private let folder: URL?
    private let unreadable: Bool
    package var onAdded: ((String, Bool) -> Void)?
    package var temporary: Bool { folder == nil }
    private var settings: Settings
    private var clients = [UUID: MCPClient]()
    private static let key = "desktopTools.v1"
    package var skills: [Skill] { settings.skills }
    package var servers: [MCPServer] { settings.servers }
    package init(defaults: UserDefaults? = nil, temporary: Bool = false, folder: URL = .applicationSupportDirectory.appending(path: "Skynoob/Skills")) {
        self.defaults = defaults
        self.folder = temporary || defaults == nil ? nil : folder
        let data = defaults?.data(forKey: Self.key)
        let previous = data.flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        unreadable = data != nil && previous == nil
        settings = previous ?? Settings()
    }
    private func checkSettings() throws {
        guard !unreadable else { throw Issue("Couldn’t read existing Tools settings. Nothing was replaced.") }
    }
    private func save(_ next: Settings) throws {
        try checkSettings()
        if !temporary, let defaults { defaults.set(try JSONEncoder().encode(next), forKey: Self.key) }
        settings = next
    }
    @discardableResult package func addSkills(_ url: URL, enableNew: Bool = false) throws -> Int {
        var next = settings
        let found = try Skill.discover(in: url)
        for var skill in found {
            if !enableNew { next.skills.removeAll { $0.id == skill.id } }
            guard !next.skills.contains(where: { $0.name == skill.name || $0.id == skill.id }) else { throw Issue("Skill already added") }
            if enableNew { _ = try skill.instructions(); skill.enabled = true }
            next.skills.append(skill)
        }
        try save(next)
        return found.count
    }
    private func saveWorkflow(_ args: [String: Any]) throws -> String {
        try checkSettings()
        let name = try args.string("name")
        guard !skills.contains(where: { $0.name == name }) else { throw Issue("Skill already added. Existing instructions unchanged.") }
        var next = settings
        let skill = try Skill.workflow(args, folder: folder)
        next.skills.append(skill)
        try save(next)
        onAdded?(name, false)
        return "Saved and enabled skill \(name)" + (temporary ? " for this temporary session only" : "")
    }
    package func setSkill(_ id: URL, enabled: Bool) throws {
        var next = settings
        guard let i = next.skills.firstIndex(where: { $0.id == id }) else { throw Issue("Skill unavailable") }
        if enabled { _ = try next.skills[i].instructions() }
        next.skills[i].enabled = enabled
        try save(next)
    }
    package func add(_ server: MCPServer, token: String) throws {
        guard !servers.contains(where: { $0.name == server.name || $0.id == server.id }) else { throw Issue("Duplicate server name") }
        try checkSettings()
        try server.validate()
        if !token.isEmpty { try storeToken(token, for: server) }
        var next = settings, added = server
        added.enabled = false
        next.servers.append(added)
        try save(next)
    }
    private func storeToken(_ token: String, for server: MCPServer) throws {
        guard !server.local, !temporary, !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }), Keychain.save(token, account: server.account) else {
            throw Issue("Cannot store token. Use a saved configuration and an HTTP endpoint.")
        }
    }
    package func setToken(_ token: String, for id: UUID) throws {
        guard let server = servers.first(where: { $0.id == id }) else { throw Issue("Server unavailable") }
        try storeToken(token, for: server)
        clients.removeValue(forKey: id)?.close()
    }
    package func setServer(_ id: UUID, enabled: Bool) throws {
        var next = settings
        guard let i = next.servers.firstIndex(where: { $0.id == id }) else { throw Issue("Server unavailable") }
        if enabled { try next.servers[i].validate() }
        next.servers[i].enabled = enabled
        try save(next)
        if !enabled { clients.removeValue(forKey: id)?.close() }
    }
    private func client(_ server: MCPServer) -> MCPClient {
        if let client = clients[server.id] { return client }
        let token = server.local || defaults == nil ? nil : Keychain.read(server.account)
        let client = MCPClient(server, token: token)
        clients[server.id] = client
        return client
    }
    package func test(_ id: UUID) async throws {
        guard let server = servers.first(where: { $0.id == id }) else { throw Issue("Server unavailable") }
        let connection = client(server)
        defer {
            if !server.enabled, clients[id] === connection { clients.removeValue(forKey: id)?.close() }
        }
        _ = try await connection.run(.tools, args: [:])
    }
    package func close() { for client in clients.values { client.close() }; clients.removeAll() }
    private var workflows: [String] { skills.filter(\.enabled).map { "\($0.name): \($0.detail)" } }
    private var names: [String] { servers.filter(\.enabled).map(\.name) }
    var catalog: String {
        let list = names.prefix(16).map { "MCP: " + $0 } + workflows.prefix(12).map { "Skill: " + $0 }
        return list.joined(separator: "\n").clipped(1500)
    }
    private func manageSkills(_ args: [String: Any]) throws -> String {
        switch try args["op"] == nil ? "list" : args.string("op") {
        case "list": return workflows.isEmpty ? "No enabled skills" : workflows.joined(separator: "\n")
        case "create": return try saveWorkflow(args)
        case "import":
            let path = try args.string("path")
            guard path.hasPrefix("/"), !path.contains("\0") else { throw Issue("Use the full path to SKILL.md or its folder") }
            let count = try addSkills(URL(filePath: path), enableNew: true)
            onAdded?("\(count) imported", false)
            return "Imported and enabled \(count) skill(s)" + (temporary ? " for this temporary session only" : "")
        default: throw Issue("Use skills list, import or create")
        }
    }
    private func manageServers(_ args: [String: Any]) throws -> String {
        switch try args["op"] == nil ? "list" : args.string("op") {
        case "list":
            return servers.isEmpty ? "No servers" : servers.map { $0.name + ($0.enabled ? " (on)" : " (off)") }.joined(separator: "\n")
        case "add":
            guard args.keys.allSatisfy({ ["op", "name", "endpoint", "arguments"].contains($0) }),
                  let arguments = (args["arguments"] ?? [String]()) as? [String] else { throw Issue("Use name, endpoint and optional literal arguments only. No credentials.") }
            let server = try MCPServer(name: args.string("name"), endpoint: args.string("endpoint"), arguments: arguments)
            try add(server, token: "")
            onAdded?(server.name, true)
            return "Added \(server.name)" + (temporary ? " for this temporary session only" : "") + ". Off. The owner can switch it on in Tools → MCP servers."
        default: throw Issue("Use servers list or add")
        }
    }
    func run(_ call: ToolCall) async throws -> String {
        try Task.checkCancellation()
        let args = call.arguments
        switch call.name {
        case .skills: return try manageSkills(args)
        case .servers: return try manageServers(args)
        case .skill:
            let name = try args.string("name")
            guard let skill = skills.first(where: { $0.enabled && $0.name == name }) else { throw Issue("Skill unavailable") }
            return try skill.instructions()
        case .tools, .schema, .call:
            let name = try args.string("server")
            guard let server = servers.first(where: { $0.enabled && $0.name == name }) else { throw Issue("Server not connected. The owner can enable it in Tools.") }
            return try await client(server).run(call.name, args: args)
        default: throw Issue("Unknown tool")
        }
    }
}

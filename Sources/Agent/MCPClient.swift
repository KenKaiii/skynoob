import Foundation

package struct MCPServer: Codable, Sendable, Identifiable {
    package let id: UUID
    package let name: String
    package let endpoint: String
    package let arguments: [String]
    package var enabled = false
    var account: String { "mcp:" + id.uuidString }
    package var local: Bool { endpoint.hasPrefix("/") }
    package init(name: String, endpoint: String, arguments: [String] = []) throws {
        guard !name.isEmpty, name.utf8.count <= 64, name.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else {
            throw Issue("Use a short server name without spaces")
        }
        self.id = UUID(); self.name = name; self.endpoint = endpoint; self.arguments = arguments
        try validate()
    }
    func validate() throws {
        if local {
            guard !endpoint.contains("\0"), FileManager.default.isExecutableFile(atPath: endpoint),
                  (try? URL(filePath: endpoint).resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  !arguments.contains(where: { $0.contains("\0") }) else { throw Issue("Select an executable file") }
        } else {
            guard arguments.isEmpty, let url = URL(string: endpoint), let host = url.host, !host.isEmpty, url.user == nil, url.password == nil, url.fragment == nil,
                  url.query == nil, url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost", "[::1]"].contains(host)) else {
                throw Issue("Use HTTPS or loopback HTTP without credentials, query or fragment")
            }
        }
    }
}

@MainActor final class MCPClient {
    static let current = "2026-07-28"
    private static let info = ["name": "Skynoob", "version": "1"]
    private let server: MCPServer
    private let token: String?
    private var transport: (any MCPTransport)?
    private var version: String?
    private var sequence = 0
    private var busy = false
    private var disconnected = false
    private var schemas = [String: String]()
    init(_ server: MCPServer, token: String? = nil) { self.server = server; self.token = token }
    private func start() throws {
        try Task.checkCancellation()
        guard !disconnected else { throw Issue("Server disconnected") }
        try server.validate()
        if server.local { transport = try MCPStdio(path: server.endpoint, args: server.arguments) }
        else if let url = URL(string: server.endpoint) { transport = MCPHTTP(url: url, token: token) }
        else { throw Issue("Invalid MCP endpoint") }
    }
    func close() {
        disconnected = true
        transport?.close(); transport = nil; schemas.removeAll()
    }
    private func rpc(_ method: String, _ arguments: [String: Any] = [:], notify: Bool = false) async throws -> [String: Any] {
        try Task.checkCancellation()
        guard let transport, !disconnected else { throw Issue("Server disconnected") }
        sequence += 1
        var params = arguments
        if version == Self.current {
            params["_meta"] = ["io.modelcontextprotocol/protocolVersion": Self.current, "io.modelcontextprotocol/clientCapabilities": [String: String](),
                               "io.modelcontextprotocol/clientInfo": Self.info] as [String: Any]
        }
        var object: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        if !notify { object["id"] = sequence }
        let data = try JSONSerialization.data(withJSONObject: object)
        var request = MCPRequest(id: notify ? nil : sequence, method: method, name: params["name"] as? String, version: version, data: data)
        if method == "tools/call", version == Self.current, !server.local, let name = request.name, let schema = schemas[name],
           let args = arguments["arguments"] as? [String: Any], let json = try JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any] {
            request.headers = try MCPHeaders.extract(json, arguments: args)
        }
        let reply = try await transport.send(request)
        try Task.checkCancellation()
        guard !disconnected else { throw Issue("Server disconnected") }
        if notify { return [:] }
        guard let message = try JSONSerialization.jsonObject(with: reply) as? [String: Any], message["error"] == nil,
              let result = message["result"] as? [String: Any] else { throw Issue("MCP request failed; check server and tool arguments") }
        return result
    }
    private func connect() async throws {
        if transport != nil { return }
        try start()
        version = Self.current
        do {
            let result = try await rpc("server/discover")
            if let versions = result["supportedVersions"] as? [String], versions.contains(Self.current) { return }
        } catch { try Task.checkCancellation() }
        // Only discovery falls back. A call with a missing reply may already have changed something.
        transport?.close(); transport = nil; version = nil
        try start()
        let supported = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
        let result = try await rpc("initialize", ["protocolVersion": supported[0], "clientInfo": Self.info, "capabilities": [String: String]()])
        guard let negotiated = result["protocolVersion"] as? String, supported.contains(negotiated) else { throw Issue("Unsupported MCP protocol version") }
        version = negotiated
        _ = try await rpc("notifications/initialized", notify: true)
    }
    private func encode(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
        return transport?.redact(String(decoding: data, as: UTF8.self)) ?? ""
    }
    private func list(cursor: String?) async throws -> (String, String?) {
        let result = try await rpc("tools/list", cursor.map { ["cursor": $0] } ?? [:])
        guard let tools = result["tools"] as? [[String: Any]] else { throw MCPRequest.invalid }
        let next = result["nextCursor"] as? String
        var lines = [String]()
        if let next { lines.append("Next cursor: " + next.debugDescription) }
        if schemas.count >= 256 { schemas.removeAll() }
        for tool in tools {
            guard let name = tool["name"] as? String, let schema = tool["inputSchema"] as? [String: Any] else { throw MCPRequest.invalid }
            if version == Self.current, !server.local, (try? MCPHeaders.extract(schema, arguments: [:])) == nil { continue }
            schemas[name] = try encode(schema)
            let description = (tool["description"] as? String ?? "").clipped(320)
            lines.append(name.debugDescription + " " + description)
        }
        return (lines.isEmpty ? "No tools" : lines.joined(separator: "\n"), next)
    }
    func run(_ kind: ToolCall.Name, args: [String: Any]) async throws -> String {
        guard !busy else { throw Issue("Server busy") }
        busy = true
        defer { busy = false }
        do {
            try await connect()
            let output: String
            if kind == .tools { output = try await list(cursor: args["cursor"] as? String).0 }
            else {
                let name = try args.string("name")
                guard !name.isEmpty, name.utf8.count <= 256 else { throw Issue("Invalid tool name") }
                if kind == .schema || (version == Self.current && !server.local) {
                    var cursor: String?
                    for _ in 0..<32 where schemas[name] == nil {
                        cursor = try await list(cursor: cursor).1
                        if cursor == nil { break }
                    }
                    guard schemas[name] != nil else { throw Issue("Schema unavailable; page through tools first") }
                }
                if kind == .schema, let schema = schemas[name] { output = schema
                } else {
                    guard kind == .call, let arguments = args["arguments"] as? [String: Any] else { throw Issue("Use an arguments object") }
                    let result = try await rpc("tools/call", ["name": name, "arguments": arguments])
                    guard result["isError"] as? Bool != true else { throw Issue("MCP tool reported failure; check for partial effects") }
                    if let structured = result["structuredContent"] { output = try encode(structured) }
                    else if let content = result["content"] as? [[String: Any]] {
                        output = content.map { $0["text"] as? String ?? "[non-text result omitted]" }.joined(separator: "\n")
                    } else { throw MCPRequest.invalid }
                }
            }
            return (transport?.redact(output) ?? "").clipped(262_144)
        } catch {
            transport?.close(); transport = nil; schemas.removeAll()
            try Task.checkCancellation()
            throw (error as? Issue) ?? Issue("MCP connection failed. Check for partial effects before retrying.")
        }
    }
}

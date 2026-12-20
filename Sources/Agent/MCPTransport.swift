import Foundation
import Darwin

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct MCPRequest: Sendable {
    let id: Int?
    let method: String
    let name: String?
    let version: String?
    let data: Data
    var headers = [String: String]()
    static let limit = 1_048_576
    static var invalid: Issue { Issue("Invalid or incomplete MCP response") }
    func matches(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["jsonrpc"] as? String == "2.0",
              let number = obj["id"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
        return number.stringValue == id.map(String.init) && obj["method"] == nil
    }
}

@MainActor protocol MCPTransport: AnyObject {
    func send(_ request: MCPRequest) async throws -> Data
    func close()
    func redact(_ text: String) -> String
}

@MainActor final class MCPHTTP: MCPTransport {
    private let url: URL
    private let token: String?
    private var sessionID: String?
    private let session: URLSession
    init(url: URL, token: String?) {
        self.url = url; self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }
    func close() { session.invalidateAndCancel() }
    func redact(_ text: String) -> String {
        [token, sessionID].compactMap { $0 }.reduce(text) { $0.replacingOccurrences(of: $1, with: "[redacted]") }
    }
    func send(_ request: MCPRequest) async throws -> Data {
        var post = URLRequest(url: url)
        post.httpMethod = "POST"; post.httpBody = request.data
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let token { post.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let version = request.version { post.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
        if request.version == MCPClient.current {
            post.setValue(request.method, forHTTPHeaderField: "Mcp-Method")
            if let name = request.name { post.setValue(MCPHeaders.encode(name), forHTTPHeaderField: "Mcp-Name") }
            for (key, value) in request.headers { post.setValue(value, forHTTPHeaderField: key) }
        } else if let sessionID { post.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        let (data, id) = try await Self.receive(session, post: post, request: request)
        if request.method == "initialize", let id {
            guard id.utf8.count <= 1024, id.utf8.allSatisfy({ (33...126).contains($0) }) else { throw MCPRequest.invalid }
            sessionID = id
        }
        return data
    }
    @concurrent private static func receive(_ session: URLSession, post: URLRequest, request: MCPRequest) async throws -> (Data, String?) {
        let (bytes, response) = try await session.bytes(for: post)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { throw Issue("MCP request rejected") }
        if request.id == nil { return (Data(), nil) }
        let id = http.value(forHTTPHeaderField: "Mcp-Session-Id")
        let streaming = http.mimeType == "text/event-stream"
        guard streaming || http.mimeType == "application/json" else { throw MCPRequest.invalid }
        var buffer = Data(), event = Data(), count = 0
        for try await byte in bytes {
            count += 1
            guard count <= MCPRequest.limit else { throw Issue("MCP response exceeded 1 MiB") }
            if !streaming || byte != 10 { buffer.append(byte); continue }
            if buffer.last == 13 { buffer.removeLast() }
            if buffer.isEmpty {
                if !event.isEmpty, request.matches(event) { return (event, id) }
                event.removeAll()
            } else if buffer.starts(with: "data:".utf8) {
                if !event.isEmpty { event.append(10) }
                event.append(buffer.dropFirst(5))
            }
            buffer.removeAll(keepingCapacity: true)
        }
        let data = streaming ? event : buffer
        guard request.matches(data) else { throw MCPRequest.invalid }
        return (data, id)
    }
}

@MainActor final class MCPStdio: MCPTransport {
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()
    private var closed = false
    init(path: String, args: [String]) throws {
        process.executableURL = URL(filePath: path)
        process.arguments = args
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin", "HOME": NSHomeDirectory()]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        for fd in [input.fileHandleForWriting.fileDescriptor, output.fileHandleForReading.fileDescriptor] {
            guard fcntl(fd, F_SETFL, O_NONBLOCK) >= 0 else { throw Issue("Cannot open MCP pipe") }
        }
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) >= 0 else { throw Issue("Cannot configure MCP pipe") }
        do { try process.run() } catch { throw Issue("Cannot launch MCP executable") }
    }
    func close() {
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if process.isRunning { process.terminate() }
    }
    func redact(_ text: String) -> String { text }
    func send(_ request: MCPRequest) async throws -> Data {
        let deadline = ContinuousClock.now + .seconds(request.method == "server/discover" ? 3 : 30)
        let wire = request.data + [10]
        var offset = 0, received = 0
        var chunk = [UInt8](repeating: 0, count: 16384)
        while !closed && ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if offset < wire.count {
                let count = wire.withUnsafeBytes { raw -> Int in
                    guard let start = raw.baseAddress else { return -1 }
                    return Darwin.write(input.fileHandleForWriting.fileDescriptor, start.advanced(by: offset), wire.count - offset)
                }
                if count > 0 { offset += count }
                else if errno != EAGAIN && errno != EINTR { throw Issue("MCP pipe closed") }
                if offset == wire.count && request.id == nil { return Data() }
            }
            let count = Darwin.read(output.fileHandleForReading.fileDescriptor, &chunk, chunk.count)
            if count > 0 {
                received += count
                guard received <= MCPRequest.limit else { throw Issue("MCP response exceeded 1 MiB") }
                buffer.append(contentsOf: chunk.prefix(count))
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end]); buffer.removeSubrange(...end)
                    if request.matches(line) { return line }
                }
            } else if count == 0 || (errno != EAGAIN && errno != EINTR) { throw Issue("MCP server exited") }
            else { try await Task.sleep(for: .milliseconds(8)) }
        }
        throw Issue("MCP disconnected or timed out")
    }
}

struct MCPHeaders {
    static func encode(_ value: String) -> String {
        if value.utf8.allSatisfy({ (32...126).contains($0) }), value.first != " ", value.last != " ",
           !(value.hasPrefix("=?base64?") && value.hasSuffix("?=")) { return value }
        return "=?base64?" + Data(value.utf8).base64EncodedString() + "?="
    }
    static func extract(_ schema: [String: Any], arguments: [String: Any]) throws -> [String: String] {
        var names = Set<String>(), headers = [String: String]()
        func visit(_ node: Any, _ path: [String]?) throws {
            if let list = node as? [Any] { for item in list { try visit(item, nil) } }
            guard let object = node as? [String: Any] else { return }
            if let annotation = object["x-mcp-header"] {
                guard let path, !path.isEmpty, let name = annotation as? String, !name.isEmpty, name.utf8.count <= 128,
                      name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || "!#$%&'*+-.^_`|~".utf8.contains($0) }),
                      names.insert(name.lowercased()).inserted, let type = object["type"] as? String, ["boolean", "integer", "string"].contains(type) else {
                    throw MCPRequest.invalid
                }
                let value = path.reduce(arguments as Any?) { ($0 as? [String: Any])?[$1] }
                if let value, !(value is NSNull) {
                    let raw: String
                    if let string = value as? String, type == "string" { raw = string }
                    else if let number = value as? NSNumber, type == "boolean", CFGetTypeID(number) == CFBooleanGetTypeID() { raw = number.boolValue ? "true" : "false" }
                    else if let number = value as? NSNumber, type == "integer", CFGetTypeID(number) != CFBooleanGetTypeID(),
                            abs(number.doubleValue) < 9_007_199_254_740_992, let integer = Int(exactly: number.doubleValue) { raw = String(integer) }
                    else { throw Issue("Invalid MCP header parameter") }
                    headers["Mcp-Param-" + name] = encode(raw)
                }
            }
            for (key, child) in object {
                if key == "properties", let path, let properties = child as? [String: Any] {
                    for (name, property) in properties { try visit(property, path + [name]) }
                } else { try visit(child, nil) }
            }
        }
        try visit(schema, [])
        return headers
    }
}

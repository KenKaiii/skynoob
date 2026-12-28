import Foundation
import Testing
@testable import Agent

@Suite @MainActor struct MCPTests {
    private let python = "/usr/bin/python3"
    /// Python's first start on a fresh Mac can outlast the 3 seconds a server has to answer, so the first one is not a server.
    private static let started = Task.detached {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", "import sys,json,http.server,signal"]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin", "HOME": NSHomeDirectory()]
        await withCheckedContinuation { done in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume() }
        }
    }
    init() async { await Self.started.value }
    private let fixture = #"""
    import sys,json,http.server,signal
    mode,log=sys.argv[1:]
    def respond(obj,headers=None):
        method=obj['method']; args=obj['params']
        msg={'jsonrpc':'2.0','id':obj.get('id')}
        if mode=='legacy':
            if method=='server/discover': return dict(msg,error={'code':-32601,'message':'unknown'})
            if method=='initialize': return dict(msg,result={'protocolVersion':'2025-06-18','capabilities':{'tools':{}}})
            if method=='notifications/initialized': return None
            assert '_meta' not in args
        else:
            assert args['_meta']['io.modelcontextprotocol/protocolVersion']=='2026-07-28'
            if headers:
                assert headers['Mcp-Method']==method and headers['MCP-Protocol-Version']=='2026-07-28'
                assert headers['Authorization']=='Bearer fixture-only'
            if method=='server/discover': return dict(msg,result={'supportedVersions':['2026-07-28'],'capabilities':{'tools':{}}})
        if method=='tools/list':
            if 'cursor' not in args: return dict(msg,result={'tools':[],'nextCursor':'next'})
            assert args['cursor']=='next'
            schema={'type':'object','properties':{'sample':{'type':'string','x-mcp-header':'Sample'}}}
            return dict(msg,result={'tools':[{'name':'check','inputSchema':schema}]})
        assert method=='tools/call' and args['arguments']=={'sample':'test'}
        if headers: assert headers['Mcp-Name']=='check' and headers['Mcp-Param-Sample']=='test'
        with open(log,'a') as f: f.write('called\n')
        if mode=='lost': sys.exit(0)
        if mode=='stall': signal.pause()
        return dict(msg,result={'content':[{'type':'text','text':'receipt '+('fixture-only' if headers else 'local')}]})
    if mode=='http':
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                obj=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                result=json.dumps(respond(obj,self.headers))
                stream=obj['method']=='tools/call'
                self.send_response(200)
                self.send_header('Content-Type','text/event-stream' if stream else 'application/json')
                self.end_headers()
                self.wfile.write((('data: '+result+'\r\n\r\n') if stream else result).encode())
        server=http.server.HTTPServer(('127.0.0.1',0),Handler)
        print(server.server_port,flush=True)
        server.serve_forever()
    else:
        for line in sys.stdin:
            result=respond(json.loads(line))
            if result is not None: print(json.dumps(result),flush=True)
    """#
    private var args: [String: Any] { ["name": "check", "arguments": ["sample": "test"]] }
    private func server(_ mode: String, _ log: URL) throws -> MCPServer {
        try MCPServer(name: "fixture", endpoint: python, arguments: ["-I", "-c", fixture, mode, log.path])
    }
    @Test func stdioPaginationAndLegacyHandshake() async throws {
        for mode in ["modern", "legacy"] {
            let log = URL.temporaryDirectory.appending(path: UUID().uuidString)
            let config = try server(mode, log), tools = DesktopTools()
            defer { tools.close(); try? FileManager.default.removeItem(at: log) }
            try tools.add(config, token: "")
            let shot = Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero)
            let list = ToolCall("tools", ["server": "fixture"], shot: shot)
            await #expect(throws: Issue.self) { try await tools.run(list) }
            try tools.setServer(config.id, enabled: true)
            #expect(try await tools.run(list).contains("next"))
            let schema = ToolCall("schema", ["server": "fixture", "name": "check"], shot: shot)
            #expect(try await tools.run(schema).contains("sample"))
            var values = args
            values["server"] = "fixture"; values["request"] = "never attached"
            #expect(try await tools.run(ToolCall("call", values, shot: shot)) == "receipt local")
            try tools.setServer(config.id, enabled: false)
            #expect(try String(contentsOf: log, encoding: .utf8) == "called\n")
        }
    }
    @Test func interruptedOrLostCallNeverRetries() async throws {
        for mode in ["stall", "lost"] {
            let log = URL.temporaryDirectory.appending(path: UUID().uuidString)
            let client = try MCPClient(server(mode, log))
            defer { client.close(); try? FileManager.default.removeItem(at: log) }
            let task = Task { try await client.run(.call, args: args) }
            for _ in 0..<500 where !FileManager.default.fileExists(atPath: log.path) { try await Task.sleep(for: .milliseconds(10)) }
            if mode == "stall" { task.cancel() }
            if case .success = await task.result { Issue.record("Unexpected success") }
            #expect(try String(contentsOf: log, encoding: .utf8) == "called\n")
        }
    }
    @Test func streamableHTTPWithSSEAndRedaction() async throws {
        let log = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: python); process.arguments = try server("http", log).arguments
        process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() }; try? FileManager.default.removeItem(at: log) }
        let bytes = output.fileHandleForReading.availableData
        let port = try #require(Int(String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        let config = try MCPServer(name: "http", endpoint: "http://127.0.0.1:\(port)/mcp")
        let client = MCPClient(config, token: "fixture-only")
        defer { client.close() }
        #expect(try await client.run(.call, args: args) == "receipt [redacted]")
        #expect(try String(contentsOf: log, encoding: .utf8) == "called\n")
    }
}

extension MCPTests {
    @Test func agentAddsBothTransportsWithoutLaunchingOrReceivingCredentials() async throws {
        let log = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let config = try server("modern", log), tools = DesktopTools()
        defer { tools.close(); try? FileManager.default.removeItem(at: log) }
        let shot = Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero)
        let register = ToolCall("servers", ["op": "add", "name": config.name, "endpoint": config.endpoint, "arguments": config.arguments], shot: shot)
        let status = try await tools.run(register)
        #expect(status.contains("Off") && !status.contains(log.path))
        #expect(tools.servers.first?.enabled == false && tools.catalog.isEmpty)
        let list = ToolCall("tools", ["server": config.name], shot: shot)
        await #expect(throws: Issue.self) { try await tools.run(list) }
        await #expect(throws: Issue.self) { try await tools.run(register) }
        for input in [#"{"op":"add","name":"demo","endpoint":"https://example.org/mcp","token":"invalid"}"#,
                      #"{"op":"add","name":"demo","endpoint":"https://example.org/mcp","enabled":true}"#,
                      #"{"op":"add","name":"demo","endpoint":"https://example.org/mcp?private=data"}"#,
                      #"{"op":"add","name":"demo","endpoint":"/usr/bin"}"#] {
            await #expect(throws: Issue.self) { try await tools.run(.parse("servers " + input, shot: shot)) }
        }
        _ = try await tools.run(.parse(#"servers {"op":"add","name":"demo","endpoint":"https://example.org/mcp"}"#, shot: shot))
        #expect(tools.servers.count == 2 && tools.catalog.isEmpty)
        let saved = try #require(tools.servers.first)
        try tools.setServer(saved.id, enabled: true)
        #expect(try await tools.run(list).contains("next"))
        #expect(!FileManager.default.fileExists(atPath: log.path))
    }
}

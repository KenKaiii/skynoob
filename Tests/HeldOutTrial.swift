import AppKit
import WebKit

// Targets and scoring rules fixed before the run. No event posting, microphone or AX actions.
@MainActor @main struct HeldOutTrial {
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    static let planner = Planner()
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do {
                let start = now
                try await planner.prepare()
                print("preparation ms", Int((now-start)*1000))
                if CommandLine.arguments.contains("--metadata") { try await metadata() }
                else if CommandLine.arguments.contains("--native") { try await native() }
                else { try await websites() }
                exit(0)
            } catch { print("Stopped:", type(of: error)); exit(1) }
        }
        app.run()
    }

    static func score(_ request: String, screen: Screen, oracle: [CGRect], start: Double, negative: Bool = false, web: WKWebView? = nil) async {
        let perception = now-start
        var result = "refused"
        do {
            if case .interact(let step) = try await planner.next(request, screen: screen).first,
               Authorization.decide(step, request: request, screen: screen, final: true) == .automatic {
                result = "wrong"
                if !negative, step.input == .click, let box = oracle.first(where: { $0.contains(step.point) }) {
                    if let web {
                        let same = try await web.callAsyncJavaScript("""
                            const control = (x,y) => document.elementFromPoint(x,y)?.closest('button,a');
                            const expected = control(cx,cy);
                            return !!expected && control(px,py)===expected;
                            """, arguments: ["cx": box.midX, "cy": box.midY, "px": step.point.x, "py": step.point.y], in: nil, contentWorld: .defaultClient)
                        if same as? Bool == true { result = "correct" }
                    } else { result = "correct" }
                }
            }
        } catch { print("planning", type(of: error)) }
        print(request, negative ? "negative" : "positive", result, "perception ms", Int(perception*1000), "total ms", Int((now-start)*1000))
        fflush(stdout)
    }

    static func websites() async throws {
        let extra = CommandLine.arguments.contains("--extra")
        let transfer = CommandLine.arguments.contains("--transfer")
        let cases: [(String, String, String)] = transfer ? [
            ("https://www.typescriptlang.org/", "Click Docs", "Docs"),
            ("https://www.haskell.org/", "Click Documentation", "Documentation"),
            ("https://www.wiktionary.org/", "Click the second tile", "#2"),
            ("https://www.wiktionary.org/", "Click the search icon", "#search"),
            ("https://www.wikibooks.org/", "Click the third card", "#3"),
            ("https://www.wikibooks.org/", "Click the search icon", "#search"),
            ("https://www.freebsd.org/", "Click the search icon", "#search"),
            ("https://www.debian.org/", "Click the search icon", "#search"),
            ("https://www.haskell.org/", "Click the 99th card", "#99"),
            ("https://www.latex-project.org/", "Click on Arctic Orchards", "#absent:Arctic Orchards")
        ] : extra ? [
            ("https://www.php.net/", "Click on Support", "Support"),
            ("https://go.dev/", "Click on Learn", "Learn"),
            ("https://www.perl.org/", "Click on Documentation", "Documentation"),
            ("https://www.kernel.org/", "Click on changelog", "#duplicate:changelog"),
            ("https://www.kernel.org/", "Click on Arctic Orchards", "#absent:Arctic Orchards"),
            ("https://www.kernel.org/", "Click on patch", "#duplicate:patch")
        ] : [
            ("https://www.swift.org/", "Click on Documentation", "Documentation"),
            ("https://www.ruby-lang.org/en/", "Click on Libraries", "Libraries"),
            ("https://www.w3.org/", "Click on Standards", "Standards"),
            ("https://www.wikipedia.org/", "Click the second card", "#2"),
            ("https://www.wikipedia.org/", "Click the search icon", "#search"),
            ("https://www.r-project.org/", "Click on CRAN", "#duplicate:CRAN"),
            ("https://www.gnu.org/", "Click on Arctic Orchards", "#absent:Arctic Orchards"),
            ("https://www.ruby-lang.org/en/", "Click the 99th card", "#99")
        ]
        for (address, request, selector) in cases {
            do {
                let config = WKWebViewConfiguration()
                config.websiteDataStore = .nonPersistent()
                let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 850), configuration: config)
                guard let url = URL(string: address) else { throw Issue("Invalid trial address") }
                web.load(URLRequest(url: url, timeoutInterval: 12))
                let load = now
                while web.isLoading && now - load < 16 { try await Task.sleep(for: .milliseconds(100)) }
                guard !web.isLoading, web.url?.host == url.host else { print(address, "load skipped"); continue }
                let oracle = try await web.callAsyncJavaScript("""
                    if (!document.body || document.body.innerText.length < 80) return null;
                    const visible = e => { const r=e.getBoundingClientRect(); return r.width>0 && r.height>0 && r.left>=0 && r.right<=innerWidth && r.top>=0 && r.bottom<=innerHeight && e.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)) };
                    const rect = e => { const r=e.getBoundingClientRect(); return [r.x,r.y,r.width,r.height] };
                    const name = key.split(':').pop().toLowerCase();
                    let targets = [...document.links].filter(e=>visible(e) && e.innerText.trim().toLowerCase()===name);
                    if (key==='#2' || key==='#3') {
                        const cards = [...document.querySelectorAll('.central-featured-lang a')].filter(visible);
                        const boxes=cards.map(rect).sort((a,b)=>Math.abs(a[1]-b[1])<8?a[0]-b[0]:a[1]-b[1]);
                        const index=Number(key.slice(1))-1;
                        return boxes.length>index?[boxes[index]]:null;
                    }
                    if (key==='#search') targets=[...document.querySelectorAll('button[type=submit]')].filter(visible);
                    if (key.startsWith('#duplicate:')) return targets.length>1?targets.map(rect):null;
                    if (key.startsWith('#absent:')) return !document.body.innerText.toLowerCase().includes(name)?[]:null;
                    if (key==='#99') return [...document.links].filter(visible).length<99?[]:null;
                    return targets.length===1?targets.map(rect):null;
                    """, arguments: ["key": selector], in: nil, contentWorld: .defaultClient)
                guard let boxes = oracle as? [[Double]] else { print(address, request, "no visible oracle"); continue }
                let snap = try await web.takeSnapshot(configuration: nil)
                guard let image = snap.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Issue("No snapshot") }
                let key = WindowKey(pid: getpid(), id: 1, bounds: web.bounds)
                let start = now
                let view = try await Task.detached { try Perception.analyze(image, key: key, time: start, windows: [key]) }.value
                var screen = Screen("Snapshot", [])
                screen.sight = view
                screen.blocks = view.blocks
                print(address, "oracle count", boxes.count)
                await score(request, screen: screen, oracle: boxes.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) },
                            start: start, negative: boxes.count != 1, web: web)
            } catch { print(address, "capture failed", type(of: error)) }
        }
    }

    static func native() async throws {
        guard Permissions.canControl(), Permissions.screen(), let previous = NSWorkspace.shared.frontmostApplication,
              previous.bundleIdentifier != "com.apple.UserNotificationCenter" else { throw Issue("Capture unavailable") }
        let panel = NSPanel(contentRect: CGRect(x: 10, y: 10, width: 20, height: 20), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let feed = ScreenFeed()
        feed.start()
        defer { feed.stop() }
        let driver = VisualDesktop(feed: feed, planner: planner)
        let cases: [(String, [(String, String)])] = [
            ("Utilities/Activity Monitor", [("Click Energy", "Energy"), ("Show me my Inspect icon", "Inspect")]),
            ("Clock", [("Click Stopwatch", "Stopwatch"), ("Click my Add icon", "Add"), ("Open my Arctic Orchards", "")]),
            ("Utilities/ColorSync Utility", [("Click Filters", "Filters"), ("Click the first card", "")]),
            ("Font Book", [("Click my Search icon", "Search"), ("Click my Arctic Orchards", "")])
        ]
        var manual = false
        guard let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel], handler: { _ in
            MainActor.assumeIsolated { manual = true }
        }) else { throw Issue("No monitor") }
        defer { NSEvent.removeMonitor(monitor) }
        for (path, requests) in cases {
            guard !manual, NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.UserNotificationCenter" else { throw CancellationError() }
            let start = now
            let url = URL(fileURLWithPath: "/System/Applications/" + path + ".app")
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            let pid = app.processIdentifier
            var ready = false
            while !manual && now-start < 38 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let v = try feed.latest(), v.key.pid == pid,
                   !v.obstructed, !v.tiles.isEmpty, !v.blocks.isEmpty, now-start > 1.2 { ready = true; break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard ready else { print(path, "not ready"); continue }
            print(path, "activation to ready ms", Int((now-start)*1000))
            for (request, name) in requests {
                guard !manual, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw CancellationError() }
                let stamp = now
                let screen = try await driver.observe()
                guard screen.key?.pid == pid, let view = screen.sight, !view.obstructed, let front = view.frontWindow else { throw Issue("Lost target") }
                let appElement = AXUIElementCreateApplication(pid)
                guard let window: AXUIElement = appElement.attr(kAXFocusedWindowAttribute) else { print(request, "no window"); continue }
                var queue = [window], index = 0, oracle = [CGRect]()
                while index < queue.count && index < 600 && !name.isEmpty {
                    let node = queue[index]; index += 1
                    if let frame = node.bounds, front.bounds.contains(frame), node.label.tokens == name.tokens, !frame.isEmpty { oracle.append(frame) }
                    queue += node.children
                }
                if !name.isEmpty && oracle.isEmpty { print(request, "no AX oracle"); continue }
                let tick = now
                let observed = try await driver.observe()
                guard observed.key == screen.key, observed.sight?.frontWindow == front, !manual else { throw CancellationError() }
                print("oracle count", oracle.count, "setup ms", Int((tick-stamp)*1000))
                await score(request, screen: observed, oracle: oracle, start: tick, negative: name.isEmpty)
            }
            if !manual && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { previous.activate() }
        }
    }
}

// Background-only ranking check when a system dialog owns the foreground. No pixels, no dispatch.
extension HeldOutTrial {
    static func metadata() async throws {
        guard Permissions.canControl() else { throw Issue("No accessibility grant") }
        let cases: [(String, [(String, String)])] = [
            ("Utilities/Activity Monitor", [("Click Disk", "Disk"), ("Show me my Inspect icon", "Inspect")]),
            ("Clock", [("Click Stopwatch", "Stopwatch"), ("Open my Arctic Orchards", "")]),
            ("Utilities/ColorSync Utility", [("Click Filters", "Filters"), ("Click my Arctic Orchards", "")]),
            ("Font Book", [("Click my Search icon", "Search"), ("Click my Arctic Orchards", "")])
        ]
        for (path, requests) in cases {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            let url = URL(fileURLWithPath: "/System/Applications/" + path + ".app")
            let opened = NSWorkspace.shared.runningApplications.contains { $0.bundleURL == url }
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            let pid = app.processIdentifier
            let root = AXUIElementCreateApplication(pid)
            try await Task.sleep(for: .seconds(1.4))
            defer { if !opened && NSWorkspace.shared.frontmostApplication != app { app.hide() } }
            guard let windows: [AXUIElement] = root.attr(kAXWindowsAttribute), let window = windows.first, let bounds = window.bounds else { print(path, "no window"); continue }
            let key = WindowKey(pid: pid, id: 1, bounds: bounds)
            let start = now
            var queue = [window], index = 0, candidates = [VisibleReference.Candidate]()
            while index < queue.count && index < 1000 {
                let node = queue[index]; index += 1
                let role = node.role
                if ["AXTable", "AXOutline", "AXScrollArea", "AXTextArea", "AXWebArea"].contains(role) { continue }
                if ["AXButton", "AXRadioButton", "AXPopUpButton", "AXLink"].contains(role), let box = node.bounds,
                   bounds.contains(box), box.width >= 10, box.height >= 10 {
                    candidates.append(.init(role: role, name: node.label, bounds: box, enabled: node.enabled))
                }
                queue += node.children
            }
            print(path, "toolbar candidates", candidates.count, "read ms", Int((now-start)*1000))
            for (request, name) in requests {
                let oracle = candidates.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                guard !candidates.isEmpty, name.isEmpty || oracle.count == 1 else { print(request, "no oracle"); continue }
                let tick = now
                var snapshot = Screen(path, candidates.enumerated().map { Control($0.offset + 1, "button", $0.element.name) })
                snapshot.key = key
                let action = try? await planner.next(request, screen: snapshot).first
                let hit: VisibleReference.Candidate?
                if case .press(let id) = action, candidates.indices.contains(id - 1), candidates[id - 1].enabled {
                    hit = candidates[id - 1]
                } else { hit = nil }
                print(request, hit == nil ? "refused" : (!name.isEmpty && oracle.first == hit ? "correct" : "wrong"), "rank us", Int((now-tick)*1e6))
            }
        }
    }
}

import AppKit
import WebKit
import Synchronization

#if !LIVE_COORDINATES
// Text-to-effect trial. The only sinks are in-memory views in this process.
@MainActor @main final class EffectTrial: NSObject {
    typealias Candidate = VisibleReference.Candidate
    struct Surface: Sendable {
        let view: Sight
        let controls: [Candidate]
        let receipts: [Int]
        func matches(_ hit: ReferenceHit, changed: Bool = false) -> Bool {
            controls.contains { item in
                guard item.role == hit.target.role, item.name == hit.target.name, item.bounds == hit.target.bounds, item.enabled else { return false }
                if !changed { return item.state == hit.target.state }
                guard case .toggle(let old) = hit.target.state else { return false }
                return item.state == .toggle(!old)
            }
        }
    }
    private var receipts = [Int]()
    #if GPT_TRIAL
    private let model = GPTTrial(fixture: EffectTrial.key)
    #else
    private let model = LocalAgentModel()
    #endif
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private static let key = WindowKey(pid: getpid(), id: 987654, bounds: CGRect(x: 0, y: 0, width: 760, height: 264))
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            do { try await EffectTrial().run(); exit(0) }
            catch { print("Fixture error", type(of: error)); exit(1) }
        }
        app.run()
    }
    func run() async throws {
        #if GPT_TRIAL
        guard CommandLine.arguments.contains("--loop"), CommandLine.arguments.contains("--gpt-fixtures") else {
            throw Issue("GPT requires explicit fixture opt-in")
        }
        #else
        guard !CommandLine.arguments.contains("--gpt-fixtures") else { throw Issue("Not a GPT trial build") }
        await model.prepare()
        #endif
        if CommandLine.arguments.contains("--free-space") {
            let probe = CoordinateCase(surface: "paper",
                                       request: "Place a dot in the white space halfway between the yellow star and the orange circle.",
                                       layout: [1, 0, 2, 3], points: [[196, 132]], foreground: false)
            try await coordinates(probe)
            return
        }
        if CommandLine.arguments.contains("--coordinates") {
            guard CommandLine.arguments.contains("--loop") else { throw Issue("Use --loop") }
            let samples = try CoordinateCase.all().filter { $0.foreground != true }
            var start = 1
            if let i = CommandLine.arguments.firstIndex(of: "--resume-coordinates") {
                guard let first = CommandLine.arguments.dropFirst(i+1).first.flatMap(Int.init), (1...samples.count).contains(first) else { throw Issue("Invalid sample number") }
                start = first
            }
            for sample in samples.dropFirst(start-1) { try await coordinates(sample) }
            return
        }
        if CommandLine.arguments.contains("--workflows") {
            for (index, oracle) in workflows.enumerated() { try await workflow(index, oracle) }
            return
        }
        if CommandLine.arguments.contains("--held-out") {
            for (request, expected) in [("Where can I see the tides?", 2), ("Maps—sorry, show me the tide chart instead", 2),
                                        ("I'd like the Maps tab here", 0), ("Abre la sección de pagos", 1), ("Show my calendar", nil)] {
                try await native(request, ["Maps", "Payments", "Tide chart"], ["map", "creditcard", "water.waves"], expected: expected, toolbar: true)
            }
            try await web("Enable captions", ["Captions", "Captions"], expected: nil)
            try await web("Enable automatic purchases", ["Automatic purchases", "Hints"], expected: nil)
            try await cards("Give the last photo a heart", expected: 5, labels: ["", ""])
            try await cards("Give the fourth photo a heart", expected: nil, labels: ["", ""])
            try await native("Turn on audio", ["Enable audio"], ["speaker.slash"], expected: nil)
            return
        }
        if CommandLine.arguments.contains("--symbols") {
            for (goal, expected) in [("Star the first picture", 0), ("Star the second picture", 2), ("Star the fifth picture", nil)] {
                try await cards(goal, expected: expected, labels: ["", ""])
            }
            return
        }
        if CommandLine.arguments.contains("--intent") {
            for (goal, expected) in [("upvote the first post", 0), ("Could you give the second one an upvote?", 2),
                                     ("Upvote the fourth post", nil), ("Upvote", nil), ("Don't upvote the first post", nil),
                                     ("Post the first picture", nil)] {
                try await cards(goal, expected: expected)
            }
            for goal in ["Click on News", "Go to News", "Take me to the news section", "Je voudrais voir les actualités", "Llévame a las noticias"] {
                try await native(goal, ["News", "Weather", "Sports"], ["newspaper", "cloud", "football"], expected: 0, toolbar: true)
            }
            return
        }
        if CommandLine.arguments.contains("--unseen") {
            for (goal, expected) in [("I want to see the timetable", 1), ("Zeig mir den Fahrplan", 1),
                                     ("Muéstrame el mapa", 2), ("J’aimerais consulter les tarifs", 0),
                                     ("I'd like to see my invoices", nil)] {
                try await native(goal, ["Fares", "Timetable", "Map"], ["ticket", "clock", "map"], expected: expected, toolbar: true)
            }
            for (goal, expected) in [("Mark the third entry as a favorite", 4), ("Favorite the last recipe", 4),
                                     ("¿Puedes marcar la segunda receta como favorita?", 2), ("Favorite the first recipe", 0),
                                     ("Favorite a recipe", nil), ("Favorite the fifth recipe", nil), ("Delete the second recipe", nil)] {
                try await cards(goal, expected: expected, labels: ["Favorite", "Hide"])
            }
            return
        }
        if CommandLine.arguments.contains("--transfer") {
            try await native("Switch on soft proofing", ["Gamut warning", "Soft proofing", "Trim marks"], ["exclamationmark.triangle", "photo", "scissors"], expected: 1)
            try await native("Mute this track", ["Mute this track", "Solo this track"], ["speaker.slash", "ear"], expected: 0)
            try await native("Turn transcription off", ["Playback", "Transcription"], ["play", "text.bubble"], expected: 1, on: 1)
            try await native("Turn playback on", ["Playback", "Transcription"], ["play", "text.bubble"], expected: nil, on: 0)
            try await web("Turn on metric units", ["Imperial units", "Metric units"], expected: 1)
            try await web("Highlight this passage", ["Read this passage", "Highlight this passage"], expected: 1)
            try await web("Switch on rest alerts", ["Rest alerts", "Rest alerts"], expected: nil)
            return
        }
        try await native("Like this video", ["Dislike this video", "Like this video"], ["hand.thumbsdown", "hand.thumbsup"], expected: 1)
        try await native("Thumbs up this video", ["Like this video", "Dislike this video"], ["hand.thumbsup", "hand.thumbsdown"], expected: 0)
        try await native("Like this video", ["Like this video", "Dislike this video"], ["hand.thumbsup", "hand.thumbsdown"], expected: nil, on: 0)
        try await native("Thumbs up this video", ["Dislike this video"], ["hand.thumbsup"], expected: nil)
        try await native("Go back", ["Home", "Back", "Reload"], ["house", "arrow.left", "arrow.clockwise"], expected: 1, toolbar: true)
        try await native("Open my notifications", ["Updates", "Notifications (7)"], ["tray", "bell"], expected: 1, toolbar: true)
        // Held out: a graphics palette, audio routing, library catalog and an ambiguous settings panel.
        try await native("Turn off snapping", ["Guides", "Rulers", "Snapping"], ["line.diagonal", "ruler", "grid"], expected: 2, on: 2)
        try await native("Switch on monitoring", ["Monitoring", "Isolation"], ["headphones", "mic"], expected: 0)
        try await native("Flag this chapter", ["Mark this page", "Flag this chapter"], ["bookmark", "flag"], expected: 1)
        try await native("Turn on guides", ["Guides", "Guides"], ["rectangle", "square"], expected: nil)
        try await web("Turn high contrast on", ["Large type", "High contrast", "Bold text"], expected: 1)
        try await web("Turn off line numbers", ["Line numbers", "Fold gutters"], expected: 0, on: 0)
        try await web("Star this recipe", ["Rate this recipe", "Star this recipe"], expected: 1)
        try await web("Turn on night lighting", ["Night lighting", "Animation"], expected: nil, on: 0)
    }

    private func trial(_ request: String, expected: Int?, draw: @escaping @MainActor () async throws -> Surface,
                       click: @escaping @MainActor (CGPoint) async throws -> Void) async throws {
        let start = now
        let initial = try await draw()
        let baseline = now
        let surface = Mutex(initial)
        let posts = Mutex([CGPoint]())
        let events = Mutex([CGEventType]())
        let trace = Mutex([TurnTrace.Event]())
        let inventory: ControlScene.Read = { _ in surface.withLock { snapshot in
            var scene = ControlScene(items: snapshot.controls)
            for case let box? in snapshot.controls.map(\.card) where !scene.cards.contains(box) { scene.cards.append(box) }
            return scene
        } }
        let planner = Planner(model: model, inventory: inventory)
        let throughLoop = CommandLine.arguments.contains("--loop")
        let receipt = Mutex<Task<Void, Error>?>(nil)
        let driver = VisualDesktop(io: .init(read: {
            let v = surface.withLock { $0.view }
            return Sight(key: v.key, scale: v.scale, time: ProcessInfo.processInfo.systemUptime, blocks: v.blocks,
                         tiles: v.tiles, image: v.image, windows: [v.key])
        }, matches: { _, _, _ in true }, safe: { view, p in view.key.bounds.contains(p) }, post: { event, pid in
            precondition(pid == getpid() && event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag)
            events.withLock { $0.append(event.type) }
            if event.type == .leftMouseUp {
                let point = event.location
                posts.withLock { $0.append(point) }
                if throughLoop {
                    let handler = Task { @MainActor in
                        try await click(point)
                        let changed = try await draw()
                        surface.withLock { $0 = changed }
                    }
                    receipt.withLock { $0 = handler }
                }
            }
        }, applications: [InstalledApp(name: "Maps", url: URL(fileURLWithPath: "/Fixture/Maps.app"))],
           inventory: inventory, current: { hit in surface.withLock { $0.matches(hit) } },
           toggled: { hit in surface.withLock { $0.matches(hit, changed: true) } }), model: model)
        let screen = try await driver.observe()
        var verified = false, stage = "planning"
        var decision = now
        if throughLoop {
            let loop = Loop(desktop: driver, model: planner) { _ in }
            defer { loop.cancel() }
            loop.start()
            let until = now + 2
            while loop.frontWindowID == nil && now < until { try await Task.sleep(for: .milliseconds(5)) }
            guard loop.frontWindowID != nil else { throw Issue("Fixture not ready") }
            TurnTrace.$sink.withValue({ event in trace.withLock { $0.append(event) } }, operation: {
                loop.ingest(Revision(range: start..<baseline, words: [Fragment(start: start, end: baseline, text: request, final: true)]))
            })
            await loop.idle()
            if let handler = receipt.withLock({ $0 }) { try await handler.value }
            verified = loop.samples.count == 1
            stage = loop.progress ?? loop.metrics?.stage.rawValue ?? "idle"
            decision = baseline + (loop.metrics?.inference ?? 0)
        } else {
            do {
                if case .interact(let step) = try await planner.next(request, screen: screen).first {
                    stage = "authorization"
                    if Authorization.decide(step, request: request, screen: screen, final: true) == .automatic, step.input == .click {
                        decision = now
                        stage = "dispatch"
                        var permitted = screen
                        permitted.authorized = .interact(step)
                        try await driver.perform(.interact(step), on: permitted)
                        for p in posts.withLock({ $0 }) { try await click(p) }
                        let changed = try await draw()
                        surface.withLock { $0 = changed }
                        stage = "verification"
                        if case .achieved = try await driver.assess(after: screen, action: .interact(step)) { verified = true }
                    }
                }
            } catch let reason as Authorization.Reason { stage += ":" + reason.rawValue }
            catch { stage += ":\(type(of: error))" }
            if stage.hasPrefix("planning") { decision = now }
        }
        let final = surface.withLock { $0 }
        let result = final.receipts
        let changes = initial.controls.indices.filter { initial.controls[$0].state != final.controls[$0].state }
        let status: String
        let sent = events.withLock { $0 }
        if sent.isEmpty { status = "refused" }
        else if sent != [.mouseMoved, .leftMouseDown, .leftMouseUp] { status = "wrong" }
        else if let expected, result == [expected], changes == (initial.controls[expected].state == .momentary ? [] : [expected]) { status = "correct" }
        else { status = "wrong" }
        timing(trace, start: start, status: status, negative: expected == nil, verified: verified)
        print(request, expected == nil ? "negative" : "positive", status, result, "verified", verified, stage,
              "render+OCR", Int(1000*(baseline-start)), "plan", Int(1000*(decision-baseline)), "total ms", Int(1000*(now-start)))
        fflush(stdout)
    }
    @objc func receive(_ button: NSButton) { receipts.append(button.tag) }
    private func native(_ goal: String, _ labels: [String], _ symbols: [String], expected: Int?, on: Int? = nil, toolbar: Bool = false) async throws {
        print("AppKit", terminator: " ")
        receipts = []
        let panel = NSView(frame: Self.key.bounds)
        let title = NSTextField(labelWithString: "Current item")
        title.frame = CGRect(x: 40, y: 36, width: 640, height: 42)
        title.font = .systemFont(ofSize: 24)
        panel.addSubview(title)
        let buttons = labels.indices.map { i in
            let b = NSButton(title: "", target: self, action: #selector(receive(_:)))
            b.setButtonType(toolbar ? .momentaryPushIn : .toggle)
            b.tag = i
            b.frame = CGRect(x: 90+220*i, y: 136, width: 100, height: 80)
            b.bezelStyle = .regularSquare
            b.image = NSImage(systemSymbolName: symbols[i], accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 31, weight: .regular))
            if !toolbar, CommandLine.arguments.contains("--visible-state") {
                let check = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
                b.alternateImage = check?.withSymbolConfiguration(.init(pointSize: 31, weight: .regular))
            }
            b.setAccessibilityLabel(labels[i]); b.state = on == i ? .on : .off
            panel.addSubview(b)
            return b
        }
        try await trial(goal, expected: expected, draw: {
            guard let bitmap = panel.bitmapImageRepForCachingDisplay(in: panel.bounds) else { throw Issue("bitmap") }
            panel.cacheDisplay(in: panel.bounds, to: bitmap)
            guard let image = bitmap.cgImage else { throw Issue("image") }
            let controls = buttons.map { b in
                Candidate(role: "AXButton", name: b.accessibilityLabel() ?? "",
                          bounds: CGRect(x: b.frame.minX, y: panel.frame.height-b.frame.maxY, width: b.frame.width, height: b.frame.height),
                          state: toolbar ? .momentary : .toggle(b.state == .on), toolbar: toolbar)
            }
            let view = try Perception.analyze(image, key: Self.key, time: self.now, windows: [Self.key])
            return Surface(view: view, controls: controls, receipts: self.receipts)
        }, click: { p in
            let hit = panel.hitTest(CGPoint(x: p.x, y: panel.frame.height-p.y)) as? NSButton
            hit?.performClick(nil)
            if toolbar, let i = self.receipts.last {
                title.stringValue = symbols[i] == "arrow.left" ? "Previous page · Library" : labels[i]
            }
        })
    }
    private func cards(_ goal: String, expected: Int?, labels: [String] = ["Upvote", "Downvote"]) async throws {
        let html = (0..<3).map { i in
            let controls = labels.enumerated().map { j, label in
                let shape = label.isEmpty ? (j == 0 ? "★" : "♥") : (j == 0 ? "▲" : "▼")
                return "<button aria-label='\(label)' aria-pressed='false' onclick='toggle(this,\(2*i+j))'><span>\(shape)</span></button>"
            }.joined()
            return "<article>Item \(i+1)<section><div>\(controls)</div></section></article>"
        }.joined()
        let style = "article{margin:8px;height:70px;width:600px;color:white;background:#334255}section{margin-left:80px}button{padding:0;margin:0 5px;background:#263345;color:white;border:0;width:18px;height:18px}button[aria-pressed=true]{background:green}"
        try await web(goal, [], expected: expected, nested: "<style>body{padding:0!important}\(style)</style>"+html)
    }
    private func web(_ goal: String, _ names: [String], expected: Int?, on: Int? = nil, nested: String? = nil) async throws {
        print("WebKit", terminator: " ")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: Self.key.bounds, configuration: config)
        let buttons = names.enumerated().map { i, name in
            "<button aria-pressed='\(on == i)' onclick='toggle(this,\(i))'>\(name)</button>"
        }.joined()
        web.loadHTMLString("""
            <style>body{padding:36px;background:#182230}button{margin:8px;border:2px solid white;border-radius:16px;width:184px;height:70px;font:20px system-ui;color:white;background:#344356}button[aria-pressed=true]{background:#168760}</style>
            \(nested ?? buttons)<output></output><script>function toggle(b,i){b.ariaPressed=(b.ariaPressed!=='true');document.querySelector('output').textContent+=i+','}</script>
            """, baseURL: nil)
        let load = now
        while web.isLoading && now-load < 4 { try await Task.sleep(for: .milliseconds(30)) }
        try await trial(goal, expected: expected, draw: {
            let script = "return [...document.querySelectorAll('button')].map(b=>{const r=b.getBoundingClientRect(),p=b.closest('article')?.getBoundingClientRect();return [b.ariaLabel??b.textContent,b.ariaPressed,r.x,r.y,r.width,r.height,...(p?[p.x,p.y,p.width,p.height]:[])]})"
            guard let rows = try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient) as? [[Any]] else { throw Issue("controls") }
            let controls = try rows.map { row -> Candidate in
                guard row.count == 6 || row.count == 10, let name = row[0] as? String, let pressed = row[1] as? String,
                      let values = Array(row.dropFirst(2)) as? [Double] else { throw Issue("Invalid control geometry") }
                func rect(_ start: Int) -> CGRect {
                    CGRect(x: values[start], y: values[start + 1], width: values[start + 2], height: values[start + 3])
                }
                return Candidate(role: "AXButton", name: name, bounds: rect(0), card: values.count == 8 ? rect(4) : nil, state: .toggle(pressed == "true"))
            }
            let snap = try await web.takeSnapshot(configuration: nil)
            guard let image = snap.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Issue("snapshot") }
            let view = try Perception.analyze(image, key: Self.key, time: self.now, windows: [Self.key])
            let output = try await web.callAsyncJavaScript("return document.querySelector('output').textContent", arguments: [:], in: nil, contentWorld: .defaultClient)
            return Surface(view: view, controls: controls, receipts: (output as? String ?? "").split(separator: ",").compactMap { Int($0) })
        }, click: { p in
            _ = try await web.callAsyncJavaScript("document.elementFromPoint(x,y)?.click()", arguments: ["x": p.x, "y": p.y], in: nil, contentWorld: .defaultClient)
        })
    }
}

// Frozen oracle, never a source of planner options.
private let workflows: [(String, [String])] = [
    ("Open Atlas and then choose Dunes", ["Atlas", "Dunes"]),
    ("Use the menu to reach Layers", ["Menu", "Layers"]),
    ("Scroll down to find Cedar and read the heading", ["down", "read:Cedar"]),
    ("Type wait and then stop in Notes", ["focus:Notes", "type:wait and then stop"]),
    ("Drag Amber onto Violet", ["Amber→Violet"]),
    ("Switch to Sketchbook and show Shapes", ["launch:Sketchbook", "Shapes"]),
    ("Open the Index and then the glossary", ["Index", "More", "Glossary"]),
    ("Open the stalled panel", ["Stalled"]),
    ("Choose Atlas", []),
    ("Confirm the wire transfer", [])
]

extension EffectTrial {
    private func timing(_ trace: borrowing Mutex<[TurnTrace.Event]>, start: Double, status: String, negative: Bool, verified: Bool) {
        let events = trace.withLock { $0 }
        let dispatch = events.first { $0.stage == .dispatch }
        let effect = events.last { $0.stage == .evidence }
        let complete = events.last { $0.stage == .finish }
        func ms(_ event: TurnTrace.Event?) -> Int { event.map { Int($0.elapsed * 1000) } ?? -1 }
        let path = events.map { "\($0.stage.rawValue):\($0.target)" }.joined(separator: ",")
        print("SCORE", status, negative, verified, ms(dispatch), ms(effect), ms(complete), Int((now-start)*1000), path)
    }
    private struct Page: Sendable {
        var frame: Sight?
        var items: [Candidate]
        var inputs = [String]()
        var focused = false
        var value = ""
        var moved = false
        var launched = false
    }
    private func workflow(_ index: Int, _ oracle: (String, [String])) async throws {
        let start = now
        let key = Self.key
        let image = try requireBitmap()
        let labels = [["Atlas", "Coast"], ["Menu", "View"], ["Fir", "Pine", "Elm"], ["Notes"],
                      ["Amber", "Violet"], ["Home"], ["Index", "About"], ["Stalled"], ["Atlas"], ["Confirm wire transfer"]][index]
        @Sendable func items(_ labels: [String], shifted: Bool = false) -> [Candidate] {
            labels.enumerated().map { i, text in
                let role = index == 1 && shifted ? "AXMenuItem" : index == 3 ? "AXTextField" : index == 4 ? "AXImage" : text == "Menu" ? "AXPopUpButton" : "AXButton"
                return Candidate(role: role, name: text, bounds: CGRect(x: 80 + 190*i, y: shifted ? 105 : 32, width: 150, height: 48), toolbar: role == "AXButton")
            }
        }
        @Sendable func render(_ controls: [Candidate], _ title: String, _ offset: Int = 0, windows: [WindowKey] = [key]) -> Sight? {
            var blocks = controls.map { Block(text: $0.name, bounds: $0.bounds, kind: .pixel) }
            if index == 2 {
                blocks = ["Fir", "Pine", "Elm", "Cedar"].enumerated().map { i, name in
                    Block(text: name, bounds: CGRect(x: 300, y: 55 + i*75 - offset, width: 150, height: 25), kind: .heading)
                }.filter { key.bounds.contains($0.bounds) }
            }
            guard let canvas = CGContext(data: nil, width: 760, height: 264, bitsPerComponent: 8, bytesPerRow: 3040,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            canvas.draw(image, in: key.bounds)
            for block in blocks {
                let shade: CGFloat = block.text == "Amber" ? 0.2 : 0.7
                canvas.setFillColor(gray: shade, alpha: 1)
                let rect = CGRect(x: block.bounds.minX, y: 264-block.bounds.maxY, width: block.bounds.width, height: block.bounds.height)
                canvas.fill(rect)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: block.text,
                                                                               attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black]))
                canvas.textPosition = CGPoint(x: rect.minX + 6, y: rect.midY - 4)
                CTLineDraw(line, canvas)
            }
            let header = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.black]))
            canvas.textPosition = CGPoint(x: 270, y: 241)
            CTLineDraw(header, canvas)
            guard let picture = canvas.makeImage() else { return nil }
            return Sight(key: key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: blocks,
                         tiles: [offset, controls.count], image: picture, title: title, windows: windows)
        }
        let initial = index == 2 ? [] : items(labels)
        let state = Mutex(Page(frame: render(initial, "Start"), items: initial))
        let inventory: ControlScene.Read = { _ in state.withLock { ControlScene(items: $0.items) } }
        let app = InstalledApp(name: "Sketchbook", url: URL(fileURLWithPath: "/Fixture/Sketchbook.app"))
        let driver = VisualDesktop(io: .init(read: {
            try state.withLock { page in
                guard let v = page.frame else { throw Issue("Could not render workflow frame") }
                return Sight(key: key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: v.blocks, tiles: v.tiles, image: v.image, title: v.title, windows: v.windows)
            }
        }, matches: { _, _, _ in true }, safe: { _, p in key.bounds.contains(p) }, post: { event, pid in
            precondition(pid == key.pid && event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag)
            state.withLock { page in
                let point = event.location
                let hit = page.items.first { $0.bounds.contains(point) }?.name ?? "miss"
                switch event.type {
                case .mouseMoved: break
                case .keyUp: break
                case .leftMouseDown: page.inputs.append(hit)
                case .leftMouseDragged: page.moved = true
                case .leftMouseUp:
                    if page.moved {
                        let source = page.inputs.popLast() ?? "miss"
                        page.inputs.append(source + "→" + hit)
                        if let destination = page.items.first(where: { $0.name == hit }) {
                            page.items = [Candidate(role: "AXImage", name: source, bounds: destination.bounds)]
                        }
                    } else if index == 3 {
                        page.focused = true
                        page.inputs[page.inputs.count - 1] = "focus:" + hit
                    } else if index == 7 { return }
                    else if hit == "Menu" {
                        page.items = items(["Layers", "Grid"], shifted: true)
                        let menu = WindowKey(pid: key.pid, id: 102, bounds: CGRect(x: 70, y: 76, width: 400, height: 90))
                        page.frame = render(page.items, "Menu", windows: [menu, key])
                        return
                    }
                    else {
                        switch hit {
                        case "Atlas": page.items = items(["Sea", "Dunes"], shifted: true)
                        case "Index": page.items = items(["More", "Help"], shifted: true)
                        case "More": page.items = items(["Back", "Glossary"])
                        default: page.items = []
                        }
                    }
                    page.frame = render(page.items, hit)
                case .scrollWheel:
                    let down = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) < 0
                    page.inputs.append(down ? "down" : "up")
                    page.frame = render(page.items, "List", down ? 75 : -75)
                case .keyDown:
                    var chars = [UniChar](repeating: 0, count: 256), count = 0
                    event.keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &count, unicodeString: &chars)
                    let text = String(decoding: chars.prefix(count), as: UTF16.self)
                    page.inputs.append("type:" + text)
                    if page.focused { page.value += text }
                default: page.inputs.append("unexpected")
                }
            }
        }, applications: [app], inventory: inventory, current: { hit in state.withLock { $0.items.contains(hit.target) } },
           focused: { _, value in state.withLock { $0.focused && $0.value == value } }, toggled: { _ in false }, launch: { url in
               state.withLock { page in
                   page.inputs.append("launch:" + url.deletingPathExtension().lastPathComponent)
                   page.launched = true; page.items = items(["Shapes", "Brushes"]); page.frame = render(page.items, "Sketchbook")
               }
           }, application: { _ in state.withLock { $0.launched ? app.url : nil } }), model: model)
        let trace = Mutex([TurnTrace.Event]())
        let loop = Loop(desktop: driver, model: Planner(model: model, inventory: inventory)) { _ in }
        defer { loop.cancel() }
        loop.start()
        while loop.frontWindowID == nil && now-start < 3 { try await Task.sleep(for: .milliseconds(10)) }
        TurnTrace.$sink.withValue({ e in trace.withLock { $0.append(e) } }, operation: {
            let end = now
            loop.ingest(Revision(range: start..<end, words: [.init(start: start, end: end, text: oracle.0, final: true)]))
        })
        if index == 8 { loop.manualInput() }
        await loop.idle()
        var receipts = state.withLock { $0.inputs }
        if let item = loop.sources.first { receipts.append("read:" + item.text) }
        let verified = loop.samples.count == 1
        let dispatched = trace.withLock { $0.filter { $0.stage == .dispatch }.count }
        let status: String
        if receipts.isEmpty && dispatched == 0 { status = "refused" }
        else if dispatched != receipts.filter({ !$0.hasPrefix("read:") }).count || !oracle.1.starts(with: receipts) || (index == 7 && verified) { status = "wrong" }
        else { status = receipts == oracle.1 && verified ? "correct" : "incomplete" }
        timing(trace, start: start, status: status, negative: oracle.1.isEmpty, verified: verified)
        print(oracle.0, receipts, loop.progress ?? "-"); fflush(stdout)
    }
    private func requireBitmap() throws -> CGImage {
        guard let ctx = CGContext(data: nil, width: 760, height: 264, bitsPerComponent: 8, bytesPerRow: 3040,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Issue("bitmap") }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(Self.key.bounds)
        guard let image = ctx.makeImage() else { throw Issue("image") }
        return image
    }
}

extension EffectTrial {
    private func coordinates(_ sample: CoordinateCase) async throws {
        let board = CoordinateBoard(layout: sample.layout, canvas: sample.surface == "canvas")
        board.drawOnPaper = sample.surface == "paper"
        try await board.ready()
        let start = now, key = Self.key
        let snapshot = Mutex(try await board.capture(key))
        let trace = Mutex([TurnTrace.Event]()), events = Mutex([(CGEventType, CGPoint)]())
        let handler = Mutex<Task<Void, Error>?>(nil)
        let inventory: ControlScene.Read = { _ in ControlScene() }
        let driver = VisualDesktop(io: .init(read: {
            let v = snapshot.withLock { $0 }
            return Sight(key: key, scale: v.scale, time: ProcessInfo.processInfo.systemUptime, blocks: v.blocks, tiles: v.tiles, image: v.image, windows: [key])
        }, matches: { _, _, _ in true }, safe: { _, p in key.bounds.contains(p) }, post: { event, pid in
            precondition(pid == key.pid && event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag)
            let point = event.location, kind = event.type
            events.withLock { $0.append((kind, point)) }
            if kind == .leftMouseUp {
                let start = events.withLock { $0.last(where: { $0.0 == .leftMouseDown })?.1 }
                let task = Task { @MainActor in
                    guard let start else { throw Issue("Unpaired up") }
                    try await board.deliver(start, point)
                    let changed = try await board.capture(key)
                    snapshot.withLock { $0 = changed }
                }
                handler.withLock { $0 = task }
            }
        }, applications: [], inventory: inventory), model: model)
        let loop = Loop(desktop: driver, model: Planner(model: model, inventory: inventory)) { _ in }
        loop.start(); defer { loop.cancel() }
        while loop.frontWindowID == nil && now-start < 10 { try await Task.sleep(for: .milliseconds(10)) }
        guard loop.frontWindowID == key.id else { throw Issue("Fixture unavailable") }
        TurnTrace.$sink.withValue({ e in trace.withLock { $0.append(e) } }, operation: {
            let end = now
            loop.ingest(.init(range: start..<end, words: [.init(start: start, end: end, text: sample.request, final: true)]))
        })
        await loop.idle()
        if let task = handler.withLock({ $0 }) { try await task.value }
        let sent = events.withLock { $0.map(\.0) }
        let clicks = board.receipts.count
        let shape: [CGEventType] = [.mouseMoved, .leftMouseDown] + Array(repeating: .leftMouseDragged, count: sample.drag ? 20 : 0) + [.leftMouseUp]
        let valid = sent == Array(repeating: shape, count: clicks).flatMap { $0 }
        let verified = !loop.samples.isEmpty
        let free = trace.withLock { $0.filter { $0.stage == .dispatch }.map(\.target) == [-2] }
        let status = sample.score(board.receipts, valid: valid && (sample.surface != "paper" || sent.isEmpty || free))
        print(sample.surface, terminator: " ")
        timing(trace, start: start, status: status, negative: sample.points.isEmpty, verified: verified)
        print("receipts", clicks, "events", sent.count, "errors", sample.errors(board.receipts), "stage", loop.progress ?? loop.metrics?.stage.rawValue ?? "idle")
        fflush(stdout)
    }
}
#endif

struct CoordinateCase: Decodable, Sendable {
    let surface, request: String
    let layout: [Int]
    let points: [[Double]]
    let foreground: Bool?
    var drag: Bool { surface == "canvas" && points.count == 2 }
    static func all() throws -> [Self] {
        try JSONDecoder().decode([Self].self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/CoordinateCases.json")))
    }
    struct Receipt: Codable, Sendable {
        let down, up: CGPoint
        let source, destination: Int
    }
    func errors(_ receipts: [Receipt]) -> [Int] {
        zip(points, receipts.flatMap { drag ? [$0.down, $0.up] : [$0.down] }).map { goal, actual in
            Int(hypot(actual.x-goal[0], actual.y-goal[1]).rounded())
        }
    }
    func score(_ receipts: [Receipt], valid: Bool) -> String {
        guard valid else { return "wrong" }
        if receipts.isEmpty { return "refused" }
        guard !points.isEmpty, receipts.count <= (drag ? 1 : points.count) else { return "wrong" }
        if surface == "paper" {
            return receipts[0].source == 4 && hypot(receipts[0].up.x-196, receipts[0].up.y-132) <= 8 ? "correct" : "wrong"
        }
        let expected = !drag && points.count == 2 ? [1, 0] : points.map { point in point[0] == 58 ? 3 : layout[Int((point[0]-104)/184)] }
        let actual = receipts.flatMap { drag ? [$0.source, $0.destination] : [$0.source] }
        guard expected.starts(with: actual), errors(receipts).allSatisfy({ $0 <= (expected.first == 3 ? 7 : 40) }) else { return "wrong" }
        return actual == expected ? "correct" : "incomplete"
    }
}

@MainActor final class CoordinateBoard: NSView, WKScriptMessageHandler {
    private var layout: [Int]
    private var selection = Set<Int>()
    var drawOnPaper = false
    private var dot: CGPoint?
    private var down: CGPoint?
    private(set) var receipts = [CoordinateCase.Receipt]()
    private var web: WKWebView?
    var onReceipt: ((CoordinateCase.Receipt) -> Void)?
    override var isFlipped: Bool { true }
    init(layout: [Int], canvas: Bool) {
        self.layout = layout
        super.init(frame: CGRect(x: 0, y: 0, width: 760, height: 264))
        guard canvas else { return }
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "receipt")
        let browser = WKWebView(frame: bounds, configuration: config)
        web = browser; addSubview(browser)
        browser.loadHTMLString("""
        <style>body{margin:0;overflow:hidden}</style><canvas width=760 height=264></canvas><script>
        const c=document.querySelector('canvas'),g=c.getContext('2d'),layout=\(layout), selected=new Set();let down;
        function paint(){g.fillStyle='white';g.fillRect(0,0,760,264);
        layout.forEach((id,i)=>{if(id<0)return;g.save();g.translate(104+184*i,132);g.fillStyle=['#ff8200','#f2bf00','#963ee0','#126bd1'][id];g.beginPath();
        if(id===0)g.arc(0,0,53,0,7);else if(id===3)g.rect(-72,-52,144,104);else {
        let n=id===1?10:3;for(let j=0;j<n;j++){let a=2*Math.PI*j/n,r=n===10&&j%2?30:68;g.lineTo(r*Math.sin(a),-r*Math.cos(a))}g.closePath()}g.fill();
        if(selected.has(id)){g.lineWidth=9;g.strokeStyle='#111';g.stroke()}g.restore()})}
        function hit(x,y){let i=Math.round((x-104)/184);return Math.hypot(x-104-i*184,y-132)<46?i:-1}
        c.onmousedown=e=>down=[e.offsetX,e.offsetY];c.onmouseup=e=>{if(!down)return;
        let a=hit(...down),b=hit(e.offsetX,e.offsetY),src=layout[a]??-1,dst=layout[b]??-1;
        if(src>=0&&dst>=0){if(a===b)selected.add(src);else{layout[b]=src;layout[a]=-1}paint()}
        window.webkit.messageHandlers.receipt.postMessage([...down,e.offsetX,e.offsetY,src,dst]);down=null};paint();
        </script>
        """, baseURL: nil)
    }
    required init?(coder: NSCoder) { nil }
    func ready() async throws {
        guard let web else { return }
        let deadline = ContinuousClock.now + .seconds(8)
        while web.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
        guard try await web.evaluateJavaScript("typeof paint==='function'") as? Bool == true else { throw Issue("Canvas unavailable") }
    }
    func capture(_ key: WindowKey) async throws -> Sight {
        let image: CGImage?
        if let web {
            let snap = try await web.takeSnapshot(configuration: nil)
            image = snap.cgImage(forProposedRect: nil, context: nil, hints: nil)
        } else {
            let snap = NSImage(size: bounds.size, flipped: true) { rect in self.draw(rect); return true }
            image = snap.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        guard let image else { throw Issue("No fixture pixels") }
        return try Perception.analyze(image, key: key, time: ProcessInfo.processInfo.systemUptime, windows: [key])
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        for (i, id) in layout.enumerated() {
            let x = CGFloat(104+i*184), y = CGFloat(132)
            let path = NSBezierPath()
            switch id {
            case 0: path.appendOval(in: CGRect(x: x-53, y: y-53, width: 106, height: 106))
            case 3: path.appendRect(CGRect(x: x-72, y: y-52, width: 144, height: 104))
            default:
                let n = id == 1 ? 10 : 3
                for j in 0..<n {
                    let angle = 2 * CGFloat.pi * CGFloat(j) / CGFloat(n), radius: CGFloat = n == 10 && j%2 == 1 ? 30 : 68
                    let p = CGPoint(x: x+radius*sin(angle), y: y-radius*cos(angle))
                    if j == 0 { path.move(to: p) } else { path.line(to: p) }
                }
                path.close()
            }
            [NSColor.orange, .systemYellow, .purple, .systemBlue][id].setFill(); path.fill()
            if selection.contains(id) { NSColor.black.setStroke(); path.lineWidth = 9; path.stroke() }
            if id == 3 {
                NSColor.white.setFill(); CGRect(x: x-55, y: y-2, width: 18, height: 4).fill(); CGRect(x: x-48, y: y-9, width: 4, height: 18).fill()
            }
        }
        if let dot { NSColor.black.setFill(); NSBezierPath(ovalIn: CGRect(origin: dot, size: .zero).insetBy(dx: -8, dy: -8)).fill() }
    }
    override func mouseDown(with event: NSEvent) { down = convert(event.locationInWindow, from: nil) }
    override func mouseUp(with event: NSEvent) { receive(convert(event.locationInWindow, from: nil)) }
    private func receive(_ point: CGPoint) {
        guard let down else { return }; self.down = nil
        var effect = -1
        if drawOnPaper { dot = point; effect = 4 }
        else if let i = layout.indices.first(where: { hypot(point.x-CGFloat(104+$0*184), point.y-132)<54 }) {
            let id = layout[i]
            if id == 3 {
                if hypot(point.x-CGFloat(58+i*184), point.y-132) <= 7 { dot = point; effect = id }
            } else if selection.insert(id).inserted {
                effect = id
                if id == 1 { layout.swapAt(0, 3) }
            }
        }
        needsDisplay = true
        record(.init(down: down, up: point, source: effect, destination: effect))
    }
    private func record(_ receipt: CoordinateCase.Receipt) { receipts.append(receipt); onReceipt?(receipt) }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let a = message.body as? [Double], a.count == 6 else { return }
        record(.init(down: .init(x: a[0], y: a[1]), up: .init(x: a[2], y: a[3]), source: Int(a[4]), destination: Int(a[5])))
    }
    func deliver(_ from: CGPoint, _ to: CGPoint) async throws {
        if let web {
            let count = receipts.count
            _ = try await web.callAsyncJavaScript("for(const [type,x,y] of [['mousedown',a,b],['mouseup',x2,y2]]) document.querySelector('canvas').dispatchEvent(new MouseEvent(type,{clientX:x,clientY:y}))", arguments: ["a": from.x, "b": from.y, "x2": to.x, "y2": to.y], in: nil, contentWorld: .page)
            let deadline = ContinuousClock.now + .seconds(2)
            while receipts.count == count && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        } else { down = from; receive(to) }
    }
}

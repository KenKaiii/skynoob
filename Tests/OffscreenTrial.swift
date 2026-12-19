import AppKit
import WebKit

// Local hit-testing and real button handlers, never system input or a live page.
@MainActor @main final class OffscreenTrial: NSObject {
    private let planner = Planner()
    private var receipts = [Int]()
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            do { try await OffscreenTrial().run(); exit(0) }
            catch { print("Stopped", type(of: error)); exit(1) }
        }
        app.run()
    }

    private func run() async throws {
        try await planner.prepare()
        for (symbols, request, expected) in [
            (["cloud", "magnifyingglass", "bell", "house"], "Click the search icon", 1),
            (["star.fill", "umbrella", "heart.fill", "leaf.fill"], "Tap the umbrella icon", 1),
            (["folder.fill", "gearshape.fill", "pencil", "paperplane"], "Click the settings icon", 1),
            (["magnifyingglass", "flag", "magnifyingglass", "sun.max"], "Click the search icon", nil),
            (["star", "bolt", "leaf", "heart"], "Press the camera icon", nil)
        ] { try await native(symbols, request: request, expected: expected) }
        try await native([], request: "Click the third card", expected: 2)
        try await native([], request: "Select the last tile", expected: 5)
        try await native([], request: "Click the seventh card", expected: nil)
        for (cols, request, expected) in [(2, "Click the second tile", 1), (3, "Click the fourth card", 3),
                                          (2, "Choose the last card", 5), (3, "Click the 8th card", nil)] {
            try await web(columns: cols, request: request, expected: expected)
        }
        try await web(columns: 2, request: "Click the search icon", expected: 6, icons: 1)
        try await web(columns: 3, request: "Click the search icon", expected: nil, icons: 2)
    }

    private func score(_ request: String, expected: Int?, image: CGImage, size: CGSize,
                       activate: (CGPoint) async throws -> [Int]) async throws {
        let key = WindowKey(pid: getpid(), id: 1, bounds: CGRect(origin: .zero, size: size))
        let start = now
        let view = try await Task.detached { try Perception.analyze(image, key: key, time: start, windows: [key]) }.value
        var screen = Screen("Fixture", [])
        screen.sight = view
        screen.blocks = view.blocks
        let analyzed = now
        var result = "refused", posted = [Int]()
        var click: CGPoint?
        do {
            if case .interact(let step) = try await planner.next(request, screen: screen).first,
               Authorization.decide(step, request: request, screen: screen, final: true) == .automatic {
                result = "wrong"
                if step.input == .click { click = step.point }
            }
        } catch { print("planner", type(of: error)) }
        let planned = now
        if let click {
            posted = try await activate(click)
            if let expected, posted == [expected] { result = "correct" }
        }
        print(request, expected.map(String.init) ?? "negative", result, "receipts", posted,
              "ocr ms", Int((analyzed-start)*1000), "plan ms", Int((planned-analyzed)*1000), "total ms", Int((now-start)*1000))
        fflush(stdout)
    }

    @objc private func receive(_ sender: NSButton) { receipts.append(sender.tag) }
    private func native(_ symbols: [String], request: String, expected: Int?) async throws {
        let panel = NSView(frame: CGRect(x: 0, y: 0, width: 820, height: 320))
        let names = ["Spruce", "Cedar", "Linden", "Chestnut", "Cypress", "Aspen"].shuffled()
        let slots = symbols.isEmpty ? Array(names.indices) : Array(symbols.indices).shuffled()
        for (index, slot) in slots.enumerated() {
            let button = NSButton(title: "", target: self, action: #selector(receive(_:)))
            button.tag = index
            if symbols.isEmpty {
                button.isBordered = false
                button.frame = CGRect(x: 42+(slot%3)*252, y: 190-(slot/3)*108, width: 220, height: 78)
                let title = NSMutableAttributedString(string: names[index], attributes: [.font: NSFont.boldSystemFont(ofSize: 21), .foregroundColor: NSColor.systemBlue])
                title.append(NSAttributedString(string: "\n\(123+index*7) specimens", attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.labelColor]))
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                style.lineSpacing = 6
                title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
                button.attributedTitle = title
            } else {
                button.frame = CGRect(x: 48+slot*190, y: 116, width: 128, height: 84)
                button.bezelStyle = .regularSquare
                button.image = NSImage(systemSymbolName: symbols[index], accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 30, weight: .regular))
                guard button.image != nil else { throw Issue("No symbol") }
            }
            panel.addSubview(button)
        }
        guard let bitmap = panel.bitmapImageRepForCachingDisplay(in: panel.bounds) else { throw Issue("No bitmap") }
        panel.cacheDisplay(in: panel.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { throw Issue("No image") }
        print("AppKit", slots)
        receipts = []
        try await score(request, expected: expected, image: image, size: panel.bounds.size) { point in
            let local = CGPoint(x: point.x, y: panel.bounds.height - point.y)
            (panel.hitTest(local) as? NSButton)?.performClick(nil)
            return self.receipts
        }
    }

    private func web(columns: Int, request: String, expected: Int?, icons: Int = 0) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 870, height: 530), configuration: config)
        let cells = ["Orchard", "Bayou", "Ridge", "Brook", "Forest", "Quarry"].shuffled().enumerated().map { i, name in
            "<button onclick='receipt(\(i))'>\(name)<span>\(520+i*9) reviews</span></button>"
        }.joined()
        let symbols = (0..<icons).map { i in
            "<button class='symbol' onclick='receipt(\(6+i))'><svg width='26' height='26' stroke='white' stroke-width='3' fill='none'><circle cx='10' cy='10' r='8'/><path d='M16 16L24 24'/></svg></button>"
        }.joined()
        web.loadHTMLString("""
        <style>body{background:\(columns==2 ? "#fafafa" : "#18212a");margin:36px}main{display:grid;grid-template-columns:repeat(\(columns),1fr);row-gap:17px}
        button{border:none;background:none;color:\(columns==2 ? "#154397" : "#8edaff");font:bold 20px system-ui;height:80px}
        span{display:block;margin-top:6px;font:15px system-ui;color:\(columns==2 ? "#222" : "white")}.symbol{background:#0857b6;width:52px;height:46px;margin:26px}</style>
        <main>\(cells)</main>\(symbols)<output></output><script>function receipt(i){document.querySelector('output').textContent+=i+','}</script>
        """, baseURL: nil)
        let load = now
        while web.isLoading && now-load < 5 { try await Task.sleep(for: .milliseconds(50)) }
        guard !web.isLoading else { throw Issue("Local fixture unavailable") }
        let snap = try await web.takeSnapshot(configuration: nil)
        guard let image = snap.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Issue("No image") }
        print("WebKit", columns, "columns", icons, "symbols")
        try await score(request, expected: expected, image: image, size: web.bounds.size) { point in
            let result = try await web.callAsyncJavaScript("""
                document.elementFromPoint(x,y)?.closest('button')?.click();
                return document.querySelector('output').textContent;
                """, arguments: ["x": point.x, "y": point.y], in: nil, contentWorld: .defaultClient)
            return (result as? String ?? "").split(separator: ",").compactMap { Int($0) }
        }
    }
}

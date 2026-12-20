import AppKit
import WebKit

// A read-only scorer: neither the page oracle nor the native control frames enter the planner.
@MainActor @main struct GroundingTrial {
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    static let model = LocalAgentModel { print($0, Int($1*1000)) }
    static func score(_ request: String, image: CGImage, size: CGSize, expected: CGRect) async throws {
        let start = now
        let key = WindowKey(pid: getpid(), id: 1, bounds: CGRect(origin: .zero, size: size))
        let sight = try await Task.detached { try Perception.analyze(image, key: key, time: start, windows: [key]) }.value
        var screen = Screen("Trial", [])
        screen.sight = sight
        screen.blocks = sight.blocks
        let ocr = now - start
        let planner = Planner(model: model, inventory: { _ in ControlScene() })
        var result = "abstained"
        do {
            let action = try await planner.next(request, screen: screen).first
            if case .interact(let step) = action, step.input == .click {
                let policy = Authorization.decide(step, request: request, screen: screen, final: true)
                result = (expected.contains(step.point) ? "inside" : "MISS") + " \(policy)"
            }
        } catch { result = String(describing: type(of: error)) }
        print(request, "model", result, "OCR ms", Int(ocr*1000), "total ms", Int((now-start)*1000))
        fflush(stdout)
    }

    static func native(_ names: [String], request: String, symbols: Bool) async throws {
        let size = CGSize(width: 710, height: 370)
        let panel = NSView(frame: CGRect(origin: .zero, size: size))
        var target = CGRect.zero
        let slots = Array(names.indices).shuffled()
        for (i, name) in names.enumerated() {
            let button = NSButton(title: name, target: nil, action: nil)
            if symbols {
                button.title = ""
                button.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 32, weight: .medium))
            }
            button.bezelStyle = .regularSquare
            button.frame = CGRect(x: 58 + (slots[i] % 3)*211, y: 52 + (slots[i] / 3)*166, width: 156, height: 84)
            panel.addSubview(button)
            if i == 0 { target = button.frame; target.origin.y = size.height - target.maxY }
        }
        guard let bitmap = panel.bitmapImageRepForCachingDisplay(in: panel.bounds) else { throw Issue("native bitmap") }
        panel.cacheDisplay(in: panel.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { throw Issue("no bitmap") }
        try await score(request, image: image, size: size, expected: target)
    }

    static func website(_ address: String, text: String, width: CGFloat) async throws {
        guard let url = URL(string: address) else { throw Issue("Invalid trial address") }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 810), configuration: config)
        web.load(URLRequest(url: url, timeoutInterval: 12))
        let start = now
        while web.isLoading && now - start < 15 { try await Task.sleep(for: .milliseconds(100)) }
        let result = try await web.callAsyncJavaScript("""
            for (let a of document.links) {
                let r = a.getBoundingClientRect();
                if (a.innerText.trim().toLowerCase() === name && r.width > 0 && r.top >= 0 && r.bottom <= innerHeight && r.right <= innerWidth && a.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2))) return [r.x,r.y,r.width,r.height];
            }
            return [];
            """, arguments: ["name": text.lowercased()], in: nil, contentWorld: .defaultClient)
        guard let r = result as? [Double], r.count == 4 else { print(text, "no visible oracle"); return }
        let snap = try await web.takeSnapshot(configuration: nil)
        guard let image = snap.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Issue("no website snapshot") }
        try await score("Click on " + text, image: image, size: web.bounds.size, expected: CGRect(x: r[0], y: r[1], width: r[2], height: r[3]))
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            do { try await run() } catch { print("Trial failed:", type(of: error)); exit(1) }
            exit(0)
        }
        app.run()
    }

    static func run() async throws {
        await model.prepare()
        if CommandLine.arguments.contains("--additional") {
            try await native(["Canoes", "Skis", "Wetsuits", "Helmets", "Shoes", "Accessories"], request: "Could you select Canoes please?", symbols: false)
            try await native(["pencil", "car.fill", "fork.knife", "umbrella.fill", "link", "bag.fill"], request: "Tap the pencil icon", symbols: true)
            try await native(["magnifyingglass", "globe", "bus", "speaker.fill", "headphones", "leaf.fill"], request: "Press the magnifying glass icon", symbols: true)
            for (address, text, width) in [("https://www.postgresql.org/", "Documentation", 1140.0), ("https://www.djangoproject.com/", "Community", 1340.0)] {
                do { try await website(address, text: text, width: width) }
                catch { print(text, "capture failed", type(of: error)) }
            }
            return
        }
        try await native(["Invoices", "Notes", "Photos", "Itinerary", "Expenses", "Offers"], request: "Click Invoices", symbols: false)
        try await native(["star.fill", "house.fill", "bell.fill", "moon.fill", "heart.fill", "umbrella.fill"], request: "Click the star icon", symbols: true)
        try await native(["camera.fill", "printer.fill", "gearshape.fill", "sun.max.fill", "folder.fill", "flag.fill"], request: "Click the camera icon", symbols: true)
        try await native(["Tides", "Rocks", "Streams", "Marine life", "Forests", "Plants"], request: "Click in Tides", symbols: false)
        try await native(["heart.fill", "envelope.fill", "train.side.front.car", "battery.100", "scissors", "cloud.fill"], request: "Click the heart icon", symbols: true)
        try await native(["bell.fill", "cart.fill", "gift.fill", "airplane", "bookmark.fill", "globe"], request: "Click the bell icon", symbols: true)
        for (address, text, width) in [("https://example.org/", "Learn more", 800.0), ("https://www.python.org/", "Downloads", 1280.0),
                                      ("https://www.rust-lang.org/", "Learn", 1180.0), ("https://www.sqlite.org/", "Support", 1000.0)] {
            do { try await website(address, text: text, width: width) }
            catch { print(text, "capture failed", type(of: error)) }
        }
    }
}

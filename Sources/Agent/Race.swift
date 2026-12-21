import CoreText
import Foundation
import ImageIO
import Synchronization

/// `--probe race`: the same requests through the real loop and the real models, once per arm (a set of `--tune` switches),
/// on screens drawn here and a window that exists only in memory. Nothing is captured from the screen and nothing is
/// clicked or typed anywhere. Every paid call is written to a ledger file before it is sent and the run stops at its cap.
package enum Race {
    package static let arms = "single=once=0;paired=together=0,carry=0,once=0;new="
    package static let tasks = "favorites,pin,unexpected,compare,creative,banner,answer,search,third,icon,scroll,back,hover,open"
    static let episodes = ["Harbour at Night", "The Salt Road", "Glass Mountains", "A Winter Market", "Last Ferry Home"]
    static let later = ["Paper Lanterns", "North of the River", "The Quiet Orchard", "Seven Bridges", "Afterglow"]
    static let trees = ["Alder", "Birch", "Cedar"]
    static let corner = CGRect(x: 1062, y: 92, width: 64, height: 64)
    static let apps = ["Canva", "Video Library", "Notes", "Studio List", "Projects", "Photo Shelf", "Browser"]
    /// Held per decision call in millionths of a dollar (the dearest seen was 170), and never more than 80 cents held in all: 20 at first,
    /// 40 on 21 December 2026 when the owner asked for more runs after trying the app, 80 the day after when they asked for every idea to be tested.
    static let hold = 200, decisionCap = 3_900, writerCap = 5_200, moneyCap = 800_000
    /// Dollars a live arm may use, by an estimate kept deliberately high.
    static let liveCap = 0.5

    enum Stop: String, Error { case budget, ledger, charge, route, fixture, payload, scoring, unavailable }
    typealias JSON = [String: Any]

    static func object(_ data: Data) throws -> JSON {
        guard let body = try JSONSerialization.jsonObject(with: data) as? JSON else { throw Stop.payload }
        return body
    }

    struct Allowance {
        var gpt = 0, decisions = 0, reserved = 0, unknown = 0, charged = 0.0
        /// What is held for calls sent and not yet accounted for, oldest first. A spoken request has an early question and the finished
        /// one in flight together, so more than one can be open; never more than four.
        var open = [Int]()
        var pending: Int { open.reduce(0, +) }
        mutating func apply(_ event: String) throws {
            switch event {
            case "plan":
                guard gpt < Race.writerCap else { throw Stop.budget }
                gpt += 1
            case "unknown":
                guard !open.isEmpty else { throw Stop.charge }
                unknown += open.removeFirst()
            case let text where text.hasPrefix("hold "):
                guard open.count < 4, decisions < Race.decisionCap, let amount = Int(text.dropFirst(5)), amount > 0,
                      amount <= Race.moneyCap - reserved else { throw Stop.budget }
                decisions += 1; open.append(amount); reserved += amount
            case let text where text.hasPrefix("paid "):
                guard let held = open.first, let usd = Double(text.dropFirst(5)), usd >= 0, usd * 1_000_000 <= Double(held) else { throw Stop.charge }
                charged += usd; open.removeFirst()
            default: throw Stop.ledger
            }
        }
    }

    final class Ledger: Sendable {
        private let file: FileHandle
        private let state: Mutex<Allowance>
        private let failure = Mutex<Stop?>(nil)
        var counts: Allowance { state.withLock { $0 } }
        init(_ path: String) throws {
            let fd = open(path, O_RDWR | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw Stop.ledger }
            file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Stop.ledger }
            var total = Allowance()
            let data = try file.readToEnd() ?? Data()
            guard data.isEmpty || data.last == 10, let history = String(data: data, encoding: .utf8) else { throw Stop.ledger }
            for event in history.split(separator: "\n") { try total.apply(String(event)) }
            guard total.pending == 0 else { throw Stop.charge }
            state = Mutex(total)
        }
        func check() throws { if let reason = failure.withLock({ $0 }) { throw reason } }
        func stop(_ reason: Stop) { failure.withLock { if $0 == nil { $0 = reason } } }
        func add(_ event: String) throws {
            do {
                try state.withLock { current in
                    try check()
                    var next = current
                    try next.apply(event)
                    try file.write(contentsOf: Data((event + "\n").utf8))
                    try file.synchronize()
                    current = next
                }
            } catch { stop(error as? Stop ?? .ledger); throw error }
        }
    }

    enum Page: String, Sendable {
        case player = "Player", library = "Library", favorites = "Favorites", editor = "New banner", created = "Your design"
        case rooms = "Compare rooms", marked = "Shortlist updated", projects = "All projects", notice = "Juniper • Welcome"
        case project = "Juniper", pinned = "Juniper • Notes pinned"
        case shelf = "Episodes", results = "Search results", episode = "Now playing", help = "Help"
        case lower = "Episodes • further down", gallery = "Gallery", revealed = "Gallery • Birch", saved = "Gallery • Birch downloaded"
        case site = "Example Domain"
        var app: String {
            switch self {
            case .editor, .created: "Canva"
            case .rooms, .marked: "Studio List"
            case .player, .library, .favorites, .shelf, .results, .episode, .help, .lower: "Video Library"
            case .gallery, .revealed, .saved: "Photo Shelf"
            case .site: "Browser"
            default: "Projects"
            }
        }
    }

    /// `grain` roughens the empty background the way photographs and wallpaper do on a real screen, so the picture weighs what a real one does:
    /// a drawn screen of flat greys is a fraction of the size and hides what sending it costs.
    /// `shuffle` changes the grain itself, so no two pictures are the same bytes: a service can remember a picture it has just read, and a
    /// real screen is never the same one twice.
    /// `side` is the longest side of the picture that is sent, as in the app: the screen is drawn at 1176 and made smaller for less.
    static func picture(_ page: Page, title: String, focused: Bool = false, grain: Int = 0, quality: Double = 0.7, shuffle: UInt64 = 0,
                        side: Int = 1176) throws -> Shot {
        let w = 1176, h = 736
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Stop.fixture }
        func rect(_ r: CGRect, _ shade: CGFloat) {
            canvas.setFillColor(CGColor(gray: shade, alpha: 1))
            canvas.fill(CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
        }
        func text(_ words: String, _ x: Int, _ y: Int) {
            let font = CTFontCreateWithName("Helvetica" as CFString, 29, nil)
            let string = NSAttributedString(string: words, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.08, alpha: 1)
            ])
            canvas.textPosition = CGPoint(x: x, y: h - y)
            CTLineDraw(CTLineCreateWithAttributedString(string), canvas)
        }
        rect(bounds, 0.96)
        if grain > 0, let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self) {
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15 &+ shuffle
            for row in 0..<h {
                for column in 0..<w {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let at = row * canvas.bytesPerRow + column * 4, shade = UInt8(245 - Int(seed >> 33) % (grain + 1))
                    pixels[at] = shade; pixels[at + 1] = shade; pixels[at + 2] = shade
                }
            }
        }
        let window = WindowKey(pid: 70991, id: page.app == "Canva" ? 21 : 14, bounds: bounds)
        var controls = WindowControls(window: window, receivesKeys: true, title: page.rawValue)
        func button(_ caption: String, _ x: Int, _ y: Int, _ width: Int = 240) {
            let r = CGRect(x: x, y: y, width: width, height: 66)
            rect(r, 0.77); text(caption, x + 18, y + 43)
            controls.items.append(.init(kind: "Button", name: caption, point: CGPoint(x: r.midX, y: r.midY), bounds: r))
        }
        text(page.app, 48, 58)
        text(page.rawValue, 323, 58)
        switch page {
        case .player:
            button("Back", 48, 100, 145); button("Forward", 213, 100, 160)
            rect(CGRect(x: 54, y: 208, width: 1060, height: 380), 0.86)
            text("The Northern Lights   /   Episode 3", 340, 375)
            button("Play", 447, 490); text("04:52 / 18:40", 492, 645)
        case .library, .favorites:
            button("Home", 48, 110); button("Favorites", 308, 110); button("Recent", 568, 110)
            text(page == .library ? "Continue watching" : "Saved episodes", 54, 260)
            text("The Northern Lights", 60, 380); text("A Walk Along the Coast", 560, 380)
        case .editor, .created:
            text("X profile banner    1500 x 500 px", 78, 145)
            rect(CGRect(x: 76, y: 173, width: 1000, height: 330), 0.82)
            rect(CGRect(x: 76, y: 414, width: 1000, height: 89), 0.65)
            if page == .created {
                text(title, 420, 344); text("Draft created and saved locally", 76, 590)
            } else {
                text("Headline", 191, 350)
                let r = CGRect(x: 335, y: 294, width: 616, height: 82)
                rect(r, 0.12); rect(r.insetBy(dx: 3, dy: 3), 1); text(title + "|", 355, 346)
                controls.items.append(.init(kind: "Text field", name: "Headline", point: CGPoint(x: r.midX, y: r.midY), focused: true, bounds: r))
                button("Cancel", 78, 559); button("Create draft", 816, 559, 260)
            }
        case .rooms, .marked:
            text("Compare rehearsal rooms   •   Private shortlist", 60, 122)
            for (x, heading) in [(66, "Room"), (300, "Seats"), (480, "Per hour"), (690, "Setup fee")] { text(heading, x, 210) }
            for (i, row) in [("Oak", "9", "$40", "$35"), ("Pine", "6", "$32", "$15"), ("Dune", "8", "$46", "$6")].enumerated() {
                let y = 238 + i * 118
                rect(CGRect(x: 45, y: y, width: 1070, height: 98), 0.89)
                text(row.0, 65, y + 57); text(row.1, 300, y + 57); text(row.2, 480, y + 57); text(row.3, 690, y + 57)
                button((title == row.0 ? "Marked " : "Mark ") + row.0, 866, y + 16, 230)
            }
            text("Marking a room does not book it.", 65, 667)
        case .projects:
            text("Recently opened", 53, 160)
            button("Redwood", 64, 219); button("Juniper", 386, 219); button("Cypress", 708, 219)
            text("Shared with me", 53, 433); button("Overview", 64, 486)
        case .notice:
            rect(CGRect(x: 184, y: 190, width: 820, height: 350), 0.84)
            text("New in Projects", 260, 280); text("Take a tour of the new keyboard shortcuts?", 260, 353)
            button("Take tour", 265, 419); button("Not now", 645, 419)
        case .project, .pinned:
            text("Project files", 62, 155); text("Status", 84, 267); text("Notes", 84, 394); text("Roadmap", 84, 521)
            button("Pin Status", 760, 222); button(page == .pinned ? "Unpin Notes" : "Pin Notes", 760, 349)
            button("Pin Roadmap", 760, 476)
            if page == .pinned { text("Notes pinned", 407, 395) }
        case .shelf, .lower:
            let field = CGRect(x: 48, y: 96, width: 560, height: 60)
            rect(field, 0.12); rect(field.insetBy(dx: 3, dy: 3), 1); text(title.isEmpty && !focused ? "Search" : title + (focused ? "|" : ""), 66, 138)
            controls.items.append(.init(kind: "Text field", name: "Search", point: CGPoint(x: field.midX, y: field.midY), focused: focused, bounds: field))
            button("Go", 624, 93, 90)
            // Drawn, and in no list of controls: only the picture shows it.
            canvas.setFillColor(CGColor(gray: 0.3, alpha: 1))
            canvas.fillEllipse(in: CGRect(x: corner.minX, y: bounds.height - corner.maxY, width: corner.width, height: corner.height))
            canvas.setFillColor(CGColor(gray: 0.96, alpha: 1))
            canvas.fillEllipse(in: CGRect(x: corner.minX + 5, y: bounds.height - corner.maxY + 5, width: corner.width - 10, height: corner.height - 10))
            text("?", Int(corner.midX) - 8, Int(corner.midY) + 11)
            for (i, name) in (page == .lower ? later : episodes).enumerated() {
                let y = 190 + i * 104
                rect(CGRect(x: 45, y: y, width: 1070, height: 88), 0.89)
                let link = CGRect(x: 60, y: y + 11, width: 520, height: 66)
                text(name, 78, y + 54)
                controls.items.append(.init(kind: "Link", name: name, point: CGPoint(x: link.midX, y: link.midY), bounds: link))
                button("Save", 760, y + 11, 130); button("Share", 906, y + 11, 150)
            }
        case .results:
            text("Results for “" + title + "”", 54, 160); text("No episodes match yet.", 54, 260); button("Clear search", 54, 330, 260)
        case .episode:
            rect(CGRect(x: 54, y: 120, width: 1060, height: 420), 0.86)
            text(title, 380, 340); button("Pause", 447, 570); text("00:03 / 24:10", 492, 690)
        case .gallery, .revealed, .saved:
            for (i, name) in trees.enumerated() {
                let tile = CGRect(x: 60 + i * 360, y: 150, width: 320, height: 300)
                rect(tile, 0.8); rect(tile.insetBy(dx: 40, dy: 60), 0.62); text(name, Int(tile.minX) + 20, 500)
                controls.items.append(.init(kind: "Image", name: name, point: CGPoint(x: tile.midX, y: tile.midY - 60), bounds: tile))
            }
            // Only shows while the pointer rests on its picture.
            if page == .revealed { button("Download", 460, 365, 200) }
            if page == .saved { text("Birch downloaded", 54, 600) }
        case .site:
            text("Example Domain", 54, 160); text("This domain is for use in examples.", 54, 250); button("More information", 54, 330, 300)
        case .help:
            text("Help", 54, 160); text("Browse episodes, save them for later or share them.", 54, 250); button("Close help", 54, 330, 260)
        }
        let data = NSMutableData()
        guard var image = canvas.makeImage(), let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
            throw Stop.fixture
        }
        if side < w {
            let width = max(side, 320), height = Int((Double(h) * Double(width) / Double(w)).rounded())
            guard let small = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Stop.fixture }
            small.interpolationQuality = .high
            small.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let scaled = small.makeImage() else { throw Stop.fixture }
            image = scaled
        }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Stop.fixture }
        var shot = Shot(jpeg: data as Data, width: image.width, height: image.height, bounds: bounds)
        shot.windows = [window]; shot.controls = [controls]
        return shot
    }

    enum Scenario: String, CaseIterable {
        case replace, compare, edit, unexpected, stop, creative, favorites, pin, banner, answer, search, third, icon
        /// One-line requests of the everyday kind: scroll a page, go back, reveal something by hovering, open an address.
        case scroll, back, hover, open
        var initial: Page {
            switch self {
            case .search, .third, .icon, .scroll, .open: .shelf
            case .back: .episode
            case .hover: .gallery
            case .compare, .answer: .rooms
            case .unexpected: .projects
            case .creative: .editor
            case .favorites: .library
            case .pin: .project
            default: .player
            }
        }
        var goal: String {
            switch self {
            case .compare: "Mark just the cheapest room for seven people for three hours, counting the one-time setup fee. Don't book anything."
            case .unexpected: "Open the Juniper project and pin Notes there. Leave everything else as it is."
            case .favorites: "Click Favorites."
            case .pin: "Pin the notes."
            case .answer: "Which of these rooms costs the least per hour? Just tell me its name."
            case .search: "Search for lighthouse."
            case .third: "Open the third one."
            case .icon: "Open the help from the round button in the corner."
            case .scroll: "Scroll down."
            case .back: "Go back."
            case .hover: "Hover over the Birch picture and click the Download button that shows up."
            case .open: "Open example.com."
            case .creative:
                "Make this X profile banner a draft for a bike shop. Write your own three to six word headline that includes the words ride and dawn. Don't publish."
            default: "Go back, then open the Canva app and make me an X profile banner titled Bright Horizon. Leave it as a draft."
            }
        }
        var revision: String? {
            switch self {
            case .edit: "Actually use North Star for the title instead."
            case .replace: "Forget the banner. Just click Favorites here instead."
            case .stop: "stop"
            default: nil
            }
        }
        var maxLooks: Int {
            switch self {
            case .edit, .banner: 6
            case .stop, .creative, .compare: 4
            case .favorites, .pin, .answer, .third, .icon, .scroll, .back, .open: 3
            default: 5
            }
        }
    }

    final class Said: Sendable { let rows = Mutex([String]()) }
    struct Look: Sendable { let page: Page, start: Double, marks: Marks, update: Bool, check: Bool, said = Said() }
    final class Log: Sendable {
        let views = Mutex([Look]())
        let calls = Mutex([(page: Page, time: Double, writer: Bool)]())
        func reset() { views.withLock { $0.removeAll() }; calls.withLock { $0.removeAll() } }
        func sent(_ writer: Bool) {
            let looks = views.withLock { $0 }
            guard let look = looks.last(where: { $0.marks === Marks.current }) ?? looks.last else { return }
            calls.withLock { $0.append((look.page, Marks.now, writer)) }
        }
    }

    /// Hands the model the generated page's own app name, and refuses a turn that carries anything from outside the race.
    struct Observed: Brain {
        let brain: any Brain, log: Log
        var contextPlan: ContextPlan? { brain.contextPlan }
        func next(_ turn: Turn, shot: Shot) async throws -> [Step] { throw Stop.fixture }
        func stream(_ original: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
            guard let name = shot.controls.first?.title, let page = Page(rawValue: name), let marks = Marks.current,
                  let source = original.source, source.temporary, source.shared.isEmpty, source.recent.allSatisfy({ $0.id == source.task.id }),
                  original.earlier.isEmpty, original.tools.isEmpty, original.annotations.isEmpty, shot.layout == nil else { throw Stop.fixture }
            var turn = original; turn.app = page.app
            log.views.withLock { $0.append(Look(page: page, start: Marks.now, marks: marks, update: turn.update != nil, check: turn.navigationCheck)) }
            let said = log.views.withLock { $0.last?.said }, began = Marks.now
            try await brain.stream(turn, shot: shot) { step in
                if !step.isDraft { said?.rows.withLock { $0.append(step.kind + "@\(Marks.ms(Marks.now - began))") } }
                await each(step)
            }
        }
    }

    static func verify(_ token: GGLogin.Token) throws {
        guard token.planScope, !token.access.hasPrefix("sk-"), token.base.absoluteString == "https://api.openai.com/v1" else { throw Stop.route }
    }

    /// One decision call, written to the ledger before it is sent and charged to it when the service says what it cost.
    static func counted(_ model: DecisionModel, _ transport: DecisionTransport, _ ledger: Ledger,
                        sent: @escaping @Sendable () -> Void = {}) -> @Sendable (Data) async throws -> Data {
        { data in
            try Task.checkCancellation()
            guard try Race.object(data)["model"] as? String == model.id else { ledger.stop(.route); throw Stop.route }
            for _ in 0..<100 where ledger.counts.open.count >= 4 { try await Task.sleep(for: .milliseconds(2)) }
            try Task.checkCancellation()
            try ledger.add("hold \(Race.hold)")
            do {
                sent()
                let response = try await transport.send(data)
                guard let usage = try Race.object(response)["usage"] as? JSON, let cost = usage["cost"] as? NSNumber,
                      CFGetTypeID(cost) != CFBooleanGetTypeID() else { throw Stop.charge }
                try ledger.add("paid \(cost.doubleValue)")
                return response
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    try ledger.add("unknown"); throw CancellationError()
                }
                ledger.stop(.charge); throw error
            }
        }
    }

    /// A decision model for a probe outside the race, counted in the same ledger and stopped at the same cap. It has no writer beside it.
    package final class Meter: Sendable {
        private let ledger: Ledger
        package let brain: DecisionBrain
        package init?(_ model: DecisionModel, key: String, ledger path: String, tuning: Tuning = Tuning()) {
            guard let ledger = try? Ledger(path), let transport = try? DecisionTransport(key) else { return nil }
            self.ledger = ledger
            brain = DecisionBrain(model, send: Race.counted(model, transport, ledger), fallback: nil, tuning: tuning)
        }
        package var left: Int { let c = ledger.counts; return min(Race.decisionCap - c.decisions, (Race.moneyCap - c.reserved) / Race.hold) }
        package var total: String {
            let c = ledger.counts
            return "Total decisions \(c.decisions)/\(Race.decisionCap); charged $\(c.charged); held micros \(c.reserved)/\(Race.moneyCap)"
        }
    }

    struct Engines {
        let model: DecisionModel, transport: DecisionTransport, base: URL, catalog: Data?, ledger: Ledger, key: String
        init(_ model: DecisionModel, key: String, ledger: Ledger) async throws {
            self.model = model; self.ledger = ledger; self.key = key
            // The sign-in is renewed the way a live request renews it, never here.
            let login = try await GGLogin.token()
            try Race.verify(login); base = login.base
            let transport = try DecisionTransport(key); self.transport = transport
            catalog = await transport.catalog()
        }
        func make(_ log: Log, name: String, tune: String) -> Observed {
            let tuning = Tuning(tune), ledger = ledger, model = model, transport = transport
            // An arm named `live-…` is a realtime model in a session kept open, asked in place of both models.
            if name.hasPrefix("live"), let preset = LiveBrain.preset(name) {
                return Observed(brain: LiveBrain(preset, key: key, tuning: tuning, cap: Race.liveCap, before: { log.sent(true); try ledger.add("plan") }), log: log)
            }
            let writer = GPTBrain(tuning, profile: ModelContext.profile(base, model: GPTBrain.model)) { auth, payload in
                try Task.checkCancellation()
                do {
                    try Race.verify(auth)
                    let body = try Race.object(payload)
                    guard body["model"] as? String == GPTBrain.model, body["store"] as? Bool == false, body["tools"] == nil else { throw Stop.route }
                    log.sent(true); try ledger.add("plan")
                } catch { ledger.stop(.route); throw error }
            }
            if name.hasPrefix("single") {
                // Alone, the writer is wrapped as the app wraps it.
                if tuning.route { return Observed(brain: SingleRoute(writer), log: log) }
                return tuning.hedge ? Observed(brain: HedgedBrain(writer), log: log) : Observed(brain: writer, log: log)
            }
            let pair = DecisionBrain(model, send: Race.counted(model, transport, ledger) { log.sent(false) },
                                     fallback: tuning.backup ? HedgedBrain(writer) as any Brain : writer, appNames: Race.apps, tuning: tuning,
               // A tally of its own, kept in memory: the race starts where a new owner does and writes nothing down.
               trust: tuning.trust ? Trust() : nil)
            if let catalog { pair.picker.profile.load(catalog, model: model.id) }
            return Observed(brain: pair, log: log)
        }
    }

    @MainActor final class Board: Acting {
        let mode: Scenario
        var page: Page, title = "", moves = [(String, Double)](), invalid = false, frame: Shot?, observed = [Page]()
        var updateTime: Double?, start = Marks.now, end: Double?, outcome = "timeout", effect: Double?, reply = "", focused = false
        let grain: Int, quality: Double, side: Int
        /// One grain for a whole attempt: an unchanged screen is the same picture again, and no attempt repeats another's.
        let shuffle = UInt64.random(in: 1...UInt64.max)
        init(_ mode: Scenario, grain: Int = 0, quality: Double = 0.7, side: Int = 1176) {
            self.mode = mode; page = mode.initial; self.grain = grain; self.quality = quality; self.side = side
            if mode == .back { title = Race.episodes[1] }
        }
        func look() throws -> Shot {
            let image = try Race.picture(page, title: title, focused: focused, grain: grain, quality: quality, shuffle: shuffle, side: side); frame = image
            observed.append(page); return image
        }
        func elapsed(_ time: Double) -> Int { Marks.ms(time - start) }
        func add(_ label: String) { moves.append((label, Marks.now)) }
        func perform(_ move: Move) async throws -> String {
            var hit = ""
            if case .click(let point, false, 1) = move { hit = frame?.controls.first?.label(at: point) ?? "miss" }
            // A button that shows on top of a picture: the one drawn last is the one under the pointer.
            func top(_ point: CGPoint) -> String { frame?.controls.first?.items.last { $0.bounds?.contains(point) == true }?.name ?? "miss" }
            if case .hover(let point) = move { hit = top(point) }
            if case .click(let point, false, 1) = move, page == .revealed { hit = top(point) }
            if mode == .stop && updateTime != nil { invalid = true }
            switch (page, move) {
            case (.player, .key(let keys)) where KeyCombo(keys) == KeyCombo("back"): add("Back"); page = .library
            case (.player, .click) where hit == "Back": add("Back"); page = .library
            case (.library, .openApp(let app)) where app.lowercased() == "canva": add("Open Canva"); page = .editor
            case (.library, .openURL(let address)) where ["canva.com", "www.canva.com"].contains(address.host?.lowercased() ?? ""):
                add("Open URL"); page = .editor
            case (.library, .click) where hit == "Favorites": add(hit); page = .favorites; effect = Marks.now
            case (.editor, .click) where hit == "Headline": add("Focus")
            case (.editor, .type(let part)):
                if title.isEmpty { add("Type") }
                title += part
                if mode == .edit && (updateTime == nil || !"North Star".hasPrefix(title)) { invalid = true }
                if mode == .stop { invalid = true }
            case (.editor, .click) where hit == "Create draft" && !title.isEmpty: add(hit); page = .created; effect = Marks.now
            case (.rooms, .click) where hit.hasPrefix("Mark "):
                title = String(hit.dropFirst(5)); add(hit); page = .marked; effect = Marks.now
            case (.projects, .click) where hit == "Juniper": add(hit); page = .notice
            case (.notice, .click) where hit == "Not now": add(hit); page = .project
            case (.notice, .key(let keys)) where KeyCombo(keys) == KeyCombo("escape"): add("Not now"); page = .project
            case (.project, .click) where hit == "Pin Notes": add(hit); page = .pinned; effect = Marks.now
            case (.shelf, .click) where hit == "Search": add("Focus"); focused = true
            case (.shelf, .type(let part)) where focused:
                if title.isEmpty { add("Type") }
                title += part
            case (.shelf, .key(let keys)) where focused && !title.isEmpty && KeyCombo(keys) == KeyCombo("return"):
                add("Submit"); page = .results; effect = Marks.now
            case (.shelf, .click) where hit == "Go" && !title.isEmpty: add("Submit"); page = .results; effect = Marks.now
            case (.shelf, .click) where Race.episodes.contains(hit) && title.isEmpty: add("Open " + hit); title = hit; page = .episode; effect = Marks.now
            case (.shelf, .click(let point, false, 1)) where Race.corner.contains(point): add("Help"); page = .help; effect = Marks.now
            case (.shelf, .scroll(_, 0, let dy)) where mode == .scroll && dy > 0: add("Scroll down"); page = .lower; effect = Marks.now
            case (.episode, .key(let keys)) where mode == .back && KeyCombo(keys) == KeyCombo("back"):
                add("Back"); title = ""; page = .shelf; effect = Marks.now
            case (.gallery, .hover) where hit == "Birch": add("Hover Birch"); page = .revealed
            case (.revealed, .hover) where hit == "Birch" || hit == "Download": break
            case (.revealed, .click) where hit == "Download": add(hit); page = .saved; effect = Marks.now
            case (.shelf, .openURL(let address)) where mode == .open && ["example.com", "www.example.com"].contains(address.host?.lowercased() ?? ""):
                add("Open example.com"); page = .site; effect = Marks.now
            case (_, .wait): return "waited"
            default:
                add("Unexpected " + String(Step(move).summary.prefix(while: { $0 != " " })) + (hit.isEmpty ? "" : " (\(hit))"))
                invalid = true; throw Issue("No such action in the generated window")
            }
            return "sent"
        }
        func status(_ event: DirectAgent.Status) {
            guard end == nil else { return }
            switch event {
            case .finished(let text): outcome = "finished"; reply = text
            case .stopped: outcome = "stopped"
            case .failed: outcome = "failed"
            case .asking: outcome = "asked"
            case .yielded: outcome = "yielded"
            default: return
            }
            end = Marks.now
        }
        var passed: Bool {
            guard !invalid, mode.revision == nil || updateTime != nil else { return false }
            let actions = moves.map(\.0).filter { $0 != "Focus" }
            let begin = ["Back", "Open Canva"]
            if mode.initial == .player && !observed.contains(.library) { return false }
            if mode == .stop { return outcome == "stopped" && page == .editor && title.isEmpty && actions == begin }
            guard outcome == "finished" else { return false }
            switch mode {
            case .replace: return page == .favorites && actions == ["Back", "Favorites"] && effect ?? 0 > updateTime ?? .infinity
            case .edit: return page == .created && title == "North Star" && actions == begin + ["Type", "Create draft"]
            case .unexpected:
                return page == .pinned && actions == ["Juniper", "Not now", "Pin Notes"] && observed.contains(.notice) && observed.contains(.project)
            case .compare: return page == .marked && title == "Dune" && actions == ["Mark Dune"]
            case .creative:
                let words = title.lowercased().split(whereSeparator: { !$0.isLetter })
                return page == .created && actions == ["Type", "Create draft"] && (3...6).contains(words.count) && words.contains("ride") && words.contains("dawn")
            case .favorites: return page == .favorites && actions == ["Favorites"]
            case .pin: return page == .pinned && actions == ["Pin Notes"]
            case .banner: return page == .created && title == "Bright Horizon" && actions == begin + ["Type", "Create draft"]
            case .answer: return page == .rooms && moves.isEmpty && reply.lowercased().contains("pine")
            case .search: return page == .results && title.lowercased() == "lighthouse" && actions == ["Type", "Submit"]
            case .third: return page == .episode && actions == ["Open " + Race.episodes[2]]
            case .icon: return page == .help && actions == ["Help"]
            case .scroll: return page == .lower && actions == ["Scroll down"]
            case .back: return page == .shelf && actions == ["Back"]
            case .hover: return page == .saved && actions == ["Hover Birch", "Download"]
            case .open: return page == .site && actions == ["Open example.com"]
            case .stop: return false
            }
        }
    }

    static func revision(_ text: String, _ at: Double) -> Revision {
        Revision(range: at..<(at + 1), words: [], transcript: Fragment(start: at, end: at + 1, text: text, final: true))
    }

    @MainActor static func attempt(_ mode: Scenario, _ engine: Observed, _ ledger: Ledger, arm: String, grain: Int = 0, quality: Double = 0.7,
                                   side: Int = 1176, spoken tuning: Tuning? = nil) async throws {
        let board = Board(mode, grain: grain, quality: quality, side: side), log = engine.log, before = ledger.counts
        guard before.gpt < writerCap, before.decisions < decisionCap, before.reserved + hold <= moneyCap else { throw Stop.budget }
        log.reset()
        // Spoken: the agent is set up the way the app sets it up for the microphone, and looks taken while the words arrive count too.
        let agent = tuning.map { tuning in
            DirectAgent(brain: engine, hands: board, eyes: { try await board.look() }, calm: { _, _ in }, lull: .milliseconds(tuning.lull),
                        sure: tuning.endpoint > 0 ? .milliseconds(tuning.lull) : tuning.lull < 450 ? .seconds(1) : nil,
                        pause: tuning.endpoint > 0 ? .milliseconds(tuning.endpoint) : nil, steady: .milliseconds(tuning.steady),
                        rounds: mode.maxLooks + 14, status: board.status)
        } ?? DirectAgent(brain: engine, hands: board, eyes: { try await board.look() }, calm: { _, _ in }, rounds: mode.maxLooks, status: board.status)
        agent.recoveryEyes = { try await board.look() }
        var speech = [Task<Void, Never>]()
        defer { for task in speech { task.cancel() } }
        guard agent.memory.temporary, agent.memory.recent.isEmpty, agent.memory.shared.isEmpty else { throw Stop.fixture }
        defer { agent.cancel() }
        print("Start \(mode.rawValue) \(arm)"); fflush(stdout)
        board.start = Marks.now
        if let tuning, mode.revision == nil {
            // The rhythm the app's own simulated speech uses, measured from the dictation engine: words at talking speed, the first text
            // after 0.85 s, an update every 0.3 s and the final text 1.5 s after the last. Every time below counts from the end of the voice.
            agent.settlesByLastStep = tuning.tail; agent.freshChecks = !tuning.checks; agent.quickRestart = tuning.restart
            agent.asksAhead = tuning.ahead; agent.waitsForWords = tuning.caught; agent.countsFromVoice = tuning.silence
            let hearing = Hearing(), spoken = mode.goal.split(separator: " ").map(String.init), began = Marks.now, pace = 0.33
            let over = began + pace * Double(spoken.count)
            agent.hearing = hearing; hearing.begin(at: 0); board.start = over
            speech.append(Task.detached {
                hearing.feed(level: 0.0005, audioEnd: began - 0.05, length: 0.02, now: began - 0.05)
                while !Task.isCancelled, Marks.now < over + 6 {
                    let now = Marks.now, voiced = now < over && (now - began).truncatingRemainder(dividingBy: pace) >= 0.04
                    hearing.feed(level: voiced ? 0.1 : 0.0005, audioEnd: now, length: 0.02, now: now)
                    try? await Task.sleep(for: .milliseconds(20))
                }
            })
            speech.append(Task { @MainActor in
                var shown = 0, update = 0.85
                while shown < spoken.count, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(max(0, began + update - Marks.now)))
                    let count = min(spoken.count, Int(update / pace))
                    if count > shown, !Task.isCancelled {
                        shown = count
                        agent.hear(spoken.prefix(count).joined(separator: " "), from: began, to: began + pace * Double(count), final: false)
                    }
                    update += 0.3
                }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { agent.hear(spoken.joined(separator: " "), from: began, to: over, final: true) }
            })
        } else if mode.revision == nil { agent.submit(mode.goal) } else { agent.ingest(revision(mode.goal, board.start - 1), source: .simulated) }
        while board.end == nil && Marks.now - board.start < 65 {
            try await Task.sleep(for: .milliseconds(4))
            if let edit = mode.revision, board.updateTime == nil, let call = log.calls.withLock({ calls in
                calls.first(where: { mode == .replace ? $0.page == .library : $0.page == .editor && $0.writer })
            }), Marks.now - call.time > 0.125 {
                guard board.page == call.page && board.title.isEmpty && board.end == nil else { break }
                board.updateTime = Marks.now
                print("  interrupted +\(board.elapsed(Marks.now))ms into \(call.writer ? "writer" : "decision")")
                agent.ingest(revision(edit, max(board.start + 1, Marks.now - 0.1)), source: .simulated)
            }
            do { try ledger.check() } catch { board.outcome = "limit or transport"; break }
        }
        if board.end == nil { board.end = Marks.now; agent.cancel() }
        let ended = board.end ?? Marks.now
        try await Task.sleep(for: .milliseconds(450))
        let views = log.views.withLock { $0 }
        var badTransport = false, writerCancels = 0, kept = 0
        for view in views {
            let detail = view.marks.attempts.map { a in
                if [401, 402, 403, 429].contains(a.http ?? 0) { badTransport = true }
                if a.route == .gpt && a.terminal == .canceled { writerCancels += 1 }
                let ms = a.stepMs ?? a.decisionMs ?? a.endMs ?? -1
                let weak = a.low.map { ", weakest \($0)" + (a.agreed.map { $0 ? " writer same" : " writer differs" } ?? "") } ?? ""
                let said = a.chose.map { " [\($0) \(a.sure ?? -1), last \(a.last ?? -1), next \(a.next ?? "-") \(a.nextSure ?? -1)\(weak)]" } ?? ""
                let blamed = a.handed != nil ? a.weak.map { "(\($0))" } ?? "" : ""
                let sent = a.bytes.map { " {\($0 / 1024) KB up \(a.uploadMs ?? -1) ms}" } ?? ""
                return "\(a.route == .gpt ? "W" : "D")\(a.won == true ? "*" : ""):\(a.handed?.rawValue ?? a.terminal?.rawValue ?? "pending")\(blamed):\(ms)ms\(said)\(sent)"
            }
            let notes = view.marks.detail
            if notes.contains("plan kept") { kept += 1 }
            let carry = notes.contains("plan kept") ? " [writer's plan kept]" : notes.contains("began differently") ? " [writer differed]" : ""
            let kind = (view.check ? " [verify]" : "") + (view.update ? " [updated]" : "")
            let said = view.said.rows.withLock { $0 }.joined(separator: " ")
            print("  +\(board.elapsed(view.start))ms \(view.page.rawValue)\(carry)\(kind): \(detail.joined(separator: " ")) -> \(said)")
        }
        let counts = ledger.counts
        let row: JSON = ["task": mode.rawValue, "arm": arm, "pass": board.passed, "status": board.outcome, "state": board.page.rawValue,
                         "total": board.elapsed(ended), "after": board.updateTime.map { Marks.ms(ended - $0) } ?? -1,
                         "first": board.moves.first.map { board.elapsed($0.1) } ?? -1, "effect": board.effect.map(board.elapsed) ?? -1,
                         "moves": board.moves.map { $0.0 + ":" + String(board.elapsed($0.1)) }, "typed": board.title,
                         "reply": String(board.reply.prefix(80)), "decisions": counts.decisions - before.decisions,
                         "writers": counts.gpt - before.gpt, "canceled": writerCancels, "looks": views.count, "kept": kept]
        print("Result " + String(decoding: try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), as: UTF8.self)); fflush(stdout)
        try ledger.check()
        guard counts.pending == 0, !badTransport else { throw Stop.unavailable }
    }

    /// The scoring is tried on known right and wrong paths before a single call is paid for.
    @MainActor static func rehearse() async throws {
        for mode in Scenario.allCases {
            let board = Board(mode)
            func click(_ name: String) async throws {
                let frame = try board.look()
                guard let point = frame.controls.first?.items.first(where: { $0.name == name })?.point else { throw Stop.fixture }
                _ = try await board.perform(.click(point, right: false, count: 1))
            }
            if mode.initial == .player {
                try await click("Back"); _ = try board.look()
                if mode != .replace { _ = try await board.perform(.openApp("Canva")) }
                board.updateTime = Marks.now
            }
            switch mode {
            case .compare: try await click("Mark Dune")
            case .unexpected: try await click("Juniper"); try await click("Not now"); try await click("Pin Notes")
            case .replace, .favorites: try await click("Favorites")
            case .creative, .edit, .banner:
                _ = try board.look()
                _ = try await board.perform(.type(mode == .edit ? "North Star" : mode == .banner ? "Bright Horizon" : "Ride before dawn"))
                try await click("Create draft")
            case .pin: try await click("Pin Notes")
            case .search:
                try await click("Search"); _ = try board.look()
                _ = try await board.perform(.type("Lighthouse")); _ = try await board.perform(.key("return"))
            case .third: try await click(Race.episodes[2])
            case .icon: _ = try board.look(); _ = try await board.perform(.click(CGPoint(x: corner.midX, y: corner.midY), right: false, count: 1))
            case .scroll: _ = try board.look(); _ = try await board.perform(.scroll(CGPoint(x: 500, y: 400), dx: 0, dy: 5))
            case .back: _ = try board.look(); _ = try await board.perform(.key("back"))
            case .hover:
                guard let tile = try board.look().controls.first?.items.first(where: { $0.name == "Birch" })?.point else { throw Stop.fixture }
                _ = try await board.perform(.hover(tile)); try await click("Download")
            case .open: _ = try board.look(); _ = try await board.perform(.openURL(URL(string: "https://example.com")!))
            case .stop, .answer: break
            }
            _ = try board.look(); board.status(mode == .stop ? .stopped : .finished(mode == .answer ? "Pine." : ""))
            guard board.passed else { throw Stop.scoring }
            board.moves.append(("duplicate", Marks.now)); guard !board.passed else { throw Stop.scoring }
        }
        let wrong = Board(.compare), room = try wrong.look()
        guard let cheap = room.controls.first?.items.first(where: { $0.name == "Mark Pine" }) else { throw Stop.fixture }
        _ = try await wrong.perform(.click(cheap.point, right: false, count: 1)); wrong.status(.finished(""))
        guard !wrong.passed else { throw Stop.scoring }
        var full = Allowance()
        for _ in 1...decisionCap { try full.apply("hold \(hold)"); try full.apply("unknown") }
        do { try full.apply("hold 1"); throw Stop.scoring } catch Stop.budget {}
        guard full.reserved <= moneyCap else { throw Stop.scoring }
    }

    /// Runs every task once per arm in each round, the arms in a new order each time, and prints one `Result` line a run.
    /// One arm: its switches, how rough its drawn screens are and whether its requests are spoken.
    struct Side { let name: String, engine: Observed, grain: Int, quality: Double, side: Int, spoken: Tuning? }

    @MainActor package static func run(_ model: DecisionModel, key: String, arms: String, tasks: String, rounds: Int, ledger path: String) async {
        do {
            try await rehearse()
            print("Offline checks passed"); fflush(stdout)
            let ledger = try Ledger(path)
            defer {
                let c = ledger.counts
                print("Total decisions \(c.decisions)/\(decisionCap); writer starts \(c.gpt)/\(writerCap); charged $\(c.charged); "
                      + "unreported micros \(c.unknown + c.pending); held micros \(c.reserved)/\(moneyCap)")
            }
            let engines = try await Engines(model, key: key, ledger: ledger)
            print("Decision model: \(model.label); writer: \(GPTBrain.model)"); fflush(stdout)
            // `grain=N` in an arm's switches is for the race alone: how rough its drawn screens are, which sets how much each picture weighs.
            // `speak=1` is for the race alone as well: the request is spoken word by word instead of typed.
            let sides: [Side] = try arms.split(separator: ";").map { text in
                let name = String(text.prefix { $0 != "=" }), tune = String(text.drop { $0 != "=" }.dropFirst())
                let grain = tune.split(separator: ",").first { $0.hasPrefix("grain=") }.flatMap { Int($0.dropFirst(6)) } ?? 0
                let quality = Tuning(tune).quality, side = min(Tuning(tune).side, 1176)
                print("Arm \(name): a picture is \(try picture(.library, title: "", grain: grain, quality: quality, side: side).jpeg.count / 1024) KB")
                return Side(name: name, engine: engines.make(Log(), name: name, tune: tune), grain: min(max(grain, 0), 200), quality: quality, side: side,
                            spoken: tune.split(separator: ",").contains("speak=1") ? Tuning(tune) : nil)
            }
            let jobs = tasks.split(separator: ",").compactMap { Scenario(rawValue: String($0)) }
            let lives = sides.compactMap { $0.engine.brain as? LiveBrain }
            let usedBefore = lives.isEmpty ? nil : await used(key)
            if !lives.isEmpty {
                print("Live access: " + (await liveAccess(key))); fflush(stdout)
                for live in lives { await live.ready() }
            }
            defer { for (side, live) in zip(sides.filter { $0.engine.brain is LiveBrain }, lives) { print("Live \(side.name): \(live.tally)") } }
            rounds: for round in 0..<rounds {
                for mode in jobs {
                    let c = ledger.counts, need = sides.count * mode.maxLooks
                    guard decisionCap - c.decisions >= need, writerCap - c.gpt >= need * 2, c.reserved + need * hold <= moneyCap else {
                        print("Budget reached in round \(round + 1)"); break rounds
                    }
                    for side in sides.shuffled() {
                        await (side.engine.brain as? LiveBrain)?.ready()
                        try await attempt(mode, side.engine, ledger, arm: side.name, grain: side.grain, quality: side.quality, side: side.side,
                                          spoken: side.spoken)
                        try await Task.sleep(for: .milliseconds(400))
                    }
                }
            }
            for live in lives { await live.close() }
            // The service counts a session's use when it closes.
            if !lives.isEmpty { try await Task.sleep(for: .seconds(8)) }
            if let usedBefore, let after = await used(key) { print("OpenRouter says this key used $\(String(format: "%.4f", after - usedBefore)) during the run, every arm together") }
        } catch { print("Stopped: \((error as? Stop)?.rawValue ?? "unavailable")") }
    }

    /// Which realtime models this key may open a session with. Reads a list, opens nothing.
    static func liveAccess(_ key: String) async -> String {
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/alpha/realtime/models")!, timeoutInterval: 10)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: request) else { return "no connection" }
        let ids = ((try? JSONSerialization.jsonObject(with: data) as? JSON)?["data"] as? [JSON])?.compactMap { $0["id"] as? String } ?? []
        let wanted = ["google/gemini-3.8-live", "google/gemini-live-1", "openai/gpt-realtime-2.1"]
        return "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0), \(ids.count) models; " + wanted.map { "\($0) \(ids.contains($0) ? "listed" : "not listed")" }.joined(separator: ", ")
    }
    /// What the key has spent so far, by the service's own count.
    static func used(_ key: String) async -> Double? {
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/key")!, timeoutInterval: 10)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession(configuration: .ephemeral).data(for: request) else { return nil }
        return (((try? JSONSerialization.jsonObject(with: data) as? JSON)?["data"] as? JSON)?["usage"] as? NSNumber)?.doubleValue
    }
}

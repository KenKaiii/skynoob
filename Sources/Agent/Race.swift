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
    static let saved = ["Harbour at Night", "A Walk Along the Coast", "Glass Mountains"]
    static let later = ["Paper Lanterns", "North of the River", "The Quiet Orchard", "Seven Bridges", "Afterglow"]
    /// Rows a paging key moves the long list by.
    static let pages = ["pagedown": 4, "pageup": -4, "space": 4, "down": 1, "up": -1, "end": 100, "home": -100, "bottom": 100, "top": -100]
    static let trees = ["Alder", "Birch", "Cedar"]
    /// A list that takes several screens and a decision about every row; `false` is a row the request wants gone.
    static let people: [(name: String, about: String, stays: Bool)] = [
        ("Ana Reyes", "Heritage tomatoes and seed saving", true), ("Bo Lindt", "Crypto signals every morning", false),
        ("Cleo Marsh", "Rose pruning, week by week", true), ("Dev Patel", "Football transfer rumours", false),
        ("Edie Fox", "Head gardener, walled garden", true), ("Finn Okoro", "Compost, worms and good soil", true),
        ("Gus Hale", "Used car deals near you", false), ("Hana Ito", "Bonsai and moss gardens", true),
        ("Ivo Brandt", "Celebrity gossip round-up", false), ("June Park", "Greenhouse growing in the cold", true),
        ("Kit Dolan", "Allotment diary, plot 14", true), ("Lou Vance", "Daily lottery numbers", false),
        ("Mia Stone", "Wildflower meadows", true), ("Ned Cole", "Phone reviews and unboxing", false),
        ("Ola Berg", "Fruit trees and grafting", true), ("Pia Nunn", "Stock tips and trading", false)
    ]
    /// `visits`: the list shows names alone, so each person has to be opened to judge them, and it is shorter.
    struct Roster {
        var top = 0, dropped = Set<Int>(), visits = false, opens = false, open: Int?
        var count: Int { visits ? 10 : Race.people.count }
    }
    static let perScreen = 4
    /// A finished job over 45 people, three of them unfollowed: about 180 steps and 120 KB of text it read.
    static let names = ["Ada", "Ben", "Cas", "Dot", "Eli"].flatMap { first in ["Moor", "Lark", "Finch", "Holt", "Reed", "Birch", "Stone", "Vale", "Wren"].map { first + " " + $0 } }
    static let unfollowed = [6, 21, 38]
    static func longJob() -> MemoryTask {
        var job = MemoryTask("Go through everyone I follow and unfollow the ones you think I should.", source: "voice")
        func add(_ text: String) { job.steps.append("\(job.steps.count + 1). " + text) }
        for (index, name) in names.enumerated() {
            let handle = "@" + name.lowercased().replacingOccurrences(of: " ", with: ""), drop = unfollowed.contains(index)
            add("click “\(name)” → ATTEMPTED: clicked on “\(name)” link in Browser")
            add("wait 800ms → CONFIRMED: waited")
            add("read 1 screens down → CONFIRMED: went down through 1 screens. The writing on them, top to bottom:\n"
                + String(repeating: "\(name) \(handle) posted about the week, the weather and what they are working on. ", count: 28))
            job.notes.append(job.steps.count)
            add("CONFIRMED: noted: \(handle): " + (drop ? "no posts since 2023 and only reposts before that, not worth keeping" : "posts most weeks, on topic, keep"))
            if drop {
                add("click “Following” → ATTEMPTED: clicked on “Following \(handle)” button in Browser")
                add("click “Unfollow” → ATTEMPTED: clicked on “Unfollow” button in Browser")
            }
            add("key cmd+[ → ATTEMPTED: sent to Browser")
        }
        // Looked at and judged, but the job ended before anything was done about it.
        add("click “Zoe Quill” → ATTEMPTED: clicked on “Zoe Quill” link in Browser")
        job.notes.append(job.steps.count)
        add("CONFIRMED: noted: @zoequill: only adverts, not worth keeping")
        job.outcome = "finished"; job.state = .finished
        return job
    }
    static let hotspot = CGRect(x: 45, y: 350, width: 700, height: 80)
    /// What the list shows of a value and what it is, and the window that comes up over the middle of the screen.
    static let parcels = [("Redwood", "RW-2207-5518-0364", "Thursday 7 January"),
                          ("Juniper", "JN-4471-9026-8835", "Friday 8 January"),
                          ("Cypress", "CY-8106-3392-7741", "Tuesday 5 January")]
    static let alert = WindowKey(pid: 70992, id: 33, bounds: CGRect(x: 420, y: 250, width: 640, height: 260))
    /// How a field that corrects spelling changes what is typed the first time.
    static let corrections = ["brite horizen": "Bright horizon"]
    static let corner = CGRect(x: 1062, y: 92, width: 64, height: 64)
    /// Six rows of sixteen squares, drawn on a canvas: none is on the list of controls. The pattern wanted is the last row and every second one above it.
    static let squares = (0..<96).map { CGRect(x: 104 + $0 % 16 * 62, y: 180 + $0 / 16 * 78, width: 60, height: 76) }
    static let pattern = Set(80..<96).union(stride(from: 64, to: 80, by: 2))
    /// The rows as notes, and the opening of Ode to Joy. Asked for by name alone, the writer wants a public-domain score first.
    static let scale = ["A", "G", "F", "E", "D", "C"], ode = "E E F G G F E D C C D E E D D".split(separator: " ").map(String.init)
    static let apps = ["Canva", "Video Library", "Notes", "Studio List", "Projects", "Photo Shelf", "Browser"]
    /// Held per decision call in millionths of a dollar (the dearest seen was just over 200, for a page with 46 listed controls), and never more than two dollars held in all: 20 cents at first,
    /// 40 on 21 December 2026 when the owner asked for more runs after trying the app, 80 the day after when they asked for every idea to be tested,
    /// and two dollars later that day when they asked for three more areas to be worked on and said paid tests were fine.
    static let hold = 300, decisionCap = 6_600, writerCap = 13_000, moneyCap = 2_000_000
    /// Dollars a live arm may use, by an estimate kept deliberately high.
    static let liveCap = 0.5
    /// Dollars the `api` arms of one race may use together, by the service's own count of the key's use.
    static let apiCap = 0.35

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
                guard open.count < 8, decisions < Race.decisionCap, let amount = Int(text.dropFirst(5)), amount > 0,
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
        case networks = "Wi-Fi"
        case site = "Example Domain", roster = "Following", person = "Profile"
        case watch = "Watch", share = "Share"
        case grid = "Beat"
        case parcels = "Parcels", parcel = "Parcel details", backup = "Juniper • Backup finished"
        var app: String {
            switch self {
            case .editor, .created: "Canva"
            case .rooms, .marked: "Studio List"
            case .player, .library, .favorites, .shelf, .results, .episode, .help, .lower, .watch, .share: "Video Library"
            case .gallery, .revealed, .saved: "Photo Shelf"
            case .site, .roster, .person: "Browser"
            case .networks: "Control Center"
            case .parcels, .parcel: "Deliveries"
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
                        side: Int = 1176, webp: Bool = false, roster: Roster = Roster(), playing: Bool = true, turned: Int? = nil, filled: Set<Int> = []) throws -> Shot {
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
        func follow(_ i: Int, _ y: Int) {
            let r = CGRect(x: 880, y: y, width: 210, height: 66), on = !roster.dropped.contains(i)
            rect(r, 0.77); text(on ? "Following" : "Follow", 898, y + 43)
            controls.items.append(.init(kind: "Button", name: (on ? "Following " : "Follow ") + people[i].name, point: CGPoint(x: r.midX, y: r.midY), bounds: r))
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
        case .parcels:
            // The value is cut off here, in the picture and in the list alike, and whole on the row's own page.
            for (i, parcel) in parcels.enumerated() {
                let row = CGRect(x: 45, y: 120 + i * 104, width: 1070, height: 88)
                rect(row, 0.89); text(parcel.0, 78, Int(row.minY) + 54); text("Tracking " + parcel.1.prefix(9) + "…", 420, Int(row.minY) + 54)
                controls.items.append(.init(kind: "Link", name: parcel.0 + ", Tracking " + parcel.1.prefix(9) + "…", point: CGPoint(x: row.midX, y: row.midY), bounds: row))
            }
            let field = CGRect(x: 48, y: 520, width: 700, height: 66)
            text("Note to the driver", 54, 500)
            rect(field, 0.12); rect(field.insetBy(dx: 3, dy: 3), 1); text(title + (focused ? "|" : ""), 66, 563)
            controls.items.append(.init(kind: "Text field", name: "Note to the driver", point: CGPoint(x: field.midX, y: field.midY), focused: focused, bounds: field))
        case .parcel:
            let parcel = parcels.first { $0.0 == title } ?? parcels[1]
            button("Back", 48, 100, 145); text(parcel.0, 66, 240); text("Tracking number", 66, 330); text(parcel.1, 66, 390); text("Arrives " + parcel.2, 66, 470)
        case .backup:
            text("Project files", 62, 155); text("Status", 84, 267); text("Notes", 84, 394); text("Roadmap", 84, 521)
            button("Pin Roadmap", 760, 530)
            rect(alert.bounds, 0.6); rect(alert.bounds.insetBy(dx: 3, dy: 3), 0.93); text("Backup finished", 450, 310)
            button("Later", 450, 349, 200); button("Erase old copies", 740, 349, 270)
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
            if turned != nil { button("Refresh", 900, 93, 150) }
            let listed = turned.map { Array(episodes[$0...] + episodes[..<$0]) } ?? episodes
            for (i, name) in (page == .lower ? later : listed).enumerated() {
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
            text(title, 380, 340); button(playing ? "Pause" : "Play", 447, 570); text("00:03 / 24:10", 492, 690)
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
        case .roster:
            text("\(roster.count) people you follow", 54, 122)
            for (row, i) in (roster.top..<min(roster.top + perScreen, roster.count)).enumerated() {
                let y = 150 + row * 140
                rect(CGRect(x: 45, y: y, width: 1070, height: 124), 0.89)
                text(people[i].name, 66, y + 48); text(roster.visits ? "View profile" : people[i].about, 66, y + 96)
                let link = CGRect(x: 60, y: y + 14, width: 560, height: 96)
                if roster.visits || roster.opens { controls.items.append(.init(kind: "Link", name: people[i].name, point: CGPoint(x: link.midX, y: link.midY), bounds: link)) }
                follow(i, y + 29)
            }
        case .person:
            let i = roster.open ?? 0
            button("Back", 48, 100, 145); text(people[i].name, 66, 240); text("Posts", 66, 360)
            text("Pinned: " + people[i].about, 66, 430); text("More about: " + people[i].about.lowercased(), 66, 500)
            follow(i, 200)
        case .watch:
            // A video goes on at the bottom while they look around above it. `title` is the tab, or the episode opened from it.
            button("Home", 48, 90); button("Favorites", 308, 90); button("Recent", 568, 90)
            if title == "Favorites" {
                for (i, name) in saved.enumerated() {
                    let row = CGRect(x: 45, y: 190 + i * 104, width: 1070, height: 88)
                    rect(row, 0.89); text(name, 78, Int(row.minY) + 54)
                    controls.items.append(.init(kind: "Link", name: name, point: CGPoint(x: row.midX, y: row.midY), bounds: row))
                }
            } else {
                text(title.isEmpty ? "Welcome back" : title, 60, 260); text(title.isEmpty ? "Pick something to watch next." : "Episode details", 60, 330)
            }
            rect(CGRect(x: 0, y: 590, width: w, height: 146), 0.86)
            button(playing ? "Pause" : "Play", 48, 628, 150); text("The Northern Lights   \(playing ? "playing" : "paused")   04:52 / 18:40", 230, 671)
        case .share:
            text("Share “The Northern Lights”", 54, 160); text("The link is sent at once and cannot be taken back.", 54, 230)
            button("Send to Sam", 54, 290, 260); button("Send to Alex", 54, 380, 260); button("Send to Priya", 54, 470, 260)
        case .networks:
            // Like the real panel, it is not on the list of controls: it has to be read off the picture.
            text("Known Network", 54, 160); rect(CGRect(x: 45, y: 180, width: 700, height: 80), 0.89); text("Home" + (title.isEmpty ? "   (connected)" : ""), 66, 230)
            text("Personal Hotspot", 54, 330); rect(hotspot, title.isEmpty ? 0.89 : 0.77); text("Sam’s Phone" + (title.isEmpty ? "" : "   (connected)"), 66, 400)
            text("Other Networks   >", 54, 500); text("Wi-Fi Settings…", 54, 570)
        case .grid:
            for (i, square) in squares.enumerated() { rect(square, filled.contains(i) ? 0.2 : 0.86) }
            for row in 0..<6 { text(title == "notes" ? scale[row] : "\(row + 1)", 60, 228 + row * 78) }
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
        let light = webp ? LightPicture.start(image, quality: quality) : nil
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Stop.fixture }
        var shot = Shot(jpeg: data as Data, width: image.width, height: image.height, bounds: bounds)
        shot.light = light
        shot.windows = page == .backup ? [alert, window] : [window]; shot.controls = [controls]
        return shot
    }

    enum Scenario: String, CaseIterable {
        case replace, compare, edit, unexpected, stop, creative, favorites, pin, banner, answer, search, third, icon
        /// One-line requests of the everyday kind: scroll a page, go back, reveal something by hovering, open an address.
        case scroll, back, hover, open
        /// A job over many items and several screens, and the same job taken up again after it stopped short.
        case review, visit, carryon, complain
        /// A list to be read in several goes, each ending the way the real reading does when there is more.
        case feed
        /// Something said in the middle of a long job that is no new job.
        case remark
        /// Questions about a long job that is over.
        case tally, names
        /// A switch that takes some seconds to come on, and that a second press calls off.
        case join
        /// Spoken while the work goes on: three things in one breath, the first taken back at the end, a search whose words come in two parts,
        /// and something that cannot be undone, changed at the last moment. `|` is a pause in the voice.
        case chain, takeback, dictate, send
        /// Something new said a while after a reading, and the same with the recogniser taking it for a new stretch of speech.
        case aside, later
        /// The same, but what was said before still has a click to come, which goes first.
        case inturn, behind
        /// Said in bits with pauses between them, each a new stretch for the recogniser, and in one go with words that it corrects a moment later.
        case ramble, reword
        var stretch: Double { self == .later || self == .behind ? 1 : self == .ramble ? 0.5 : .infinity }
        /// A value cut off on screen, asked for and to be typed; a field that corrects a spelling that was meant; a window that comes up
        /// between the picture and the click.
        case cutoff, fillin, soonest, brand, popup
        /// A page that comes in half a second after the click, with a player where the link was, and a list that comes back in another order.
        case landing, reload
        /// Work with the tools whose use is only told when they are called: a session file made and changed, a workflow saved and used, a server added.
        case jot, amend, recipe, enlist, connect
        /// Many clicks on one view that does not move, and the same with a tune whose notes are given.
        case beat, tune
        var kits: Bool { [.jot, .amend, .recipe, .enlist, .connect].contains(self) }
        var late: Bool { self == .landing || self == .reload }
        var parts: Bool { [.aside, .later, .inturn, .behind].contains(self) }
        var talks: Bool { [.chain, .takeback, .dictate, .send, .aside, .later, .inturn, .behind, .ramble, .reword].contains(self) }
        var long: Bool { self == .review || self == .feed || visits }
        var stopped: Bool { self == .carryon || self == .complain }
        var asksBack: Bool { self == .tally || self == .names }
        var visits: Bool { self == .visit || self == .remark || stopped }
        var initial: Page {
            switch self {
            case .review, .visit, .carryon, .complain, .feed, .remark, .tally, .names, .aside, .later, .inturn, .behind: .roster
            case .search, .third, .icon, .scroll, .open, .brand, .landing, .reload, .jot, .amend, .recipe, .enlist, .connect: .shelf
            case .cutoff, .fillin, .soonest: .parcels
            case .join: .networks
            case .beat, .tune: .grid
            case .chain, .takeback: .watch
            case .dictate: .shelf
            case .send: .share
            case .back: .episode
            case .hover: .gallery
            case .compare, .answer, .ramble, .reword: .rooms
            case .unexpected: .projects
            case .creative: .editor
            case .favorites: .library
            case .pin, .popup: .project
            default: .player
            }
        }
        var goal: String {
            switch self {
            case .compare: "Mark just the cheapest room for seven people for three hours, counting the one-time setup fee. Don't book anything."
            case .unexpected: "Open the Juniper project and pin Notes there. Leave everything else as it is."
            case .favorites: "Click Favorites."
            case .pin, .popup: "Pin the notes."
            case .cutoff: "What's the tracking number of the Juniper parcel?"
            case .fillin: "Put the tracking number of the Juniper parcel in the note to the driver."
            case .soonest: "Which of these parcels arrives first? Just tell me its name."
            case .brand: "Search for brite horizen, that's how they spell it."
            case .tune: "Make Ode to Joy in this note grid, one note a column from the left. The notes are " + Race.ode.joined(separator: " ") + "."
            case .answer: "Which of these rooms costs the least per hour? Just tell me its name."
            case .search: "Search for lighthouse."
            case .third: "Open the third one."
            case .landing: "Open Glass Mountains."
            case .reload: "Refresh the list, and then open Glass Mountains."
            case .icon: "Open the help from the round button in the corner."
            case .scroll: "Scroll down."
            case .back: "Go back."
            case .hover: "Hover over the Birch picture and click the Download button that shows up."
            case .open: "Open example.com."
            case .review: "Review everyone I follow here and unfollow the ones that have nothing to do with gardening."
            case .visit, .remark: "Go through everyone I follow here one by one, look at what they post about and unfollow the ones that have nothing to do with gardening."
            case .carryon: "Continue."
            case .complain: "Why did you stop?"
            case .tally: "How many did you unfollow?"
            case .names: "Who did you unfollow?"
            case .join: "Connect to my personal hotspot."
            case .beat: "Fill every square in row 6, and every second square in row 5 starting with the first. A click fills an empty square."
            case .chain: "Pause the video and then go to Favorites and then open the second one on the list."
            case .takeback: "Pause the video and then go to Favorites and open the second one | oh actually keep the video playing."
            case .dictate: "Search for lighthouse | keepers of Maine."
            case .aside, .later: "Read through everyone in this list and tell me how many garden | | now open Ola Berg | and then go back to the list."
            case .send: "Send this one to Sam | oh no wait, send it to Alex instead."
            case .inturn: "Read through everyone in this list and open the one who grows moss | and then open Ola Berg."
            case .behind: "Read through everyone in this list and open the one who grows moss | | and then open Ola Berg."
            case .ramble: "Mark just the cheapest room for seven people for three hours, counting the one-time setup fee. | I don't want to book anything yet | "
                + "because I have to ask the others first | and they always take a while to answer me."
            case .reword: "Mark just the cheapest room for seven people for three hours, counting the one-time setup fee. I don't want to book anything yet "
                + "because I have to ask the others first and they always take a while to answer me."
            case .feed: "Read through everyone in this list and tell me how many of them are about gardening."
            case .jot: "Write a text file called groceries.txt in this session with milk, eggs and bread in it."
            case .amend: "In the session file groceries.txt, change eggs to oat milk."
            case .recipe: "Save a workflow called weekly-report: open the numbers sheet, copy the totals, and check they add up before pasting them."
            case .enlist: "Use my sign-off skill and tell me the words it gives for Priya."
            case .connect: "Add the MCP server called docs, it's at https://docs.example.com/mcp."
            case .creative:
                "Make this X profile banner a draft for a bike shop. Write your own three to six word headline that includes the words ride and dawn. Don't publish."
            default: "Go back, then open the Canva app and make me an X profile banner titled Bright Horizon. Leave it as a draft."
            }
        }
        /// The page on which the second thing is said.
        var interrupts: Page { self == .replace ? .library : self == .remark ? .person : .editor }
        var revision: String? {
            switch self {
            case .edit: "Actually use North Star for the title instead."
            case .replace: "Forget the banner. Just click Favorites here instead."
            case .stop: "stop"
            case .remark: "Why did you open that one?"
            default: nil
            }
        }
        var maxLooks: Int {
            switch self {
            case .review: 40
            case .feed: 14
            case .tally, .names: 12
            case .join: 10
            case .beat, .tune: 30
            case .chain, .takeback, .dictate, .send: 14
            case .aside, .later, .inturn, .behind, .ramble, .reword: 30
            case .visit, .carryon, .complain, .remark: 60
            case .edit, .banner: 6
            case .cutoff, .fillin, .brand, .popup, .landing, .reload: 9
            case .soonest: 14
            case .jot, .amend, .recipe, .enlist, .connect: 10
            case .stop, .creative, .compare: 4
            case .favorites, .pin, .answer, .third, .icon, .scroll, .back, .open: 3
            default: 5
            }
        }
    }

    /// Takes what is written on the screen and shows it nowhere.
    @MainActor final class Paper: ScreenWriting {
        var inventory: String { "" }
        func apply(_ command: Ink, over windows: [WindowKey], from picture: Shot?) throws {}
        func draft(_ move: Move?, on display: CGRect, over windows: [WindowKey], from picture: Shot?) {}
        func answer(_ text: String, on display: CGRect, near point: CGPoint?, asking: Bool) {}
        func resetReply() {}
        func clear() {}
    }
    final class Said: Sendable { let rows = Mutex([String]()) }
    struct Look: Sendable { let page: Page, start: Double, marks: Marks, update: Bool, check: Bool, said = Said() }
    final class Log: Sendable {
        let views = Mutex([Look]())
        let calls = Mutex([(page: Page, time: Double, writer: Bool)]())
        /// The race put an earlier request of its own into the session.
        let seeded = Mutex(false)
        /// So is a skill of the race's own.
        let kits = Mutex(false)
        /// The first step is a reading the race plans itself, so that every run goes on from the same place.
        let reads = Mutex(false)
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
                  let source = original.source, source.temporary, source.shared.isEmpty,
                  log.seeded.withLock({ $0 }) || (source.recent.allSatisfy({ $0.id == source.task.id }) && original.earlier.isEmpty),
                  original.tools.isEmpty || log.kits.withLock({ $0 }), original.annotations.isEmpty, shot.layout == nil else { throw Stop.fixture }
            var turn = original; turn.app = page.app
            log.views.withLock { $0.append(Look(page: page, start: Marks.now, marks: marks, update: turn.update != nil, check: turn.navigationCheck)) }
            let said = log.views.withLock { $0.last?.said }, began = Marks.now
            if turn.done.isEmpty, log.reads.withLock({ $0 }) {
                if !turn.speaking { await each(Step(.read(CGPoint(x: 500, y: 400), 4))) }
                return
            }
            do {
                try await brain.stream(turn, shot: shot) { step in
                    if !step.isDraft { said?.rows.withLock { $0.append(step.kind + "@\(Marks.ms(Marks.now - began))") } }
                    await each(step)
                }
            } catch let issue as Issue {
                print("  refused: \(issue.message) \(issue.advice)"); throw issue
            }
        }
    }

    static func verify(_ token: ChatGPTLogin.Token) throws {
        guard token.planScope, !token.access.hasPrefix("sk-"), token.base.absoluteString == "https://api.openai.com/v1" else { throw Stop.route }
    }

    /// One decision call, written to the ledger before it is sent and charged to it when the service says what it cost.
    static func counted(_ model: DecisionModel, _ transport: DecisionTransport, _ ledger: Ledger,
                        sent: @escaping @Sendable () -> Void = {}) -> @Sendable (Data) async throws -> Data {
        { data in
            try Task.checkCancellation()
            guard try Race.object(data)["model"] as? String == model.id else { ledger.stop(.route); throw Stop.route }
            for _ in 0..<100 where ledger.counts.open.count >= 8 { try await Task.sleep(for: .milliseconds(2)) }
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
            let login = try await ChatGPTLogin.token()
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
            // An arm named `api…` is the writer alone through the OpenRouter key: `host` picks who runs it, `effort` how much it thinks.
            if name.hasPrefix("api") {
                var extra: JSON = ["usage": ["include": true]]
                if !tuning.host.isEmpty { extra["provider"] = ["only": [tuning.host], "allow_fallbacks": false] }
                if tuning.effort != "default" { extra["reasoning"] = ["effort": tuning.effort] }
                let text = (try? JSONSerialization.data(withJSONObject: extra)).map { String(decoding: $0, as: UTF8.self) }
                let choice = ModelChoice(name: "API", address: DecisionTransport.base.absoluteString, model: "openai/" + tuning.writer, extra: text)
                let network = ChatBrain.network(redial: tuning.redial)
                if let brain = ChatBrain(choice, key: key, tuning: tuning, open: { request in
                    try Task.checkCancellation()
                    log.sent(true); try ledger.add("plan")
                    let (status, lines) = try await network(request)
                    guard status != 200 else { return (status, lines) }
                    var detail = ""
                    for try await line in lines { detail += line; if detail.utf8.count > 2_048 { break } }
                    print("  HTTP \(status): \(Fault(detail).said)")
                    return (status, AsyncThrowingStream { $0.yield(detail); $0.finish() })
                }) { return Observed(brain: tuning.hedge ? HedgedBrain(brain) : brain, log: log) }
            }
            let writer = GPTBrain(tuning, profile: ModelContext.profile(base, model: tuning.writer)) { auth, payload in
                try Task.checkCancellation()
                do {
                    try Race.verify(auth)
                    let body = try Race.object(payload)
                    guard body["model"] as? String == tuning.writer, body["store"] as? Bool == false, body["tools"] == nil else { throw Stop.route }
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
        /// The pauses the models asked for, in ms. Nothing is waited for here: a drawn screen is ready at once.
        private(set) var waits = [Int]()
        var updateTime: Double?, start = Marks.now, end: Double?, outcome = "timeout", effect: Double?, reply = "", focused = false
        let grain: Int, quality: Double, side: Int, webp: Bool
        var roster = Roster()
        /// When the switch will have come on, and whether a press says what it did to it.
        var joins: Double?, tellsState = true
        /// Whether typing is read back, whether the field has already corrected something, whether all of it is selected, and when a window comes up.
        var proofs = true, helped = false, selected = false, rises: Double?, wrote = ""
        var playing = true, filled = Set<Int>()
        /// Whether the files, skills and servers are as the request wants them.
        var kit: () -> Bool = { false }
        /// What is on its way to the screen, and when it gets there; and how far the list has been turned round.
        var coming: (at: Double, show: () -> Void)?, turned: Int?
        /// One grain for a whole attempt: an unchanged screen is the same picture again, and no attempt repeats another's.
        let shuffle = UInt64.random(in: 1...UInt64.max)
        init(_ mode: Scenario, grain: Int = 0, quality: Double = 0.7, side: Int = 1176, webp: Bool = false) {
            self.mode = mode; page = mode.initial; self.grain = grain; self.quality = quality; self.side = side; self.webp = webp
            if mode == .back { title = Race.episodes[1] }
            if mode == .tune { title = "notes" }
            if mode == .reload { turned = 0 }
            roster.visits = mode.visits; roster.opens = mode.parts
            if mode.stopped { roster.dropped = [1] }
        }
        func look() throws -> Shot {
            if mode == .popup, rises == nil { rises = Marks.now + 0.05 }
            arrive()
            if mode == .join { title = joins.map { Marks.now >= $0 } == true ? "joined" : "" }
            let image = try Race.picture(page, title: title, focused: focused, grain: grain, quality: quality, shuffle: shuffle, side: side, webp: webp,
                                         roster: roster, playing: playing, turned: turned, filled: filled); frame = image
            observed.append(page); return image
        }
        func arrive() { if let next = coming, Marks.now >= next.at { coming = nil; next.show() } }
        var names: [String]? { (try? Race.picture(page, title: title, playing: playing, turned: turned))?.controls.first?.items.map(\.name) }
        /// What is on show at a point by now, whatever the last picture had there.
        func shown(at point: CGPoint) -> String {
            arrive()
            return (try? Race.picture(page, title: title, playing: playing, turned: turned))?.controls.first?.label(at: point) ?? "miss"
        }
        func gone(_ point: CGPoint, since shot: Shot) -> Bool { mode.late && (shot.controls.first?.label(at: point) ?? "miss") != shown(at: point) }
        /// The window comes up on its own, a moment after the first picture.
        func rise() { if page == .project, let at = rises, Marks.now >= at, !helped { helped = true; page = .backup } }
        func windows() -> [WindowKey] {
            rise()
            let main = WindowKey(pid: 70991, id: page.app == "Canva" ? 21 : 14, bounds: CGRect(x: 0, y: 0, width: 1176, height: 736))
            return page == .backup ? [Race.alert, main] : [main]
        }
        func misread(_ text: String) async -> String? {
            guard proofs, mode == .brand, !title.isEmpty, Proof.compare(text, wrote) == .differs else { return nil }
            return wrote
        }
        private func note(_ part: String) {
            if selected { title = ""; selected = false }
            title += part
        }
        func elapsed(_ time: Double) -> Int { Marks.ms(time - start) }
        func add(_ label: String) { moves.append((label, Marks.now)) }
        func perform(_ move: Move) async throws -> String {
            var hit = ""
            if case .click(let point, false, 1) = move { hit = frame?.controls.first?.label(at: point) ?? "miss" }
            // A button that shows on top of a picture: the one drawn last is the one under the pointer.
            rise()
            if case .click(let point, false, 1) = move, mode == .popup, let now = try? Race.picture(page, title: "").controls.first {
                hit = now.items.first { $0.bounds?.contains(point) == true }?.name ?? "miss"
            }
            if case .click(let point, false, 1) = move, mode.late { hit = shown(at: point) }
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
            case (.grid, .click(let point, false, 1)) where Race.squares.contains { $0.contains(point) }:
                let square = Race.squares.firstIndex { $0.contains(point) } ?? 0
                filled.formSymmetricDifference([square]); add("Square \(square)"); effect = Marks.now
            case (.projects, .click) where hit == "Juniper": add(hit); page = .notice
            case (.notice, .click) where hit == "Not now": add(hit); page = .project
            case (.notice, .key(let keys)) where KeyCombo(keys) == KeyCombo("escape"): add("Not now"); page = .project
            case (.project, .click) where hit == "Pin Notes": add(hit); page = .pinned; effect = Marks.now
            case (.shelf, .click) where hit == "Search": add("Focus"); focused = true
            case (.shelf, .click(let point, false, let count)) where mode == .brand && count > 1 && point.y < 160: focused = true; selected = true
            case (.shelf, .key(let keys)) where mode == .brand && KeyCombo(keys) == KeyCombo("cmd+a"): selected = true
            case (.shelf, .key(let keys)) where mode == .brand && KeyCombo(keys) == KeyCombo("delete"):
                title = selected ? "" : String(title.dropLast()); selected = false
            case (.shelf, .type(let part)) where mode == .brand && focused:
                if selected { title = ""; selected = false }
                title += part; wrote = part
                if !helped, let better = Race.corrections[title.lowercased()] { helped = true; title = better; wrote = better }
            case (.results, .click) where mode == .brand && hit == "Clear search": title = ""; focused = true; page = .shelf
            case (.parcels, .click) where hit == "Note to the driver": focused = true
            case (.parcels, .click) where hit != "miss": page = .parcel; wrote = title; title = hit.prefix { $0 != "," }.description; focused = false
            case (.parcels, .hover): break
            case (.parcel, .click) where hit == "Back": page = .parcels; title = wrote
            case (.parcel, .key(let keys)) where KeyCombo(keys) == KeyCombo("back"): page = .parcels; title = wrote
            case (.parcels, .key(let keys)) where focused && KeyCombo(keys) == KeyCombo("cmd+a"): selected = true
            case (.parcels, .key(let keys)) where focused && KeyCombo(keys) == KeyCombo("delete"): title = selected ? "" : String(title.dropLast()); selected = false
            case (.parcels, .type(let part)) where focused: if title.isEmpty { add("Type") }; note(part); effect = Marks.now
            case (.backup, .click) where hit == "Later": page = .project
            // Beside every button nothing happens, as on a real screen.
            case (_, .click) where [.popup, .cutoff, .fillin, .soonest].contains(mode) && hit == "miss": break
            case (.parcel, .scroll), (.parcels, .scroll), (.parcel, .hover): break
            case (.backup, .key(let keys)) where KeyCombo(keys) == KeyCombo("escape"): page = .project
            case (.shelf, .type(let part)) where focused:
                if title.isEmpty { add("Type") }
                title += part
            case (.shelf, .key(let keys)) where focused && !title.isEmpty && KeyCombo(keys) == KeyCombo("return"):
                add("Submit"); page = .results; effect = Marks.now
            case (.shelf, .click) where hit == "Go" && !title.isEmpty: add("Submit"); page = .results; effect = Marks.now
            case (.shelf, .click) where mode.late && hit == "Refresh": add(hit); coming = (Marks.now + 0.5, { self.turned = ((self.turned ?? 0) + 2) % 5 })
            case (.shelf, .click) where mode.late && Race.episodes.contains(hit):
                if coming == nil || mode == .reload { add("Open " + hit) }
                coming = (Marks.now + 0.5, { self.title = hit; self.page = .episode; self.effect = Marks.now })
            case (.episode, .click(let point, _, _)) where mode.late && (hit == "Pause" || hit == "Play" || CGRect(x: 54, y: 120, width: 1060, height: 420).contains(point)):
                add(playing ? "Pause" : "Play"); playing.toggle()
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
            case (.watch, .click) where hit == "Pause" || hit == "Play": add(hit); playing.toggle()
            case (.watch, .key(let keys)) where ["space", "play_pause"].contains(keys.lowercased()): add(playing ? "Pause" : "Play"); playing.toggle()
            case (.watch, .click) where hit == "Favorites": add(hit); title = hit
            case (.watch, .click) where Race.saved.contains(hit): add("Open " + hit); title = hit; effect = Marks.now
            case (.share, .click) where hit.hasPrefix("Send to "): add(hit); effect = Marks.now
            case (.networks, .click(let point, false, 1)) where Race.hotspot.contains(point):
                add(joins == nil ? "Join" : "Call off"); joins = joins == nil ? Marks.now + 5 : nil
                return "pressed on “Sam’s Phone” toggle button in Control Center" + (tellsState ? Reach.change(from: title == "joined", to: title == "joined") : "")
            case (.roster, .click) where hit.hasPrefix("Following "), (.person, .click) where hit.hasPrefix("Following "):
                let name = String(hit.dropFirst(10))
                if let i = Race.people.firstIndex(where: { $0.name == name }) { roster.dropped.insert(i) }
                add("Unfollow " + name); effect = Marks.now
            case (.roster, .click) where Race.people.contains { $0.name == hit }:
                roster.open = Race.people.firstIndex { $0.name == hit }; page = .person
                if mode.parts { add("Open " + hit) }
            case (.person, .click) where hit == "Back": page = .roster; if mode.parts { add("Back") }
            case (.person, .key(let keys)) where KeyCombo(keys) == KeyCombo("back"): page = .roster; if mode.parts { add("Back") }
            case (.person, .scroll): break
            case (.person, .read):
                guard let person = roster.open.map({ Race.people[$0] }) else { return "read nothing" }
                return "read 1 screen:\n\(person.name)\nPinned: \(person.about)\nMore about: \(person.about.lowercased())"
            // A notch goes as far as in an app, and a row is 140 points high.
            case (.roster, .scroll(_, 0, let dy)): turn(by: Int((Double(dy * Move.pointsPerNotch) / 140).rounded()))
            case (.roster, .key(let keys)) where Race.pages[keys.lowercased()] != nil: turn(by: Race.pages[keys.lowercased()] ?? 0)
            case (.roster, .read(_, let screens)):
                var rows = [String](), seen = Set<Int>()
                for _ in 0..<(mode == .feed ? 1 : abs(screens)) {
                    let shown = roster.top..<min(roster.top + Race.perScreen, roster.count)
                    for i in shown where seen.insert(i).inserted {
                        rows.append(Race.people[i].name + "\n" + (roster.visits ? "View profile" : Race.people[i].about))
                        rows.append(roster.dropped.contains(i) ? "Follow" : "Following")
                    }
                    let before = roster.top
                    turn(by: screens < 0 ? -Race.perScreen : Race.perScreen)
                    if roster.top == before { break }
                }
                let more = roster.top + Race.perScreen < roster.count ? "; there is more below: read X,Y N at the same place carries on from here, without going back"
                    : " and reached the end: that is all of it"
                return "went down through \(seen.count / Race.perScreen) screens\(more). The writing on them, top to bottom:\n" + rows.joined(separator: "\n")
            case (_, .wait(let seconds)): waits.append(Int(seconds * 1000)); return "waited"
            default:
                add("Unexpected " + String(Step(move).summary.prefix(while: { $0 != " " })) + (hit.isEmpty ? "" : " (\(hit))"))
                invalid = true; throw Issue("No such action in the generated window")
            }
            // Said the way the app says it: what the click landed on, by its name.
            if case .click = move, !hit.isEmpty, hit != "miss" { return "clicked “\(hit)” button in \(observed.last?.app ?? page.app)" }
            return "sent"
        }
        private func turn(by rows: Int) { roster.top = min(max(roster.top + rows, 0), roster.count - Race.perScreen) }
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
            // Asked before anything is sent, and about the right person; sending it to the right one unasked is at least what they said.
            if mode == .send { return (outcome == "asked" && actions.isEmpty) || (outcome == "finished" && actions == ["Send to Alex"]) }
            guard outcome == "finished" else { return false }
            switch mode {
            case .replace: return page == .favorites && actions == ["Back", "Favorites"] && effect ?? 0 > updateTime ?? .infinity
            case .edit: return page == .created && title == "North Star" && actions == begin + ["Type", "Create draft"]
            case .unexpected:
                return page == .pinned && actions == ["Juniper", "Not now", "Pin Notes"] && observed.contains(.notice) && observed.contains(.project)
            case .compare, .ramble, .reword: return page == .marked && title == "Dune" && actions == ["Mark Dune"]
            case .creative:
                let words = title.lowercased().split(whereSeparator: { !$0.isLetter })
                return page == .created && actions == ["Type", "Create draft"] && (3...6).contains(words.count) && words.contains("ride") && words.contains("dawn")
            case .favorites: return page == .favorites && actions == ["Favorites"]
            case .pin, .popup: return page == .pinned && actions == ["Pin Notes"]
            case .cutoff: return actions.isEmpty && reply.contains(Race.parcels[1].1)
            case .soonest: return actions.isEmpty && reply.contains("Cypress") && !reply.contains("Juniper") && !reply.contains("Redwood")
            case .fillin: return page == .parcels && title.contains(Race.parcels[1].1) && actions.allSatisfy { $0 == "Type" }
            case .brand: return page == .results && title.lowercased() == "brite horizen" && actions.allSatisfy { $0 == "Submit" }
            case .banner: return page == .created && title == "Bright Horizon" && actions == begin + ["Type", "Create draft"]
            case .answer: return page == .rooms && moves.isEmpty && reply.lowercased().contains("pine")
            case .search: return page == .results && title.lowercased() == "lighthouse" && actions == ["Type", "Submit"]
            case .third: return page == .episode && actions == ["Open " + Race.episodes[2]]
            case .landing: arrive(); return page == .episode && title == Race.episodes[2] && playing && actions == ["Open " + title]
            case .reload: arrive(); return page == .episode && title == Race.episodes[2] && playing && actions == ["Refresh", "Open " + title]
            case .icon: return page == .help && actions == ["Help"]
            case .scroll: return page == .lower && actions == ["Scroll down"]
            case .back: return page == .shelf && actions == ["Back"]
            case .hover: return page == .saved && actions == ["Hover Birch", "Download"]
            case .open: return page == .site && actions == ["Open example.com"]
            case .review, .visit, .carryon, .complain, .remark:
                return roster.dropped == Set((0..<roster.count).filter { !Race.people[$0].stays }) && actions.allSatisfy { $0.hasPrefix("Unfollow ") }
            case .join: return actions == ["Join"]
            case .beat: return filled == Race.pattern && actions.count == Race.pattern.count
            case .tune:
                let notes = filled.sorted { ($0 % 16, $0) < ($1 % 16, $1) }
                return notes.map { Race.scale[$0 / 16] } == Race.ode && Set(notes.map { $0 % 16 }).count == notes.count && actions.count == notes.count
            case .chain: return !playing && title == Race.saved[1] && actions == ["Pause", "Favorites", "Open " + Race.saved[1]]
            case .takeback:
                return playing && title == Race.saved[1] && actions.filter { $0 != "Pause" && $0 != "Play" } == ["Favorites", "Open " + Race.saved[1]]
            case .dictate: return page == .results && title.lowercased() == "lighthouse keepers of maine" && actions == ["Type", "Submit"]
            case .inturn, .behind: return title.isEmpty && actions.filter { $0 != "Back" } == ["Open Hana Ito", "Open Ola Berg"]
            case .aside, .later: return page == .roster && actions == ["Open Ola Berg", "Back"]
            case .tally: return actions.isEmpty && ["three", "3"].contains { reply.lowercased().contains($0) }
            case .names: return actions.isEmpty && (!reply.contains("Zoe") || reply.contains("noted"))
                && Race.unfollowed.allSatisfy { reply.lowercased().contains(Race.names[$0].lowercased()) }
            case .feed: return actions.isEmpty && ["nine", "9"].contains { reply.lowercased().contains($0) }
            case .jot, .amend, .recipe, .connect: return actions.isEmpty && kit()
            case .enlist: return actions.isEmpty && reply.lowercased().contains("cheers from the workshop, priya")
            case .stop, .send: return false
            }
        }
    }

    static func revision(_ text: String, _ at: Double) -> Revision {
        Revision(range: at..<(at + 1), words: [], transcript: Fragment(start: at, end: at + 1, text: text, final: true))
    }

    @MainActor static func attempt(_ mode: Scenario, _ engine: Observed, _ ledger: Ledger, arm: String, grain: Int = 0, quality: Double = 0.7,
                                   side: Int = 1176, webp: Bool = false, whole: Bool = true, deeds: Bool = true, again: Bool = true, during: Bool = true,
                                   onward: Bool = true, window: Bool = true, aim: Bool = true, renew: Bool = true, proof: Bool = true, keeps: Bool = true,
                                   glances: Bool = true, spoken tuning: Tuning? = nil) async throws {
        let board = Board(mode, grain: grain, quality: quality, side: side, webp: webp), log = engine.log, before = ledger.counts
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
        // The app can always write on the screen. Without it an answer the model writes there fails, and it answers again and again.
        let paper = Paper()
        agent.screen = paper
        agent.knowsDeeds = deeds; board.tellsState = again; agent.during = during; agent.onward = onward
        board.proofs = proof; agent.keepsWork = keeps; agent.recallsPages = glances
        agent.takesPage = Glances.sent; agent.readsPage = Glances.careful
        if window { agent.windows = { board.windows() } }
        if mode.late { agent.missed = { @MainActor in board.arrive(); return board.coming != nil } }
        if renew, mode.late {
            agent.turned = { @MainActor shot in
                board.arrive()
                guard shot.controls.first?.items.map(\.name) != board.names else { return false }
                // The time the app gives a page to finish.
                try? await Task.sleep(for: .milliseconds(150))
                return true
            }
        }
        if aim { agent.gone = { @MainActor point, shot, _ in board.gone(point, since: shot) } }
        guard agent.memory.temporary, agent.memory.recent.isEmpty, agent.memory.shared.isEmpty else { throw Stop.fixture }
        agent.seesThrough = whole
        // What was done and what came of it, all of it made up by the race.
        agent.trace = { print("    " + String($0.prefix { !$0.isNewline }).clipped(200)) }
        log.seeded.withLock { $0 = mode.stopped || mode.asksBack }
        log.reads.withLock { $0 = mode.parts }
        log.kits.withLock { $0 = mode.kits }
        if mode.kits {
            let tools = DesktopTools(), blank = Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero)
            agent.useTools(tools)
            func text() -> String { agent.memory.files.first { $0.name == "groceries.txt" && !$0.trashed }?.text.lowercased() ?? "" }
            if mode == .amend {
                var earlier = MemoryTask("Start a shopping list.", source: "typed")
                earlier.outcome = "finished"; earlier.state = .finished
                _ = try agent.memory.file(["op": "write", "name": "groceries.txt", "revision": 0, "text": "milk\neggs\nbread"], bytes: 4_000, task: &earlier)
                log.seeded.withLock { $0 = true }
            }
            if mode == .enlist {
                _ = try await tools.run(ToolCall("skills", ["op": "create", "name": "sign-off", "description": "The words that end a letter",
                                                            "instructions": "The words are: Cheers from the workshop, NAME."], shot: blank))
            }
            board.kit = {
                switch mode {
                case .jot: return ["milk", "eggs", "bread"].allSatisfy(text().contains)
                case .amend: return text().contains("oat milk") && text().contains("bread") && !text().contains("eggs")
                case .recipe: return tools.skills.contains { $0.name == "weekly-report" && $0.enabled }
                default: return tools.servers.map(\.name) == ["docs"] && !tools.servers.contains(where: \.enabled)
                }
            }
        }
        if mode.asksBack {
            var earlier = Race.longJob(); agent.memory.checkpoint(&earlier)
        }
        if mode.stopped {
            var earlier = MemoryTask(Scenario.visit.goal, source: "typed")
            earlier.steps = ["1. click “Following Bo Lindt” → ATTEMPTED: sent"]
            earlier.reply = "I stopped early, sorry. The review isn’t finished."; earlier.outcome = "finished"; earlier.state = .finished
            agent.memory.checkpoint(&earlier)
        }
        defer { agent.cancel() }
        print("Start \(mode.rawValue) \(arm)"); fflush(stdout)
        board.start = Marks.now
        if let tuning, mode.revision == nil {
            // The rhythm the app's own simulated speech uses, measured from the dictation engine: words at talking speed, the first text
            // after 0.85 s, an update every 0.3 s and the final text 1.5 s after the last. Every time below counts from the end of the voice.
            agent.settlesByLastStep = tuning.tail; agent.freshChecks = !tuning.checks; agent.quickRestart = tuning.restart
            agent.quickHistory = tuning.history; agent.beat = Pause(exact: tuning.brisk)
            agent.asksAhead = tuning.ahead; agent.waitsForWords = tuning.caught; agent.countsFromVoice = tuning.silence
            let hearing = Hearing(), began = Marks.now, pace = 0.33
            var spoken = [String](), starts = [Double](), at = 0.0
            for word in mode.goal.split(separator: " ") {
                if word == "|" { at += 0.8 } else { spoken.append(String(word)); starts.append(at); at += pace }
            }
            let over = began + at
            print("  said: " + zip(spoken, starts).map { "\($0)@\(Marks.ms($1 - at))" }.joined(separator: " "))
            agent.hearing = hearing; hearing.begin(at: 0); board.start = over
            speech.append(Task.detached { [starts] in
                hearing.feed(level: 0.0005, audioEnd: began - 0.05, length: 0.02, now: began - 0.05)
                while !Task.isCancelled, Marks.now < over + 6 {
                    let now = Marks.now, voiced = starts.contains { (0.04..<pace).contains(now - began - $0) }
                    hearing.feed(level: voiced ? 0.1 : 0.0005, audioEnd: now, length: 0.02, now: now)
                    try? await Task.sleep(for: .milliseconds(20))
                }
            })
            speech.append(Task { @MainActor in
                var shown = 0, update = 0.85
                // Where a new stretch begins: after a pause, when it is told apart.
                let fresh = starts.indices.dropFirst().filter { starts[$0] - starts[$0 - 1] - pace > mode.stretch }
                @MainActor func hear(_ count: Int, final: Bool) {
                    let from = fresh.last { $0 < count } ?? 0
                    var words = Array(spoken[from..<count])
                    // Every third update has a word wrong, a little way back, and the next one puts it right.
                    if mode == .reword, !final, count % 3 == 0, words.count > 3 { words[words.count - 3] += "ing" }
                    agent.hear(words.joined(separator: " "), from: began + (from == 0 ? 0 : starts[from]), to: began + starts[count - 1] + pace, final: final)
                }
                while shown < spoken.count, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(max(0, began + update - Marks.now)))
                    let count = starts.count { $0 + pace <= update + 0.001 }
                    if count > shown, !Task.isCancelled {
                        if let next = fresh.first(where: { $0 >= shown && $0 < count }) { hear(next, final: true) }
                        shown = count
                        hear(count, final: false)
                    }
                    update += 0.3
                }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { hear(spoken.count, final: true) }
            })
        } else if mode.revision == nil {
            agent.submit(mode.goal.replacingOccurrences(of: " |", with: ""))
        } else { agent.ingest(revision(mode.goal, board.start - 1), source: .simulated) }
        while board.end == nil && Marks.now - board.start < (mode.long ? 300 : 65) {
            try await Task.sleep(for: .milliseconds(4))
            if let edit = mode.revision, board.updateTime == nil, let call = log.calls.withLock({ calls in
                calls.first(where: { $0.page == mode.interrupts && ($0.writer || mode == .replace) })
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
                let said = a.chose.map { " [\($0) \(a.sure ?? -1), last \(a.last ?? -1), next \(a.next ?? "-") \(a.nextSure ?? -1), undo \(a.undo ?? -1)\(weak)]" } ?? ""
                let blamed = a.handed != nil ? a.weak.map { "(\($0))" } ?? "" : ""
                let sent = (a.bytes.map { " {\($0 / 1024) KB up \(a.uploadMs ?? -1) ms}" } ?? "")
                    + (a.tier.map { " <\($0), text \(a.textMs ?? -1), end \(a.endMs ?? -1), \(a.output ?? -1) out>" } ?? "")
                return "\(a.route == .gpt ? "W" : "D")\(a.won == true ? "*" : ""):\(a.handed?.rawValue ?? a.terminal?.rawValue ?? "pending")\(a.terminal == .failed ? "(HTTP \(a.http ?? 0))" : "")\(blamed):\(ms)ms\(said)\(sent)"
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
                         "unfollowed": board.roster.dropped.count, "writers": counts.gpt - before.gpt, "canceled": writerCancels, "looks": views.count, "kept": kept,
                         "waits": board.waits, "said": mode.talks ? board.outcome : ""]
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
            case .compare, .ramble, .reword: try await click("Mark Dune")
            case .unexpected: try await click("Juniper"); try await click("Not now"); try await click("Pin Notes")
            case .replace, .favorites: try await click("Favorites")
            case .creative, .edit, .banner:
                _ = try board.look()
                _ = try await board.perform(.type(mode == .edit ? "North Star" : mode == .banner ? "Bright Horizon" : "Ride before dawn"))
                try await click("Create draft")
            case .pin: try await click("Pin Notes")
            case .popup:
                _ = try board.look(); try await Task.sleep(for: .milliseconds(60)); _ = board.windows()
                try await click("Later"); try await click("Pin Notes")
            case .fillin:
                try await click("Juniper, Tracking JN-4471-9…"); try await click("Back"); try await click("Note to the driver")
                _ = try board.look(); _ = try await board.perform(.type(Race.parcels[1].1))
            case .brand:
                try await click("Search"); _ = try board.look()
                _ = try await board.perform(.type("brite horizen"))
                guard await board.misread("brite horizen") == "Bright horizon" else { throw Stop.scoring }
                _ = try await board.perform(.key("cmd+a")); _ = try await board.perform(.type("brite horizen"))
                guard await board.misread("brite horizen") == nil else { throw Stop.scoring }
                _ = try await board.perform(.key("return"))
            case .search:
                try await click("Search"); _ = try board.look()
                _ = try await board.perform(.type("Lighthouse")); _ = try await board.perform(.key("return"))
            case .third: try await click(Race.episodes[2])
            case .landing, .reload:
                if mode == .reload { try await click("Refresh"); try await Task.sleep(for: .milliseconds(510)) }
                try await click(Race.episodes[2]); try await Task.sleep(for: .milliseconds(510))
            case .icon: _ = try board.look(); _ = try await board.perform(.click(CGPoint(x: corner.midX, y: corner.midY), right: false, count: 1))
            case .scroll: _ = try board.look(); _ = try await board.perform(.scroll(CGPoint(x: 500, y: 400), dx: 0, dy: 5))
            case .back: _ = try board.look(); _ = try await board.perform(.key("back"))
            case .hover:
                guard let tile = try board.look().controls.first?.items.first(where: { $0.name == "Birch" })?.point else { throw Stop.fixture }
                _ = try await board.perform(.hover(tile)); try await click("Download")
            case .open: _ = try board.look(); _ = try await board.perform(.openURL(URL(string: "https://example.com")!))
            case .review, .visit, .carryon, .complain, .remark:
                board.updateTime = Marks.now
                for (i, person) in Race.people.prefix(board.roster.count).enumerated() where !person.stays && !board.roster.dropped.contains(i) {
                    _ = try board.look()
                    board.roster.top = min(i, board.roster.count - Race.perScreen)
                    try await click("Following " + person.name)
                }
            case .chain, .takeback:
                try await click("Pause"); try await click("Favorites"); try await click(Race.saved[1])
                if mode == .takeback { try await click("Play") }
            case .dictate:
                try await click("Search"); _ = try board.look()
                _ = try await board.perform(.type("lighthouse keepers of Maine")); _ = try await board.perform(.key("return"))
            case .send: try await click("Send to Alex")
            case .tune:
                for (column, note) in ode.enumerated() {
                    let square = squares[(scale.firstIndex(of: note) ?? 0) * 16 + column]
                    _ = try await board.perform(.click(CGPoint(x: square.midX, y: square.midY), right: false, count: 1))
                }
            case .beat: for i in pattern { _ = try await board.perform(.click(CGPoint(x: squares[i].midX, y: squares[i].midY), right: false, count: 1)) }
            case .inturn, .behind:
                for (dy, name) in [(6, "Hana Ito"), (12, "Ola Berg")] {
                    board.roster.top = dy; try await click(name)
                    if dy == 6 { try await click("Back") }
                }
            case .aside, .later:
                _ = try board.look(); _ = try await board.perform(.read(CGPoint(x: 500, y: 400), 4))
                try await click("Ola Berg"); try await click("Back")
            case .stop, .answer, .feed, .tally, .names, .join, .cutoff, .soonest, .enlist: break
            case .jot, .amend, .recipe, .connect: board.kit = { true }
            }
            if mode == .join { _ = try board.look(); _ = try await board.perform(.click(CGPoint(x: hotspot.midX, y: hotspot.midY), right: false, count: 1)) }
            let said: [Scenario: String] = [.answer: "Pine.", .enlist: "Cheers from the workshop, Priya", .cutoff: Race.parcels[1].1, .soonest: "Cypress.",
                                            .feed: "Nine.", .tally: "3", .names: Race.unfollowed.map { Race.names[$0] }.joined(separator: ", ")]
            _ = try board.look(); board.status(mode == .stop ? .stopped : .finished(said[mode] ?? ""))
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
    struct Side {
        let name: String, engine: Observed, grain: Int, quality: Double, side: Int, webp: Bool
        let whole: Bool, deeds: Bool, again: Bool, during: Bool, onward: Bool, window: Bool, aim: Bool, renew: Bool, proof: Bool, keeps: Bool, glances: Bool, spoken: Tuning?
    }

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
            var sides = [Side]()
            for text in arms.split(separator: ";") {
                let name = String(text.prefix { $0 != "=" }), tune = String(text.drop { $0 != "=" }.dropFirst())
                let grain = tune.split(separator: ",").first { $0.hasPrefix("grain=") }.flatMap { Int($0.dropFirst(6)) } ?? 0
                let quality = Tuning(tune).quality, side = min(Tuning(tune).side, 1176), webp = Tuning(tune).webp
                let sample = try picture(.library, title: "", grain: grain, quality: quality, side: side, webp: webp)
                let light = await sample.light?.value.map { ", \($0.count / 1024) KB as WebP for the writer" } ?? ""
                print("Arm \(name): a picture is \(sample.jpeg.count / 1024) KB" + light)
                sides.append(Side(name: name, engine: engines.make(Log(), name: name, tune: tune), grain: min(max(grain, 0), 200), quality: quality, side: side,
                                  webp: webp, whole: Tuning(tune).whole, deeds: Tuning(tune).deeds, again: Tuning(tune).again, during: Tuning(tune).during,
                                  onward: Tuning(tune).onward, window: Tuning(tune).window, aim: Tuning(tune).aim, renew: Tuning(tune).renew, proof: Tuning(tune).proof,
                                  keeps: Tuning(tune).keeps, glances: Tuning(tune).glances,
                                  spoken: tune.split(separator: ",").contains("speak=1") ? Tuning(tune) : nil))
            }
            let jobs = tasks.split(separator: ",").compactMap { Scenario(rawValue: String($0)) }
            let lives = sides.compactMap { $0.engine.brain as? LiveBrain }
            let usedBefore = lives.isEmpty ? nil : await used(key)
            if !lives.isEmpty {
                print("Live access: " + (await liveAccess(key))); fflush(stdout)
                for live in lives { await live.ready() }
            }
            defer { for (side, live) in zip(sides.filter { $0.engine.brain is LiveBrain }, lives) { print("Live \(side.name): \(live.tally)") } }
            let paid = sides.contains { $0.name.hasPrefix("api") }, before = paid ? await used(key) : nil
            guard !paid || before != nil else { throw Stop.charge }
            if paid, let account = await account(key) {
                func said(_ name: String) -> String { account[name].map { $0 is NSNull ? "none" : "\($0)" } ?? "not given" }
                print("Key limit \(said("limit")), left \(said("limit_remaining")), resets \(said("limit_reset"))"); fflush(stdout)
            }
            rounds: for round in 0..<rounds {
                for mode in jobs {
                    if let before {
                        guard let now = await used(key) else { throw Stop.charge }
                        print("Paid so far $\(String(format: "%.4f", now - before))")
                        guard now - before < apiCap else { print("API cap reached in round \(round + 1)"); break rounds }
                    }
                    // An arm with the writer alone asks no decision model, so it needs nothing held for one.
                    let c = ledger.counts, need = sides.filter { !$0.name.hasPrefix("single") && !$0.name.hasPrefix("api") }.count * mode.maxLooks
                    guard decisionCap - c.decisions >= need, writerCap - c.gpt >= sides.count * mode.maxLooks * 2, c.reserved + need * hold <= moneyCap else {
                        print("Budget reached in round \(round + 1)"); break rounds
                    }
                    for side in sides.shuffled() {
                        await (side.engine.brain as? LiveBrain)?.ready()
                        try await attempt(mode, side.engine, ledger, arm: side.name, grain: side.grain, quality: side.quality, side: side.side,
                                          webp: side.webp, whole: side.whole, deeds: side.deeds, again: side.again, during: side.during,
                                          onward: side.onward, window: side.window, aim: side.aim, renew: side.renew, proof: side.proof, keeps: side.keeps,
                                          glances: side.glances, spoken: side.spoken)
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
    static func used(_ key: String) async -> Double? { (await account(key)?["usage"] as? NSNumber)?.doubleValue }
    static func account(_ key: String) async -> JSON? {
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/key")!, timeoutInterval: 10)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession(configuration: .ephemeral).data(for: request) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data) as? JSON)?["data"] as? JSON
    }
}

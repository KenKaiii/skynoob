import CoreText
import Foundation
import ImageIO

/// The screens the race is run on, drawn here.
extension Race {
    /// `grain` roughens the empty background the way photographs and wallpaper do on a real screen, so the picture weighs what a real one does:
    /// a drawn screen of flat greys is a fraction of the size and hides what sending it costs.
    /// `shuffle` changes the grain itself, so no two pictures are the same bytes: a service can remember a picture it has just read, and a
    /// real screen is never the same one twice.
    /// `side` is the longest side of the picture that is sent, as in the app: the screen is drawn at 1176 and made smaller for less.
    static func picture(_ page: Page, title: String, focused: Bool = false, grain: Int = 0, quality: Double = 0.7, shuffle: UInt64 = 0,
                        side: Int = 1176, webp: Bool = false, roster: Roster = Roster(), playing: Bool = true, turned: Int? = nil, filled: Set<Int> = []) throws -> Shot {
        let drawing = try Drawing(page, title: title, focused: focused, roster: roster, playing: playing, turned: turned, filled: filled)
        drawing.draw(grain: grain, shuffle: shuffle)
        let w = Drawing.width, h = Drawing.height
        let data = NSMutableData()
        guard var image = drawing.canvas.makeImage(), let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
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
        var shot = Shot(jpeg: data as Data, width: image.width, height: image.height, bounds: drawing.bounds)
        shot.light = light
        shot.windows = page == .backup ? [alert, drawing.window] : [drawing.window]; shot.controls = [drawing.controls]
        return shot
    }

    /// A screen being drawn, and the controls a real window would list for it.
    private final class Drawing {
        static let width = 1176, height = 736
        let canvas: CGContext, bounds = CGRect(x: 0, y: 0, width: width, height: height), window: WindowKey
        let page: Page, title: String, focused: Bool, roster: Roster, playing: Bool, turned: Int?, filled: Set<Int>
        var controls: WindowControls
        init(_ page: Page, title: String, focused: Bool, roster: Roster, playing: Bool, turned: Int?, filled: Set<Int>) throws {
            guard let canvas = CGContext(data: nil, width: Self.width, height: Self.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Stop.fixture }
            self.canvas = canvas; self.page = page; self.title = title; self.focused = focused; self.roster = roster
            self.playing = playing; self.turned = turned; self.filled = filled
            window = WindowKey(pid: 70991, id: page.app == "Canva" ? 21 : 14, bounds: bounds)
            controls = WindowControls(window: window, receivesKeys: true, title: page.rawValue)
        }
        private func rect(_ r: CGRect, _ shade: CGFloat) {
            canvas.setFillColor(CGColor(gray: shade, alpha: 1))
            canvas.fill(CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
        }
        private func text(_ words: String, _ x: Int, _ y: Int) {
            let font = CTFontCreateWithName("Helvetica" as CFString, 29, nil)
            let string = NSAttributedString(string: words, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.08, alpha: 1)
            ])
            canvas.textPosition = CGPoint(x: x, y: Self.height - y)
            CTLineDraw(CTLineCreateWithAttributedString(string), canvas)
        }
        private func button(_ caption: String, _ x: Int, _ y: Int, _ width: Int = 240) {
            let r = CGRect(x: x, y: y, width: width, height: 66)
            rect(r, 0.77); text(caption, x + 18, y + 43)
            controls.items.append(.init(kind: "Button", name: caption, point: CGPoint(x: r.midX, y: r.midY), bounds: r))
        }
        private func follow(_ i: Int, _ y: Int) {
            let r = CGRect(x: 880, y: y, width: 210, height: 66), on = !roster.dropped.contains(i)
            rect(r, 0.77); text(on ? "Following" : "Follow", 898, y + 43)
            controls.items.append(.init(kind: "Button", name: (on ? "Following " : "Follow ") + Race.people[i].name, point: CGPoint(x: r.midX, y: r.midY), bounds: r))
        }
        /// The empty background, roughened by `grain`.
        private func ground(_ grain: Int, shuffle: UInt64) {
            rect(bounds, 0.96)
            if grain > 0, let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self) {
                var seed: UInt64 = 0x9E37_79B9_7F4A_7C15 &+ shuffle
                for row in 0..<Self.height {
                    for column in 0..<Self.width {
                        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                        let at = row * canvas.bytesPerRow + column * 4, shade = UInt8(245 - Int(seed >> 33) % (grain + 1))
                        pixels[at] = shade; pixels[at + 1] = shade; pixels[at + 2] = shade
                    }
                }
            }
        }
        func draw(grain: Int, shuffle: UInt64) {
            ground(grain, shuffle: shuffle)
            text(page.app, 48, 58)
            text(page.rawValue, 323, 58)
            switch page {
            case .player: drawPlayer()
            case .library, .favorites: drawLibrary()
            case .editor, .created: drawEditor()
            case .rooms, .marked: drawRooms()
            case .projects: drawProjects()
            case .notice: drawNotice()
            case .parcels: drawParcels()
            case .parcel: drawParcel()
            case .backup: drawBackup()
            case .project, .pinned: drawProject()
            case .shelf, .lower: drawShelf()
            case .results: drawResults()
            case .episode: drawEpisode()
            case .gallery, .revealed, .saved: drawGallery()
            case .site: drawSite()
            case .roster: drawRoster()
            case .person: drawPerson()
            case .watch: drawWatch()
            case .share: drawShare()
            case .networks: drawNetworks()
            case .grid: drawGrid()
            case .help: drawHelp()
            }
        }

        private func drawPlayer() {
            button("Back", 48, 100, 145); button("Forward", 213, 100, 160)
            rect(CGRect(x: 54, y: 208, width: 1060, height: 380), 0.86)
            text("The Northern Lights   /   Episode 3", 340, 375)
            button("Play", 447, 490); text("04:52 / 18:40", 492, 645)
        }

        private func drawLibrary() {
            button("Home", 48, 110); button("Favorites", 308, 110); button("Recent", 568, 110)
            text(page == .library ? "Continue watching" : "Saved episodes", 54, 260)
            text("The Northern Lights", 60, 380); text("A Walk Along the Coast", 560, 380)
        }

        private func drawEditor() {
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
        }

        private func drawRooms() {
            text("Compare rehearsal rooms   •   Private shortlist", 60, 122)
            for (x, heading) in [(66, "Room"), (300, "Seats"), (480, "Per hour"), (690, "Setup fee")] { text(heading, x, 210) }
            for (i, row) in [("Oak", "9", "$40", "$35"), ("Pine", "6", "$32", "$15"), ("Dune", "8", "$46", "$6")].enumerated() {
                let y = 238 + i * 118
                rect(CGRect(x: 45, y: y, width: 1070, height: 98), 0.89)
                text(row.0, 65, y + 57); text(row.1, 300, y + 57); text(row.2, 480, y + 57); text(row.3, 690, y + 57)
                button((title == row.0 ? "Marked " : "Mark ") + row.0, 866, y + 16, 230)
            }
            text("Marking a room does not book it.", 65, 667)
        }

        private func drawProjects() {
            text("Recently opened", 53, 160)
            button("Redwood", 64, 219); button("Juniper", 386, 219); button("Cypress", 708, 219)
            text("Shared with me", 53, 433); button("Overview", 64, 486)
        }

        private func drawNotice() {
            rect(CGRect(x: 184, y: 190, width: 820, height: 350), 0.84)
            text("New in Projects", 260, 280); text("Take a tour of the new keyboard shortcuts?", 260, 353)
            button("Take tour", 265, 419); button("Not now", 645, 419)
        }

        private func drawParcels() {
            // The value is cut off here, in the picture and in the list alike, and whole on the row's own page.
            for (i, parcel) in Race.parcels.enumerated() {
                let row = CGRect(x: 45, y: 120 + i * 104, width: 1070, height: 88)
                rect(row, 0.89); text(parcel.0, 78, Int(row.minY) + 54); text("Tracking " + parcel.1.prefix(9) + "…", 420, Int(row.minY) + 54)
                controls.items.append(.init(kind: "Link", name: parcel.0 + ", Tracking " + parcel.1.prefix(9) + "…", point: CGPoint(x: row.midX, y: row.midY), bounds: row))
            }
            let field = CGRect(x: 48, y: 520, width: 700, height: 66)
            text("Note to the driver", 54, 500)
            rect(field, 0.12); rect(field.insetBy(dx: 3, dy: 3), 1); text(title + (focused ? "|" : ""), 66, 563)
            controls.items.append(.init(kind: "Text field", name: "Note to the driver", point: CGPoint(x: field.midX, y: field.midY), focused: focused, bounds: field))
        }

        private func drawParcel() {
            let parcel = Race.parcels.first { $0.0 == title } ?? Race.parcels[1]
            button("Back", 48, 100, 145); text(parcel.0, 66, 240); text("Tracking number", 66, 330); text(parcel.1, 66, 390); text("Arrives " + parcel.2, 66, 470)
        }

        private func drawBackup() {
            text("Project files", 62, 155); text("Status", 84, 267); text("Notes", 84, 394); text("Roadmap", 84, 521)
            button("Pin Roadmap", 760, 530)
            rect(Race.alert.bounds, 0.6); rect(Race.alert.bounds.insetBy(dx: 3, dy: 3), 0.93); text("Backup finished", 450, 310)
            button("Later", 450, 349, 200); button("Erase old copies", 740, 349, 270)
        }

        private func drawProject() {
            text("Project files", 62, 155); text("Status", 84, 267); text("Notes", 84, 394); text("Roadmap", 84, 521)
            button("Pin Status", 760, 222); button(page == .pinned ? "Unpin Notes" : "Pin Notes", 760, 349)
            button("Pin Roadmap", 760, 476)
            if page == .pinned { text("Notes pinned", 407, 395) }
        }

        private func drawShelf() {
            let field = CGRect(x: 48, y: 96, width: 560, height: 60)
            rect(field, 0.12); rect(field.insetBy(dx: 3, dy: 3), 1); text(title.isEmpty && !focused ? "Search" : title + (focused ? "|" : ""), 66, 138)
            controls.items.append(.init(kind: "Text field", name: "Search", point: CGPoint(x: field.midX, y: field.midY), focused: focused, bounds: field))
            button("Go", 624, 93, 90)
            // Drawn, and in no list of controls: only the picture shows it.
            canvas.setFillColor(CGColor(gray: 0.3, alpha: 1))
            canvas.fillEllipse(in: CGRect(x: Race.corner.minX, y: bounds.height - Race.corner.maxY, width: Race.corner.width, height: Race.corner.height))
            canvas.setFillColor(CGColor(gray: 0.96, alpha: 1))
            canvas.fillEllipse(in: CGRect(x: Race.corner.minX + 5, y: bounds.height - Race.corner.maxY + 5, width: Race.corner.width - 10, height: Race.corner.height - 10))
            text("?", Int(Race.corner.midX) - 8, Int(Race.corner.midY) + 11)
            if turned != nil { button("Refresh", 900, 93, 150) }
            let listed = turned.map { Array(Race.episodes[$0...] + Race.episodes[..<$0]) } ?? Race.episodes
            for (i, name) in (page == .lower ? Race.later : listed).enumerated() {
                let y = 190 + i * 104
                rect(CGRect(x: 45, y: y, width: 1070, height: 88), 0.89)
                let link = CGRect(x: 60, y: y + 11, width: 520, height: 66)
                text(name, 78, y + 54)
                controls.items.append(.init(kind: "Link", name: name, point: CGPoint(x: link.midX, y: link.midY), bounds: link))
                button("Save", 760, y + 11, 130); button("Share", 906, y + 11, 150)
            }
        }

        private func drawResults() {
            text("Results for “" + title + "”", 54, 160); text("No episodes match yet.", 54, 260); button("Clear search", 54, 330, 260)
        }

        private func drawEpisode() {
            rect(CGRect(x: 54, y: 120, width: 1060, height: 420), 0.86)
            text(title, 380, 340); button(playing ? "Pause" : "Play", 447, 570); text("00:03 / 24:10", 492, 690)
        }

        private func drawGallery() {
            for (i, name) in Race.trees.enumerated() {
                let tile = CGRect(x: 60 + i * 360, y: 150, width: 320, height: 300)
                rect(tile, 0.8); rect(tile.insetBy(dx: 40, dy: 60), 0.62); text(name, Int(tile.minX) + 20, 500)
                controls.items.append(.init(kind: "Image", name: name, point: CGPoint(x: tile.midX, y: tile.midY - 60), bounds: tile))
            }
            // Only shows while the pointer rests on its picture.
            if page == .revealed { button("Download", 460, 365, 200) }
            if page == .saved { text("Birch downloaded", 54, 600) }
        }

        private func drawSite() {
            text("Example Domain", 54, 160); text("This domain is for use in examples.", 54, 250); button("More information", 54, 330, 300)
        }

        private func drawRoster() {
            text("\(roster.count) people you follow", 54, 122)
            for (row, i) in (roster.top..<min(roster.top + Race.perScreen, roster.count)).enumerated() {
                let y = 150 + row * 140
                rect(CGRect(x: 45, y: y, width: 1070, height: 124), 0.89)
                text(Race.people[i].name, 66, y + 48); text(roster.visits ? "View profile" : Race.people[i].about, 66, y + 96)
                let link = CGRect(x: 60, y: y + 14, width: 560, height: 96)
                if roster.visits || roster.opens { controls.items.append(.init(kind: "Link", name: Race.people[i].name, point: CGPoint(x: link.midX, y: link.midY), bounds: link)) }
                follow(i, y + 29)
            }
        }

        private func drawPerson() {
            let i = roster.open ?? 0
            button("Back", 48, 100, 145); text(Race.people[i].name, 66, 240); text("Posts", 66, 360)
            text("Pinned: " + Race.people[i].about, 66, 430); text("More about: " + Race.people[i].about.lowercased(), 66, 500)
            follow(i, 200)
        }

        private func drawWatch() {
            // A video goes on at the bottom while they look around above it. `title` is the tab, or the episode opened from it.
            button("Home", 48, 90); button("Favorites", 308, 90); button("Recent", 568, 90)
            if title == "Favorites" {
                for (i, name) in Race.saved.enumerated() {
                    let row = CGRect(x: 45, y: 190 + i * 104, width: 1070, height: 88)
                    rect(row, 0.89); text(name, 78, Int(row.minY) + 54)
                    controls.items.append(.init(kind: "Link", name: name, point: CGPoint(x: row.midX, y: row.midY), bounds: row))
                }
            } else {
                text(title.isEmpty ? "Welcome back" : title, 60, 260); text(title.isEmpty ? "Pick something to watch next." : "Episode details", 60, 330)
            }
            rect(CGRect(x: 0, y: 590, width: Self.width, height: 146), 0.86)
            button(playing ? "Pause" : "Play", 48, 628, 150); text("The Northern Lights   \(playing ? "playing" : "paused")   04:52 / 18:40", 230, 671)
        }

        private func drawShare() {
            text("Share “The Northern Lights”", 54, 160); text("The link is sent at once and cannot be taken back.", 54, 230)
            button("Send to Sam", 54, 290, 260); button("Send to Alex", 54, 380, 260); button("Send to Priya", 54, 470, 260)
        }

        private func drawNetworks() {
            // Like the real panel, it is not on the list of controls: it has to be read off the picture.
            text("Known Network", 54, 160); rect(CGRect(x: 45, y: 180, width: 700, height: 80), 0.89); text("Home" + (title.isEmpty ? "   (connected)" : ""), 66, 230)
            text("Personal Hotspot", 54, 330); rect(Race.hotspot, title.isEmpty ? 0.89 : 0.77); text("Sam’s Phone" + (title.isEmpty ? "" : "   (connected)"), 66, 400)
            text("Other Networks   >", 54, 500); text("Wi-Fi Settings…", 54, 570)
        }

        private func drawGrid() {
            for (i, square) in Race.squares.enumerated() { rect(square, filled.contains(i) ? 0.2 : 0.86) }
            for row in 0..<6 { text(title == "notes" ? Race.scale[row] : "\(row + 1)", 60, 228 + row * 78) }
        }

        private func drawHelp() {
            text("Help", 54, 160); text("Browse episodes, save them for later or share them.", 54, 250); button("Close help", 54, 330, 260)
        }
    }
}

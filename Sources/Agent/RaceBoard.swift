import Foundation

/// The window that exists only in memory: what each move does to it, and whether the job came out right.
extension Race {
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
            if !early(move, hit), let said = try other(move, hit) { return said }
            // Said the way the app says it: what the click landed on, by its name.
            if case .click = move, !hit.isEmpty, hit != "miss" { return "clicked “\(hit)” button in \(observed.last?.app ?? page.app)" }
            return "sent"
        }
        /// Players, banners, rooms, projects, searches by name and parcels. False when the move is for none of them.
        private func early(_ move: Move, _ hit: String) -> Bool {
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
            default: return false
            }
            return true
        }
        /// The other screens. A string is what the step reports in place of the usual words.
        private func other(_ move: Move, _ hit: String) throws -> String? {
            switch (page, move) {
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
            return nil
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
}

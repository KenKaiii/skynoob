import AppKit
import Synchronization
import Testing
@testable import Agent

struct VisualDesktopTests {
    func screen() throws -> Screen {
        let box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let key = WindowKey(pid: 2, id: 3, bounds: box)
        let context = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 1600,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var screen = Screen("Trial", [])
        screen.key = key
        screen.sight = Sight(key: key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [], image: context.makeImage(), windows: [key], display: 3)
        return screen
    }
    let click = VisualStep(input: .click, point: CGPoint(x: 100, y: 110), label: "Tools", expected: .appears("Options"), finishes: true)
    @Test func taggedClickAndStalePixels() async throws {
        let screen = try screen()
        for allowed in [false, true] {
            let events = Mutex([CGEventType]())
            let desktop = VisualDesktop(io: .init(read: { screen.sight }, matches: { _, _, _ in allowed }, safe: { _, _ in true }, post: { event, pid in
                #expect(pid == screen.key?.pid)
                #expect(event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag)
                events.withLock { $0.append(event.type) }
            }))
            do { try await desktop.perform(.interact(click), on: screen.permitted(.interact(click))); #expect(allowed) }
            catch { #expect(!allowed) }
            #expect(events.withLock { $0 } == (allowed ? [.mouseMoved, .leftMouseDown, .leftMouseUp] : []))
        }
    }
    @Test func lostFocusReleasesDrag() async throws {
        let screen = try screen()
        let events = Mutex([CGEventType]())
        let desktop = VisualDesktop(io: .init(read: { screen.sight }, matches: { _, _, _ in true }, safe: { _, _ in
            !events.withLock { $0.contains(.leftMouseDragged) }
        }, post: { event, pid in
            #expect(pid == screen.key?.pid)
            events.withLock { $0.append(event.type) }
        }))
        let drag = VisualStep(input: .drag(CGPoint(x: 160, y: 200)), point: click.point, label: "flag", expected: .moved, finishes: true)
        await #expect(throws: Issue.self) { try await desktop.perform(.interact(drag), on: screen.permitted(.interact(drag))) }
        #expect(events.withLock { $0 } == [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp])
    }
    @Test func unrelatedAnimationAndStaleEvidence() throws {
        let old = try #require(try screen().sight)
        func after(_ text: String, _ time: Double) -> Sight {
            Sight(key: old.key, scale: 1, time: time, blocks: [Block(text: text, bounds: old.key.bounds)], tiles: [42], windows: old.windows, display: 3)
        }
        let sent = old.time + 1
        #expect(!after("Options", sent).proves(click, after: old, sent: sent))
        #expect(!after("Clock", sent+1).proves(click, after: old, sent: sent))
        #expect(after("Options", sent+1).proves(click, after: old, sent: sent))
    }
}

extension VisualDesktopTests {
    @Test func websiteRequiresNewBrowserFrameAndExactHost() async throws {
        let screen = try screen()
        let url = try #require(URL(string: "https://www.example.org/"))
        let browser = URL(fileURLWithPath: "/Browser.app")
        let state = Mutex(false)
        let key = WindowKey(pid: 10, id: 3, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        @Sendable func page(_ address: String, _ y: Int = 60) -> Sight {
            let line = Block(text: address, bounds: CGRect(x: 150, y: y, width: 140, height: 20))
            return Sight(key: key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [line], tiles: [], windows: [key])
        }
        #expect(!page("example.org.evil.org").showsAddress(url))
        #expect(!page("example.org", 240).showsAddress(url))
        #expect(!page("http://example.org").showsAddress(url))
        let driver = VisualDesktop(io: .init(read: { state.withLock { $0 } ? page("example.org") : screen.sight },
            matches: { _, _, _ in false }, safe: { _, _ in false }, post: { _, _ in Issue.record("Unexpected input") },
            open: { destination in state.withLock { $0 = destination == url }; return browser }, application: { _ in browser }))
        try await driver.perform(.visit(url), on: screen.permitted(.visit(url)))
        #expect(try await driver.verify(after: screen) == url.absoluteString)
    }
}

extension VisualDesktopTests {
    @Test func dragsNeedNoEditGrantOrLabelScreening() throws {
        let screen = try screen()
        let window = try #require(screen.sight?.frontWindow)
        func item(_ name: String, _ x: Int) -> ReferenceHit {
            let c = VisibleReference.Candidate(role: "AXImage", name: name, bounds: CGRect(x: x, y: 100, width: 20, height: 20))
            return ReferenceHit(target: c, point: c.center, window: window)
        }
        func policy(_ destination: String, _ final: Bool = true) -> Authorization {
            let drag = VisualStep(input: .drag(item(destination, 210).point), point: click.point, label: "Tile", expected: .moved, finishes: false,
                                  assessed: .drag, binding: screen.observation, targetID: 1, destinationHit: item(destination, 210),
                                  goal: "Move tile", referenceHit: item("Tile", 90))
            return Authorization.decide(drag, request: "Move tile", screen: screen, final: final)
        }
        #expect(policy("Shelf") == .automatic)
        #expect(policy("Shelf", false) == .review)
        #expect(policy("Trash") == .automatic)
        #expect(policy("Password") == .automatic)
    }
}

extension VisualDesktopTests {
    @Test func scrollEvidenceFollowsRequestedColumnAndDirection() {
        let key = WindowKey(pid: 2, id: 5, bounds: CGRect(x: 0, y: 0, width: 1600, height: 900))
        func frame(_ time: Double, x: Int, dy: Int) -> Sight {
            let rows = (1...4).map { i in Block(text: "Row \(i)", bounds: CGRect(x: x, y: 300 + 40*i + dy, width: 220, height: 24)) }
            return Sight(key: key, scale: 2, time: time, blocks: rows, tiles: [], windows: [key])
        }
        let step = VisualStep(input: .scroll(down: true), point: CGPoint(x: 200, y: 442), label: "Page", expected: .scrolled, finishes: true)
        let old = frame(1, x: 10, dy: 0)
        #expect(frame(3, x: 10, dy: -140).proves(step, after: old, sent: 2))
        #expect(!frame(3, x: 10, dy: 140).proves(step, after: old, sent: 2))
        #expect(!frame(3, x: 900, dy: -140).proves(step, after: frame(1, x: 900, dy: 0), sent: 2))
    }
}

extension VisualDesktopTests {
    @Test func segmentRequiresMovedSelectionNotJustAlignedLabels() throws {
        let key = WindowKey(pid: 7, id: 3, bounds: CGRect(x: 0, y: 0, width: 420, height: 250))
        let rows = ["Inbox", "Archive", "Junk"].enumerated().map { index, label in
            Block(text: label, bounds: CGRect(x: 75 + 90*index, y: 20, width: 60, height: 14))
        }
        func frame(_ indices: [Int], time: Double = 3) throws -> Sight {
            let c = try #require(CGContext(data: nil, width: 420, height: 250, bitsPerComponent: 8, bytesPerRow: 1680,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.setFillColor(gray: 0.2, alpha: 1); c.fill(key.bounds)
            c.setFillColor(gray: 0.5, alpha: 1)
            for i in indices { c.fill(CGRect(x: 67 + 90*i, y: 209, width: 76, height: 28)) }
            return Sight(key: key, scale: 1, time: time, blocks: rows, tiles: [], image: c.makeImage(), title: "Mailbox", windows: [key])
        }
        let old = try frame([0], time: 1)
        let step = VisualStep(input: .click, point: old.blocks[1].center, label: "Archive", expected: .selected, finishes: false)
        #expect(try frame([]).segmentedSelection(in: key) == nil)
        #expect(try !frame([0, 1]).proves(step, after: old, sent: 2))
        #expect(try !frame([2]).proves(step, after: old, sent: 2))
        #expect(try frame([1]).proves(step, after: old, sent: 2))
    }
}

private struct RejectUnrelatedView: AgentModel {
    func decide(_ context: AgentContext) throws -> Proposal { throw PlanningFailure.unavailable }
    func inspect(_ image: CGImage, name: String, point: CGPoint) -> Bool { false }
    func compare(before: CGImage, after: CGImage, step: VisualStep) -> Assessment { .uncertain }
    func supports(goal: String, content: CGImage, visible: [String]) -> Bool {
        #expect(visible.isEmpty)
        #expect(goal == "Where can I measure distance?")
        #expect(content.height == 170)
        return false
    }
}

extension VisualDesktopTests {
    @Test func matchingTabTitleIsNotProofOfInferredGoal() async throws {
        var base = try screen()
        base.sight?.title = "Start"
        let page = base
        let changed = Mutex(false)
        let step = VisualStep(input: .click, point: click.point, label: "Compass", expected: .selected, finishes: true, goal: "Where can I measure distance?")
        let driver = VisualDesktop(io: .init(read: {
            guard let old = page.sight, changed.withLock({ $0 }) else { return page.sight }
            return Sight(key: old.key, scale: old.scale, time: ProcessInfo.processInfo.systemUptime,
                         blocks: [], tiles: [], image: old.image, title: "Compass", windows: old.windows, display: old.display)
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, pid in
            #expect(pid == page.key?.pid)
            if event.type == .leftMouseUp { changed.withLock { $0 = true } }
        }), model: RejectUnrelatedView())
        try await driver.perform(.interact(step), on: page.permitted(.interact(step)))
        #expect(try await driver.assess(after: page, action: .interact(step)) == .uncertain)
    }
}

extension VisualDesktopTests {
    @Test func namedDropdownNeedsNewMenuAtTheCorrectControl() async throws {
        var page = try screen()
        let base = try #require(page.sight)
        let row = Block(text: "Display Mode", bounds: CGRect(x: 20, y: 140, width: 90, height: 18))
        let old = Sight(key: base.key, scale: 1, time: 1, blocks: [row], tiles: [], image: base.image, windows: base.windows)
        let planner = Planner(model: ModelProbe(assessment: .menu) { $0.decision("menu", 1) }, inventory: { _ in ControlScene() })
        page.sight = old
        let request = "Could you open the Display Mode drop-down menu?"
        #expect(try await planner.next(request, screen: page, final: false) == [.clarify])
        guard case .interact(let step) = try await planner.next(request, screen: page).first else { Issue.record("Expected dropdown"); return }
        #expect(step.point == row.center && step.expected == .menu && !step.finishes)
        #expect(Authorization.decide(step, request: request, screen: page, final: true) == .automatic)
        #expect(Authorization.decide(step, request: request, screen: page, final: false) == .review)
        func after(_ pid: pid_t, x: Int = 10, time: Double = 3) -> Sight {
            let menu = WindowKey(pid: pid, id: 21, bounds: CGRect(x: x, y: 132, width: 140, height: 88))
            let choice = Block(text: "Standard", bounds: CGRect(x: x+10, y: 170, width: 72, height: 18))
            return Sight(key: base.key, scale: 1, time: time, blocks: [row, choice], tiles: [], windows: [menu] + old.windows)
        }
        #expect(after(2).proves(step, after: old, sent: 2))
        #expect(!after(9).proves(step, after: old, sent: 2))
        #expect(!after(2, x: 230).proves(step, after: old, sent: 2))
        #expect(!after(2, time: 2).proves(step, after: old, sent: 2))
    }
}

extension VisualDesktopTests {
    @MainActor @Test func exactListItemBeatsUnrelatedToolbarWithRealOCR() async throws {
        let image = NSImage(size: CGSize(width: 1100, height: 660), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.black]
            for (i, tab) in ["Profiles", "Devices", "Calculator"].enumerated() {
                (tab as NSString).draw(at: CGPoint(x: 80 + 240*i, y: 520), withAttributes: style)
            }
            for (i, row) in ["Cameras", "Displays", "Scanners"].enumerated() {
                (row as NSString).draw(at: CGPoint(x: 60, y: 350 - 48*i), withAttributes: style)
            }
            return true
        }
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let key = WindowKey(pid: 4, id: 33, bounds: CGRect(x: 0, y: 0, width: 550, height: 330))
        var view = try Perception.analyze(cg, key: key, time: ProcessInfo.processInfo.systemUptime, windows: [key], display: 33)
        view.title = "Devices"
        var page = Screen("Utility", [])
        page.sight = view
        for command in ["Click Cameras.", "Could you click on the Cameras please?", "Select Scanners"] {
            let target = command.contains("Scanners") ? "Scanners" : "Cameras"
            let row = try #require(view.blocks.first { $0.text == target })
            let planner = Planner(model: ModelProbe { c in
                let id = try #require(c.entries.first(where: { entry in
                    if case .item(let item) = entry.source { return item.name == target }
                    return false
                })?.id)
                return c.decision("navigate", id)
            }, inventory: { _ in ControlScene() })
            #expect(try await planner.next(command, screen: page, final: false) == [.clarify])
            guard case .interact(let step) = try await planner.next(command, screen: page).first else { Issue.record("Missing row click"); return }
            #expect(step.input == .click && step.point == row.center && step.label == target)
            #expect(Authorization.decide(step, request: command, screen: page, final: true) == .automatic)
            #expect(Authorization.decide(step, request: "Click something", screen: page, final: true) == .blocked)
        }
    }
}

extension VisualDesktopTests {
    @MainActor @Test(arguments: [NSControl.ControlSize.regular, .small])
    func nativePopupPairWithArrowOCR(_ size: NSControl.ControlSize) async throws {
        _ = NSApplication.shared
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 580, height: 350))
        root.appearance = NSAppearance(named: .aqua)
        for x in [81, 369] {
            let button = NSPopUpButton(frame: CGRect(x: x, y: 168, width: 89, height: 22), pullsDown: false)
            button.controlSize = size
            button.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: size))
            button.addItems(withTitles: ["Perceptual", "Relative"])
            root.addSubview(button)
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1160, pixelsHigh: 700, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = root.frame.size
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill(); root.bounds.fill()
        root.displayIgnoringOpacity(root.bounds, in: context)
        NSGraphicsContext.restoreGraphicsState()
        let key = WindowKey(pid: 4, id: 33, bounds: root.bounds)
        let view = try Perception.analyze(#require(rep.cgImage), key: key, time: 1, windows: [key], display: 33)
        var page = Screen("Trial", [])
        page.sight = view
        let rows = view.blocks.filter { $0.text.lowercased().hasPrefix("perceptual") || view.hasPopupArrows($0) }.sorted { $0.center.x < $1.center.x }
        #expect(rows.count == 2, "OCR: \(view.blocks.map(\.text))")
        for (index, row) in rows.enumerated() {
            let planner = Planner(model: ModelProbe(assessment: .menu) { c in
                let id = try #require(c.entries.first(where: { entry in
                    if case .item(let item) = entry.source { return item.bounds == row.bounds }
                    return false
                })?.id)
                return c.decision("menu", id)
            }, inventory: { _ in ControlScene() })
            page.memory.clarification = "Select popup"
            guard case .interact(let step) = try await planner.next("Select popup", screen: page).first else { Issue.record("Missing side"); return }
            #expect(root.subviews[index].frame.contains(CGPoint(x: step.point.x, y: root.bounds.height - step.point.y)))
            #expect(Authorization.decide(step, request: step.goal, screen: page, final: true) == .automatic)
        }
    }
}

private struct FailingComparison: AgentModel {
    func completed(_ context: AgentContext) -> Bool { !context.completed.isEmpty }
    func decide(_ context: AgentContext) throws -> Proposal {
        if !context.completed.isEmpty { return context.decision("complete") }
        return context.decision("navigate", context.goal == "Click Home" ? 3 : 1)
    }
    func classify(_ context: AgentContext, proposal: Proposal) -> EffectKind { .navigate }
    func inspect(_ image: CGImage, name: String, point: CGPoint) -> Bool { false }
    func supports(goal: String, content: CGImage, visible: [String]) -> Bool { false }
    func compare(before: CGImage, after: CGImage, step: VisualStep) throws -> Assessment {
        if step.label == "Shorts" { throw PlanningFailure.unavailable }
        return .achieved("New selection")
    }
}

extension VisualDesktopTests {
    @MainActor @Test func failedComparisonDropsRemainingStepsButKeepsListening() async throws {
        let key = WindowKey(pid: 9, id: 3, bounds: CGRect(x: 0, y: 0, width: 400, height: 300))
        let rows = ["Shorts", "Library", "Home"].enumerated().map { index, name in
            Block(text: name, bounds: CGRect(x: 20, y: 140 + 45 * index, width: 80, height: 18), kind: .pixel)
        }
        let images = try [0.0, 0.5, 1.0].map { shade -> CGImage in
            let context = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 1600,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(gray: shade, alpha: 1)
            context.fill(key.bounds)
            return try #require(context.makeImage())
        }
        let clicks = Mutex([CGPoint]())
        let model = FailingComparison()
        let desktop = VisualDesktop(io: .init(read: {
            let n = clicks.withLock { min(2, $0.count) }
            return Sight(key: key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: rows,
                         tiles: Array(repeating: n, count: 4), image: images[n], windows: [key])
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, pid in
            #expect(pid == key.pid)
            if event.type == .leftMouseUp { clicks.withLock { $0.append(event.location) } }
        }), model: model)
        var states = [Loop.Status]()
        let loop = Loop(desktop: desktop, model: Planner(model: model)) { states.append($0) }
        defer { loop.cancel() }
        func say(_ text: String, at start: Double) {
            loop.ingest(Revision(range: start..<(start+1), words: [Fragment(start: start, end: start+1, text: text, final: true)]))
        }
        say("Click on Shorts then click Library", at: 1)
        await loop.idle()
        #expect(loop.metrics?.stage == .unverified)
        #expect(loop.samples.isEmpty)
        #expect(states.last == .listening)
        say("Click on Shorts then click Library", at: 1)
        await loop.idle()
        #expect(clicks.withLock { $0 } == [rows[0].center])
        say("Click Home", at: 3)
        await loop.idle()
        #expect(clicks.withLock { $0 } == [rows[0].center, rows[2].center])
        #expect(loop.samples.count == 1)
        #expect(states.last == .verified)
    }
}

extension VisualDesktopTests {
    @Test func browserNavigationNeedsExactHostAndNewMatchingRoute() throws {
        let view = try #require(try screen().sight)
        let url = try #require(URL(string: "https://www.youtube.com/"))
        let label = Block(text: "Shorts", bounds: CGRect(x: 24, y: 150, width: 48, height: 16))
        func page(_ address: String, _ time: Double = 3) -> Sight {
            let host = Block(text: address, bounds: CGRect(x: 50, y: 12, width: 200, height: 18))
            return Sight(key: view.key, scale: 1, time: time, blocks: [host, label], tiles: [], windows: view.windows)
        }
        let old = page("% youtube.com", 1)
        #expect(old.showsAddress(url))
        for bad in ["% youtube.com.evil.org", "example.org youtube.com", "http://youtube.com", "youtube.com@evil.org", "youtube.com/shorts"] {
            #expect(!page(bad).showsAddress(url))
        }
        let step = VisualStep(input: .click, point: label.center, label: label.text, expected: .semantic, finishes: true, goal: "Go to Shorts")
        #expect(page("youtube.com/shorts/abc").proves(step, after: old, sent: 2))
        for bad in ["youtube.com", "youtube.com/watch/shorts", "youtube.com/shortstuff", "evil.org/shorts/abc"] {
            #expect(!page(bad).proves(step, after: old, sent: 2))
        }
    }
}

extension VisualDesktopTests {
    @Test func chipVerificationRequiresBothSidesOfTheSelectionChange() throws {
        let view = try #require(try screen().sight)
        let chips = ["Recent", "Popular"].enumerated().map { i, name in
            Block(text: name, bounds: CGRect(x: 40 + 105*i, y: 120, width: 70, height: 16))
        }
        func frame(_ fills: [CGFloat], time: Double = 3) throws -> Sight {
            let context = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 1600,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: 300)
            context.scaleBy(x: 1, y: -1)
            for (row, fill) in zip(chips, fills) {
                context.setFillColor(gray: fill, alpha: 1)
                context.fill(row.bounds.insetBy(dx: -10, dy: -6))
            }
            return Sight(key: view.key, scale: 1, time: time, blocks: chips, tiles: [], image: context.makeImage(), windows: view.windows)
        }
        let old = try frame([1, 0.1], time: 1)
        let step = VisualStep(input: .click, point: chips[1].center, label: chips[1].text, expected: .semantic, finishes: true, goal: "click in Popular")
        #expect(try frame([0.1, 1]).proves(step, after: old, sent: 2))
        #expect(try !frame([1, 1]).proves(step, after: old, sent: 2))
        #expect(try !frame([1, 0.2]).proves(step, after: old, sent: 2))
    }
}

extension VisualDesktopTests {
    @Test func iconNeedsIndependentInspectionAndExplicitFinalRequest() async throws {
        let page = try screen()
        let request = "Click the compass icon"
        let icon = VisibleReference.Candidate(role: "AXButton", name: "", bounds: CGRect(x: 104, y: 140, width: 28, height: 28), toolbar: true)
        func planner(_ assessment: EffectKind) -> Planner {
            Planner(model: ModelProbe(assessment: assessment) { $0.decision("navigate", 1) }, inventory: { _ in ControlScene(items: [icon]) })
        }
        #expect(try await planner(.unclear).next(request, screen: page) == [.clarify])
        guard case .interact(let step) = try await planner(.navigate).next(request, screen: page).first else { Issue.record("No icon"); return }
        #expect(Authorization.decide(step, request: request, screen: page, final: true) == .automatic)
        #expect(Authorization.decide(step, request: request, screen: page, final: false) != .automatic)
        #expect(Authorization.decide(step, request: "Click the delete icon", screen: page, final: true) != .automatic)
    }
}

@MainActor private final class VirtualPointer: CursorSurface {
    var path = [CGPoint]()
    var position: CGPoint? { path.last }
    func show(at point: CGPoint) { path.append(point) }
    func visible(at point: CGPoint) -> Bool { point == position }
}

extension VisualDesktopTests {
    @MainActor @Test func independentSimulatedPointerAndConflictRelease() async throws {
        let page = try screen(), cursor = VirtualPointer()
        let fixture = try #require(page.sight)
        let events = Mutex([(CGEventType, CGPoint)]())
        let busy = Mutex(false)
        let driver = VisualDesktop(io: .init(read: {
            Sight(key: fixture.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [1], image: fixture.image, windows: [fixture.key])
        }, matches: { _, _, _ in true }, safe: { _, _ in !busy.withLock { $0 } }, post: { event, pid in
            #expect(pid == fixture.key.pid)
            #expect(event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag)
            events.withLock { $0.append((event.type, event.location)) }
        }, pointer: cursor))
        var user = [CGPoint]()
        let concurrent = Task {
            while !Task.isCancelled {
                user.append(CGPoint(x: user.count % 390, y: 270))
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
        defer { concurrent.cancel() }
        let origin = CGPoint(x: 60, y: 110), end = CGPoint(x: 300, y: 110)
        for input in [VisualStep.Input.hover, .click, .drag(end)] {
            let step = VisualStep(input: input, point: origin, label: "Test", expected: .cursor, finishes: true)
            let snapshot = try await driver.observe()
            try await driver.perform(.interact(step), on: snapshot.permitted(.interact(step)))
            let result = try await driver.assess(after: snapshot, action: .interact(step))
            if input == .hover { #expect(result == .achieved(step.summary)) }
        }
        #expect(user.count > 10)
        #expect(cursor.path.count == 23)
        #expect(cursor.path.allSatisfy { $0.y == 110 })
        #expect(cursor.position == end)
        let routed = events.withLock { $0 }
        #expect(routed.filter { $0.0 == .leftMouseDragged }.count == 20)
        #expect(routed.filter { $0.0 == .leftMouseUp }.map(\.1) == [origin, end])
        events.withLock { $0 = [] }
        let conflict = Task {
            while !Task.isCancelled && events.withLock({ $0.count }) < 5 { try? await Task.sleep(for: .milliseconds(2)) }
            if !Task.isCancelled { busy.withLock { $0 = true } }
        }
        defer { conflict.cancel() }
        let step = VisualStep(input: .drag(end), point: origin, label: "Test", expected: .moved, finishes: true)
        let snapshot = try await driver.observe()
        await #expect(throws: (any Error).self) { try await driver.perform(.interact(step), on: snapshot.permitted(.interact(step))) }
        let interrupted = events.withLock { $0 }
        #expect(interrupted.last?.0 == .leftMouseUp)
        #expect(interrupted.last?.1 == interrupted.dropLast().last?.1)
        #expect(interrupted.last?.1 != end)
        #expect(interrupted.filter { $0.0 == .leftMouseUp }.count == 1)
    }
}

extension VisualDesktopTests {
    @Test func aToggleThatChangedDuringHoverIsNotPressedAgain() async throws {
        let window = WindowKey(pid: 4, id: 1234, bounds: CGRect(x: 0, y: 0, width: 400, height: 260))
        let tile = VisibleReference.Candidate(role: "AXCheckBox", name: "Guides", bounds: CGRect(x: 50, y: 80, width: 50, height: 50), state: .toggle(false))
        let context = try #require(CGContext(data: nil, width: 400, height: 260, bitsPerComponent: 8, bytesPerRow: 400,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 65, y: 140, width: 20, height: 20))
        let image = try #require(context.makeImage())
        let original = ReferenceHit(target: tile, point: tile.center, window: window)
        let goal = "Turn on guides"
        let events = Mutex([CGEventType]())
        let driver = VisualDesktop(io: .init(read: {
            Sight(key: window, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [1], image: image, windows: [window])
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, _ in events.withLock { $0.append(event.type) } },
        inventory: { _ in
            var changed = tile
            if events.withLock({ !$0.isEmpty }) { changed.state = .toggle(true) }
            return ControlScene(items: [changed])
        }, current: { _ in true }))
        let screen = try await driver.observe()
        let step = VisualStep(input: .click, point: tile.center, label: tile.name, expected: .semantic, finishes: false, assessed: .enable,
                              binding: screen.observation, targetID: 1, desired: true, goal: goal, referenceHit: original)
        #expect(Authorization.decide(step, request: goal, screen: screen, final: true) == .automatic)
        await #expect(throws: InputNotSent.self) { try await driver.perform(.interact(step), on: screen.permitted(.interact(step))) }
        #expect(events.withLock { $0 } == [.mouseMoved])
    }
}

extension VisualDesktopTests {
    @Test func namedDestinationNeedsIndependentTitleAndHeadingChanges() throws {
        let base = try #require(try screen().sight)
        let link = Block(text: "Collections", bounds: CGRect(x: 8, y: 160, width: 100, height: 14))
        let header = Block(text: link.text, bounds: CGRect(x: 150, y: 100, width: 170, height: 26))
        func frame(_ title: String, _ heading: Bool, _ time: Double = 3) -> Sight {
            Sight(key: base.key, scale: 1, time: time, blocks: heading ? [link, header] : [link], tiles: [1], title: title, windows: base.windows)
        }
        let old = frame("Index", false, 1)
        let step = VisualStep(input: .click, point: link.center, label: link.text, expected: .semantic, finishes: true, goal: "Go to Collections")
        #expect(frame("Collections — Album", true).proves(step, after: old, sent: 2))
        #expect(!frame("Collections — Album", false).proves(step, after: old, sent: 2))
        #expect(!frame("Index", true).proves(step, after: old, sent: 2))
        #expect(!frame("Collections — Album", true).proves(step, after: frame("Index", true, 1), sent: 2))
    }
    @Test func authorizationIgnoresLabelsAndPageTextButNeedsAMatchingTarget() throws {
        var page = try screen()
        var reason = Authorization.Reason.review
        func policy(_ step: VisualStep, _ goal: String) -> Authorization {
            Authorization.evaluate(step, request: goal, screen: page, final: true, reason: &reason)
        }
        #expect(policy(click, "Open Tools") != .automatic)
        #expect(reason == .target)
        let window = try #require(page.key)
        func target(_ name: String, _ effect: EffectKind) -> VisualStep {
            let item = VisibleReference.Candidate(role: effect == .focus ? "AXTextField" : "AXButton", name: name, bounds: CGRect(x: 90, y: 100, width: 20, height: 20))
            return VisualStep(input: .click, point: item.center, label: name, expected: effect == .focus ? .caret : .selected, finishes: false,
                              assessed: effect, binding: page.observation, targetID: 1, goal: "Open Tools", referenceHit: .init(target: item, point: item.center, window: window))
        }
        #expect(policy(target("Delete Tools", .navigate), "Open Tools") == .automatic)
        #expect(policy(target("Password", .focus), "Open Tools") == .automatic)
        #expect(policy(target("Name", .focus), "Open Tools") == .automatic)
        page.blocks = [Block(text: "Sign in to continue", bounds: .zero)]
        #expect(policy(target("Tools", .navigate), "Open Tools") == .automatic)
    }
}

extension VisualDesktopTests {
    @Test(arguments: [0, 1, 2, 3]) func directDragReceipts(_ change: Int) async throws {
        let owner = WindowKey(pid: 3, id: 4, bounds: CGRect(x: -300, y: 50, width: 300, height: 200))
        let events = Mutex([(CGEventType, CGPoint)]())
        let ctx = try #require(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let blank = try #require(ctx.makeImage()); ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 460, y: 230, width: 35, height: 35))
        let altered = try #require(ctx.makeImage())
        let driver = VisualDesktop(io: .init(read: {
            let n = events.withLock { $0.count }
            let changed = (change == 1 && n > 0) || (change == 2 && n > 2)
            let cover = WindowKey(pid: 8, id: 7, bounds: CGRect(x: -154, y: 80, width: 30, height: 90))
            return Sight(key: owner, scale: 2, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [], image: changed ? altered : blank,
                         windows: change == 3 || (change == 2 && n > 2) ? [cover, owner] : [owner], obstructed: change == 2 && n > 2)
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, pid in
            #expect(pid == 3); #expect(event.getIntegerValueField(.eventSourceUserData) == VisualDesktop.eventTag)
            events.withLock { $0.append((event.type, event.location)) }
        }, inventory: { _ in .init() }))
        let screen = try await driver.observe(), context = try AgentContext(goal: "drag", screen: screen, scene: .init(), completed: [])
        var proposal = context.decision("drag"); proposal.picture = .init(source: .init(x: 56, y: 100, support: "square"), drop: .init(x: 474, y: 148, support: "ring"))
        let action = try VisualPlanner.resolve(proposal, in: context)
        do { try await driver.perform(action, on: screen.permitted(action)); #expect(change == 0) }
        catch { #expect(change != 0) }
        let record = events.withLock { $0 }
        if change == 3 { #expect(record.isEmpty); return }
        #expect(record.first?.1 == CGPoint(x: 28.25, y: 50.25))
        if change == 1 { #expect(record.map(\.0) == [.mouseMoved]); return }
        #expect(record.filter { $0.0 == .leftMouseUp }.count == 1)
        #expect(record.last?.1 == record.dropLast().last?.1)
        #expect(record.count == (change == 0 ? 23 : 4))
        if change == 0 { #expect(record.last?.1 == CGPoint(x: 237.25, y: 74.25)) }
    }
}

extension VisualDesktopTests {
    @Test func unrelatedPixelsCannotProveSelectionOrMovement() throws {
        let screen = try screen(), before = try #require(screen.sight)
        let context = try AgentContext(goal: "select", screen: screen, scene: .init(), completed: [])
        var p = context.decision("navigate"); p.picture = .init(source: .init(x: 50, y: 50, support: "oval"))
        guard case .interact(let step) = try VisualPlanner.resolve(p, in: context) else { throw PlanningFailure.grounding }
        let ctx = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 260, y: 125, width: 32, height: 32))
        let after = Sight(key: before.key, scale: 1, time: before.time+2, blocks: [], tiles: [], image: ctx.makeImage(), title: "oval", windows: before.windows, display: 3)
        #expect(!before.changedAtTarget(step, after: before))
        #expect(!after.changedAtTarget(step, after: before))
        #expect(!after.proves(step, after: before, sent: before.time+1))
        #expect(!after.sameContext(as: before))
        p = context.decision("drag"); p.picture = .init(source: .init(x: 50, y: 50, support: "oval"), drop: .init(x: 270, y: 150, support: "box"))
        guard case .interact(let drag) = try VisualPlanner.resolve(p, in: context) else { throw PlanningFailure.grounding }
        #expect(!after.proves(drag, after: before, sent: before.time+1))
    }
}

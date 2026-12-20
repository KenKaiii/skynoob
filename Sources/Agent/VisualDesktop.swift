import AppKit

extension Sight {
    var frontWindow: WindowKey? { windows.first { $0.pid == key.pid && $0.bounds.height > 40 } }
    func region(_ p: CGPoint, radius: CGFloat = 20) -> CGRect {
        CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2).integral.intersection(key.bounds)
    }
    func unchanged(from old: Sight, at p: CGPoint, label name: String? = nil) -> Bool {
        let box = region(p)
        guard key == old.key, scale == old.scale, display == old.display, frontWindow == old.frontWindow,
              let window = owner(at: p), window.pid == key.pid, window == old.owner(at: p),
              let current = crop(box), let prior = old.crop(box) else { return false }
        if let name, let before = old.label(at: p, named: name), let now = label(at: p, named: name),
           Self.sameLabelBounds(before.bounds, now.bounds, at: p) { return true }
        return Perception.samePixels(current, prior)
    }
    fileprivate var addresses: [URL] {
        guard !obstructed, let window = frontWindow else { return [] }
        return blocks.compactMap { line in
            guard line.confidence >= 0.8, window.bounds.contains(line.bounds),
                  line.bounds.midY - window.bounds.minY <= 115, owner(at: line.center) == window else { return nil }
            var address = line.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // An isolated toolbar glyph can share the OCR line with the address.
            if let icon = address.first, "%°•🔒".contains(icon), address.dropFirst().first == " " { address.removeFirst(2) }
            guard !address.contains(where: \.isWhitespace), !address.contains("\\"),
                  let url = URL(string: address.hasPrefix("https://") ? address : "https://" + address, encodingInvalidCharacters: false),
                  Navigation.safe(url) else { return nil }
            return url
        }
    }
    func sameNavigationContext(as old: Sight) -> Bool {
        guard time >= old.time, key == old.key, display == old.display, generation == old.generation,
              scale == old.scale, let window = frontWindow, window == old.frontWindow,
              !old.obstructed, !obstructed, activeRegion == old.activeRegion,
              window.exposed(activeRegion, in: windows), window.exposed(old.activeRegion, in: old.windows) else { return false }
        return true
    }

    func showsAddress(_ destination: URL) -> Bool {
        func matches(_ url: URL) -> Bool {
            (url.path.isEmpty || url.path == "/") && url.query == nil && url.fragment == nil &&
                Navigation.reached(url, destination: destination)
        }
        guard !obstructed, frontWindow != nil else { return false }
        let observed = addresses
        if let browserDocument { return matches(browserDocument) && observed.allSatisfy(matches) }
        return !observed.isEmpty && observed.allSatisfy(matches)
    }

    private func chipFill(_ row: Block) -> Int? {
        let sides = [row.bounds.minX - 6, row.bounds.maxX + 6].compactMap { x -> Int? in
            let box = CGRect(x: x.rounded(), y: row.center.y.rounded() - 2, width: 2, height: 4)
            guard let samples = gray(box) else { return nil }
            return samples.map(Int.init).reduce(0, +) / samples.count
        }
        guard sides.count == 2, abs(sides[0] - sides[1]) < 16 else { return nil }
        return (sides[0] + sides[1]) / 2
    }

    private func selectedLabel(_ step: VisualStep, after old: Sight) -> Bool {
        guard step.input == .click, let window = frontWindow, old.frontWindow == window,
              let row = old.label(at: step.point, named: step.label), old.owner(at: step.point) == window,
              row.text.tokens == step.label.tokens else { return false }
        // A new matching title and a new content heading corroborate navigation without a model verdict.
        let name = row.text.tokens
        if let title, let previous = old.title, title.tokens.starts(with: name), !previous.tokens.starts(with: name),
           !name.isEmpty, owner(at: step.point) == window, step.referenceHit?.target.url == nil,
           blocks.contains(where: { line in
               line.confidence >= 0.8 && line.text.tokens == name && window.bounds.contains(line.bounds) &&
               line.bounds.height >= row.bounds.height * 1.25 && !row.bounds.intersects(line.bounds) && owner(at: line.center) == window &&
               !old.blocks.contains(where: { $0.text.tokens == name && $0.bounds.intersects(line.bounds) })
           }) { return true }
        let earlier = old.addresses
        if let name = row.text.tokens.first, row.text.tokens.count == 1, addresses.contains(where: { page in
            page.pathComponents.dropFirst().first == name && earlier.contains { source in
                Navigation.reached(page, destination: source) && source.pathComponents.dropFirst().first != name
            } && !earlier.contains(page)
        }) { return true }
        // A filter chip swaps its fill with the previous selection. Hover alone cannot prove this.
        guard owner(at: step.point) == window, let selected = label(at: step.point, named: step.label),
              Self.sameLabelBounds(row.bounds, selected.bounds, at: step.point),
              let off = old.chipFill(row), let on = chipFill(selected), abs(on - off) >= 80 else { return false }
        return old.blocks.contains { peer in
            guard peer != row, abs(peer.center.y - row.center.y) <= 5, peer.confidence >= 0.8,
                  old.owner(at: peer.center) == window, owner(at: peer.center) == window,
                  let now = label(at: peer.center, named: peer.text), Self.sameLabelBounds(peer.bounds, now.bounds, at: peer.center),
                  let before = old.chipFill(peer), let after = chipFill(now) else { return false }
            return abs(before - on) <= 24 && abs(after - off) <= 24
        }
    }
    func near(_ point: CGPoint, text: String) -> Bool {
        blocks.contains { $0.bounds.insetBy(dx: -100, dy: -10).contains(point) && $0.text.mentions(text) }
    }
    private func gray(_ rect: CGRect) -> [UInt8]? {
        guard let image = crop(rect) else { return nil }
        let width = Int(rect.width), height = Int(rect.height)
        var output = [UInt8](repeating: 0, count: width * height)
        return output.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            return true
        } ? output : nil
    }
    // A caret blink changes a narrow vertical run with unchanged pixels on either side.
    func caretChanged(from old: Sight, near point: CGPoint) -> Bool {
        let box = CGRect(x: point.x - 100, y: point.y - 16, width: 200, height: 32).integral.intersection(key.bounds)
        guard let a = old.gray(box), let b = gray(box), box.width >= 8 else { return false }
        let width = Int(box.width)
        func delta(_ i: Int) -> Int { abs(Int(a[i]) - Int(b[i])) }
        for x in 3..<(width - 3) {
            var run = 0
            for i in stride(from: x, to: a.count, by: width) {
                run = delta(i) > 65 && delta(i-3) < 10 && delta(i+3) < 10 ? run + 1 : 0
                if run >= 10 { return true }
            }
        }
        return false
    }
    func proves(_ step: VisualStep, after old: Sight, sent: Double) -> Bool {
        guard !obstructed, !old.obstructed, time > max(sent, old.time), key == old.key, display == old.display, scale == old.scale else { return false }
        if step.direct != nil {
            guard generation == old.generation else { return false }
            if step.expected == .semantic || (step.expected == .selected && (step.referenceHit?.target.name.isEmpty ?? true)) { return false }
        }
        let point = step.point
        lazy var newText = blocks.filter { line in
            owner(at: CGPoint(x: line.bounds.midX, y: line.bounds.midY))?.pid == key.pid &&
                !old.blocks.contains { $0.text.tokens == line.text.tokens }
        }
        switch step.expected {
        case .cursor:
            return false // The hardware pointer is never evidence of an agent gesture.
        case .semantic:
            if case .toggle = step.referenceHit?.target.state { return false }
            if let hit = step.referenceHit, !hit.pictureOnly, frontWindow == hit.window, old.frontWindow == hit.window {
                if let link = hit.target.url, addresses.contains(link), !old.addresses.contains(link) { return true }
                let name = hit.target.name.tokens
                // Only the target name can prove this action. Avoid diffing every pair of OCR lines per frame.
                if !name.isEmpty, blocks.contains(where: { $0.confidence >= 0.8 && $0.text.tokens == name &&
                    !$0.bounds.intersects(hit.target.bounds) && owner(at: $0.center) == hit.window }),
                   !old.blocks.contains(where: { $0.text.tokens == name }) { return true }
            }
            return selectedLabel(step, after: old)
        case .selected:
            guard let window = frontWindow, window.id == old.frontWindow?.id else { return false }
            if title?.tokens == step.label.tokens && old.title?.tokens != step.label.tokens { return true }
            if let previous = old.segmentedSelection(in: window), let now = segmentedSelection(in: window),
               previous.tabs.map({ $0.text.tokens }) == now.tabs.map({ $0.text.tokens }),
               previous.selected.text.tokens != now.selected.text.tokens, now.selected.text.tokens == step.label.tokens,
               now.selected.bounds.contains(point), previous.tabs.contains(where: { $0.bounds.contains(point) && $0.text.tokens == step.label.tokens }) {
                return true
            }
            let titles = blocks.filter { line in
                line.text.tokens == step.label.tokens && window.bounds.contains(line.bounds) &&
                    owner(at: CGPoint(x: line.bounds.midX, y: line.bounds.midY)) == window
            }
            let previous = old.blocks.filter { $0.text.tokens == step.label.tokens && old.frontWindow?.bounds.contains($0.bounds) == true }
            if selectedLabel(step, after: old) { return true }
            return titles.count > previous.count && titles.contains { $0.confidence >= 0.8 && !$0.bounds.contains(point) &&
                ($0.bounds.midY < window.bounds.minY + 45 || (step.referenceHit?.target.toolbar == true && $0.bounds.midY > point.y)) }
        case .appears(let phrase):
            return newText.contains { $0.text.mentions(phrase) } && !old.blocks.contains { $0.text.mentions(phrase) }
        case .menu:
            guard let original = old.owner(at: point), windows.contains(original) else { return false }
            return windows.contains { menu in
                menu.pid == key.pid && !old.windows.contains(where: { $0.id == menu.id }) &&
                    menu.bounds.insetBy(dx: -50, dy: -40).contains(point) &&
                    newText.contains { menu.bounds.contains($0.bounds) && owner(at: $0.center) == menu }
            }
        case .results(let query):
            return newText.contains { $0.text.mentions(query) && $0.text.mentions("results") } && newText.contains { !$0.text.mentions(query) }
        case .typed(let text):
            return owner(at: point) == old.owner(at: point) && near(point, text: text) && !old.near(point, text: text)
        case .caret:
            return owner(at: point) == old.owner(at: point) && caretChanged(from: old, near: point)
        case .scrolled:
            guard case .scroll(let down) = step.input, let window = old.owner(at: point), owner(at: point) == window else { return false }
            var shifts = [CGFloat]()
            for line in old.blocks where window.bounds.contains(line.bounds) && old.owner(at: line.center) == window &&
                line.bounds.insetBy(dx: -180, dy: 0).contains(CGPoint(x: point.x, y: line.center.y)) {
                let matches = blocks.filter {
                    $0.text == line.text && abs($0.bounds.minX - line.bounds.minX) < 5 && window.bounds.contains($0.bounds) && owner(at: $0.center) == window
                }
                guard matches.count == 1, old.blocks.filter({ $0.text == line.text }).count == 1 else { continue }
                let dy = (line.bounds.midY - matches[0].bounds.midY) * (down ? 1 : -1)
                if dy > 8 {
                    if shifts.contains(where: { abs($0 - dy) < 4 }) { return true }
                    shifts.append(dy)
                }
            }
            return false
        case .moved:
            guard case .drag(let end) = step.input, owner(at: end) == old.owner(at: point) else { return false }
            let from = region(point, radius: 8), to = region(end, radius: 8)
            guard let object = old.crop(from), let destination = crop(to), let empty = old.crop(to), let source = crop(from) else { return false }
            return !Perception.samePixels(object, source) && !Perception.samePixels(destination, empty) && Perception.samePixels(object, destination)
        }
    }
}

struct InputNotSent: Error {
    enum Cause: String, Sendable { case observation, title, obstruction, binding, navigation, dispatch }
    var moved = false
    var cause: Cause = .dispatch
}

package actor VisualDesktop: Driving {
    package static let eventTag: Int64 = 0x534B59
    struct IO: Sendable {
        let read: @Sendable () throws -> Sight?
        let matches: @Sendable (Sight, CGPoint, String?) async throws -> Bool
        let safe: @Sendable (Sight, CGPoint) async -> Bool
        let post: @Sendable (CGEvent, pid_t) -> Void
        var pointer: (any CursorSurface)?
        var applications: [InstalledApp]?
        var inventory: ControlScene.Read = VisibleControls.inventory
        var current: @Sendable (ReferenceHit) -> Bool = VisibleControls.current
        var focused: @Sendable (ReferenceHit, String) -> Bool = VisibleControls.focused
        var toggled: @Sendable (ReferenceHit) -> Bool = VisibleControls.toggled
        var requestFrame: @Sendable (Double, WindowKey) -> Void = { _, _ in }
        var launch: @Sendable (URL) async throws -> Void = { _ in throw InputNotSent() }
        var open: @Sendable (URL) -> URL? = { _ in nil }
        var application: @Sendable (pid_t) -> URL? = { _ in nil }
        var document: @Sendable (Sight) -> URL? = { _ in nil }
    }
    private let io: IO
    private let model: any AgentModel
    private var launching: (app: InstalledApp, time: Double)?
    private(set) var inputTime: Double?
    private var navigation: (url: URL, browser: URL, sent: Double)?
    private var browser: URL?
    private var dispatched: (VisualStep, Sight, Double)?
    private var focus: (point: CGPoint, window: WindowKey, baseline: Sight, text: String?)?
    private var busy = false
    private var traced = false
    private var clock: Double { ProcessInfo.processInfo.systemUptime }
    private var changed: Issue { Issue("Could not verify input. Stopped.") }
    init(io: IO, model: any AgentModel = LocalAgentModel()) { self.io = io; self.model = model }
    @MainActor package init(feed: ScreenFeed, planner: Planner? = nil, pointer: AgentPointer = AgentPointer()) {
        model = planner?.visualModel ?? LocalAgentModel()
        io = IO(read: { try feed.latest() }, matches: { view, point, label in
            try await feed.matches(view, block: Block(text: label ?? "", bounds: view.region(point, radius: label?.tokens.last == "icon" ? 40 : 20)))
        }, safe: { view, point in
            guard !WindowInput.userBusy, CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == view.key.pid,
                  let owner = view.owner(at: point), owner.pid == view.key.pid else { return false }
            let windows = WindowKey.visible()
            let hit = await WindowKey.hit(at: point)
            return hit == owner.id && windows.contains(owner) &&
                windows.first(where: { $0.pid == view.key.pid && $0.bounds.height > 40 }) == view.frontWindow
        }, post: WindowInput.post, pointer: pointer, requestFrame: { feed.requestFrame(after: $0, for: $1) }, launch: { url in
            guard CGPreflightScreenCaptureAccess() else { throw InputNotSent() }
            try Task.checkCancellation()
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }, open: { url in
            guard CGPreflightScreenCaptureAccess(),
                  let browser = NSWorkspace.shared.urlForApplication(toOpen: url), NSWorkspace.shared.open(url) else { return nil }
            return browser
        }, application: { NSRunningApplication(processIdentifier: $0)?.bundleURL }, document: VisibleControls.browserDocument)
    }
    func refresh(_ frame: Screen) async throws {
        guard let view = frame.sight else { throw InputNotSent() }
        io.requestFrame(view.time, view.key)
        let deadline = clock + 1.5
        while clock < deadline {
            try await Task.sleep(for: .milliseconds(50))
            if let next = try io.read(), next.time > view.time { return }
        }
        throw InputNotSent()
    }
    func observe() async throws -> Screen {
        let deadline = clock + 5
        while clock < deadline {
            try Task.checkCancellation()
            if var view = try io.read(), view.fresh(view.key, now: clock) {
                if let browser, io.application(view.key.pid) == browser, !view.obstructed {
                    view.browserDocument = io.document(view)
                    guard view.fresh(view.key, now: clock) else { continue }
                }
                let window = view.frontWindow
                let app = NSRunningApplication(processIdentifier: view.key.pid)?.localizedName ?? "Active app"
                var screen = Screen(app, [], revision: UInt64(window?.id ?? 0))
                screen.applications = io.applications
                screen.key = view.key
                screen.scale = view.scale
                screen.sight = view
                screen.sight?.cursor = await io.pointer?.position
                if let focus, focus.window == window { screen.memory.focus = focus.point }
                screen.frameTime = view.time
                if let document = view.browserDocument, Navigation.safe(document) { screen.page = document }
                else if view.addresses.count == 1 { screen.page = view.addresses.first }
                screen.viewport = window?.bounds.intersection(view.key.bounds) ?? .zero
                screen.blocks = view.blocks.filter { line in
                    view.owner(at: CGPoint(x: line.bounds.midX, y: line.bounds.midY))?.pid == view.key.pid
                }
                return screen
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Issue("No fresh display frame. Stopped.")
    }
    private func send(_ event: CGEvent, to pid: pid_t) {
        if inputTime == nil && event.type != .mouseMoved { inputTime = clock }
        event.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
        if !traced, event.type != .mouseMoved || inputTime != nil {
            traced = true
            TurnTrace.current?.emit(.dispatch)
        }
        io.post(event, pid)
    }
    private func keyboard(_ code: CGKeyCode, text: String? = nil, command: Bool = false, view: Sight, at: CGPoint) async throws {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { throw changed }
        for event in [down, up] {
            event.flags = command ? .maskCommand : []
            if let text { event.keyboardSetUnicodeString(stringLength: text.utf16.count, unicodeString: Array(text.utf16)) }
        }
        try Task.checkCancellation()
        guard await io.safe(view, at), let live = try io.read(), live.frontWindow == view.frontWindow,
              live.fresh(view.key, now: clock), !live.obstructed else { throw changed }
        try Task.checkCancellation()
        send(down, to: view.key.pid); send(up, to: view.key.pid)
    }
    private func revalidate(_ step: VisualStep, before: Sight, live: Sight, hovering: Bool = false) throws {
        guard !live.obstructed, live.frontWindow == before.frontWindow, live.fresh(before.key, now: clock),
              live.generation == before.generation, live.display == before.display, live.scale == before.scale, live.time >= before.time else { throw InputNotSent() }
        let hits = [step.referenceHit, step.destinationHit].compactMap { $0 }
        guard step.direct != nil || !hits.isEmpty else { return }
        var scene = try io.inventory(live)
        try scene.augment(live)
        if let direct = step.direct {
            guard direct.frame.matches(live), live.sameContext(as: before, hover: hovering ? step.referenceHit : nil),
                  try scene.endpoint(step.point, in: live) == step.referenceHit else { throw InputNotSent() }
            if let end = direct.end {
                guard try scene.endpoint(end, in: live) == step.destinationHit else { throw InputNotSent() }
            }
        }
        for hit in hits {
            let item = hit.target
            guard scene.cards == hit.groups, hit.peers.isEmpty || scene.peers(of: item) == hit.peers, scene.exposes(item, in: live),
                  item.visual || io.current(hit), scene.sourcePage(hit.point) == hit.sourcePage else { throw InputNotSent() }
            if hovering && hit == step.referenceHit && !item.visual && live.sameContext(as: before, hover: hit) { continue }
            let box = item.card ?? item.bounds
            guard let a = before.crop(box), let b = live.crop(box), Perception.samePixels(a, b) else { throw InputNotSent() }
        }
    }
    private func afterHover(_ step: VisualStep, before: Sight) async throws -> Sight {
        let start = clock
        while clock - start < 1.5 {
            try await Task.sleep(for: .milliseconds(40))
            io.requestFrame(start, before.key)
            guard let next = try io.read(), next.time > start else { continue }
            try revalidate(step, before: before, live: next, hovering: true)
            let points = [step.point, step.direct?.end ?? step.destinationHit?.point].compactMap { $0 }
            for point in points {
                guard try await io.matches(next, point, nil), await io.safe(next, point) else { throw InputNotSent() }
            }
            guard let live = try io.read() else { throw InputNotSent() }
            try revalidate(step, before: before, live: live, hovering: true)
            for point in points {
                guard await io.safe(live, point) else { throw InputNotSent() }
            }
            try Task.checkCancellation()
            return live
        }
        throw InputNotSent()
    }
    func perform(_ action: Action, on screen: Screen) async throws {
        try Task.checkCancellation()
        guard screen.authorized == action else { throw Authorization.Reason.review }
        guard !busy, dispatched == nil, navigation == nil, launching == nil, let old = screen.sight else { throw changed }
        busy = true
        defer { busy = false }
        inputTime = nil; traced = false
        if case .launch(let name) = action {
            guard let app = (io.applications ?? InstalledApp.catalog).first(where: { $0.name == name }),
                  io.applications != nil || (InstalledApp.named(name) == app && app.url.resolvingSymlinksInPath() == app.url),
                  let current = try io.read(), current.fresh(old.key, now: clock), current.frontWindow == old.frontWindow,
                  !current.obstructed else { throw InputNotSent() }
            let sent = clock
            TurnTrace.current?.emit(.dispatch)
            try await io.launch(app.url)
            inputTime = sent
            focus = nil
            launching = (app, sent)
            return
        }
        if case .visit(let url, false) = action {
            guard Navigation.safe(url), url.path == "/", url.query == nil, url.fragment == nil,
                  let current = try io.read(), current.fresh(old.key, now: clock), current.sameNavigationContext(as: old),
                  current.title == old.title else { throw InputNotSent(cause: .navigation) }
            try Task.checkCancellation()
            inputTime = clock
            TurnTrace.current?.emit(.dispatch)
            guard let browser = io.open(url) else { throw Issue("Could not open the default browser.") }
            focus = nil
            self.browser = browser
            navigation = (url, browser, clock)
            return
        }
        guard case .interact(let step) = action else { throw changed }
        let point = step.point
        if let binding = step.direct {
            guard binding.frame.observation == screen.observation, binding.frame.matches(old, original: true) else { throw InputNotSent() }
        }
        let label = step.direct == nil && [VisualStep.Input.click, .doubleClick, .secondaryClick, .hover].contains(step.input) ? step.label : nil
        var targets = [point]
        if case .drag(let end) = step.input { targets.append(end) }
        guard !old.obstructed, let view = try io.read(), !view.obstructed, view.time >= old.time, view.fresh(old.key, now: clock),
              old.browserDocument.map({ io.document(view) == $0 }) ?? (screen.page.map { view.addresses.contains($0) } ?? true),
              view.frontWindow != nil, let owner = view.owner(at: point), owner.pid == view.key.pid,
              targets.allSatisfy({ view.key.bounds.contains($0) && view.owner(at: $0) == owner && view.unchanged(from: old, at: $0, label: label) }) else { throw InputNotSent() }
        try revalidate(step, before: old, live: view)
        let path: [CGPoint] = if case .drag(let end) = step.input {
            (1...20).map { i in
                let fraction = CGFloat(i)/20
                return CGPoint(x: point.x+(end.x-point.x)*fraction, y: point.y+(end.y-point.y)*fraction)
            }
        } else { [] }
        if let end = path.last, !view.clearPath(from: point, to: end, in: owner) { throw InputNotSent() }
        for next in path {
            try Task.checkCancellation()
            guard view.owner(at: next) == owner, await io.safe(view, next) else { throw InputNotSent() }
        }
        for target in targets {
            guard await io.safe(view, target), try await io.matches(view, target, label) else { throw InputNotSent() }
        }
        try Task.checkCancellation()
        for target in targets {
            guard await io.safe(view, target) else { throw changed }
        }
        try Task.checkCancellation()
        guard view.fresh(old.key, now: clock) else { throw changed }
        func mouse(_ type: CGEventType, _ at: CGPoint) throws -> CGEvent {
            guard let event = WindowInput.mouse(type, point: at, window: owner) else { throw InputNotSent(moved: type != .mouseMoved) }
            return event
        }
        func post(_ event: CGEvent) { send(event, to: owner.pid) }
        var baseline = view
        switch step.input {
        case .hover, .click, .doubleClick, .secondaryClick, .drag, .scroll:
            if step.input != .hover { focus = nil }
            if step.direct != nil {
                guard let live = try io.read() else { throw InputNotSent() }
                try revalidate(step, before: old, live: live)
            }
            try Task.checkCancellation()
            await io.pointer?.show(at: point)
            try Task.checkCancellation()
            guard await io.safe(view, point) else { throw changed }
            try Task.checkCancellation()
            if step.input == .hover { inputTime = clock }
            post(try mouse(.mouseMoved, point))
            if step.input == .hover { break }
            do {
                if step.referenceHit != nil || step.direct != nil {
                    baseline = try await afterHover(step, before: view)
                } else {
                    try await Task.sleep(for: .milliseconds(35))
                    guard try await io.matches(view, point, label), await io.safe(view, point), let live = try io.read() else { throw InputNotSent() }
                    try revalidate(step, before: view, live: live)
                    baseline = live
                }
                if let end = path.last, !baseline.clearPath(from: point, to: end, in: owner) { throw changed }
                for next in path {
                    guard baseline.owner(at: next) == owner, await io.safe(baseline, next) else { throw changed }
                }
                if step.direct != nil {
                    guard let current = try io.read(), current.sameContext(as: baseline) else { throw changed }
                    try revalidate(step, before: baseline, live: current)
                    for target in targets {
                        guard try await io.matches(current, target, nil), await io.safe(current, target) else { throw changed }
                    }
                    baseline = current
                }
            } catch is InputNotSent { throw InputNotSent(moved: true) }
            try Task.checkCancellation()
            if case .scroll(let down) = step.input {
                guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: down ? -180 : 180, wheel2: 0, wheel3: 0) else { throw changed }
                wheel.location = point
                wheel.flags = []
                post(wheel)
            } else {
                let secondary = step.input == .secondaryClick
                var release = try mouse(secondary ? .rightMouseUp : .leftMouseUp, point)
                post(try mouse(secondary ? .rightMouseDown : .leftMouseDown, point))
                if !path.isEmpty {
                    defer { post(release) }
                    for next in path {
                        try await Task.sleep(for: .milliseconds(14))
                        guard view.owner(at: next) == owner, await io.safe(view, next) else { throw changed }
                        try Task.checkCancellation()
                        guard let up = WindowInput.mouse(.leftMouseUp, point: next, window: owner),
                              let drag = WindowInput.mouse(.leftMouseDragged, point: next, window: owner) else { throw changed }
                        await io.pointer?.show(at: next)
                        guard let current = try io.read(), current.frontWindow == owner, !current.obstructed,
                              current.generation == baseline.generation, current.display == baseline.display, current.scale == baseline.scale,
                              current.fresh(baseline.key, now: clock), current.owner(at: next) == owner,
                              current.clearPath(from: point, to: path.last ?? next, in: owner), await io.safe(current, next) else { throw changed }
                        try Task.checkCancellation()
                        post(drag)
                        release = up
                    }
                } else {
                    post(release)
                    if step.input == .doubleClick {
                        try await Task.sleep(for: .milliseconds(45))
                        guard await io.safe(view, point) else { throw changed }
                        try Task.checkCancellation()
                        let second = try mouse(.leftMouseDown, point)
                        second.setIntegerValueField(.mouseEventClickState, value: 2)
                        release.setIntegerValueField(.mouseEventClickState, value: 2)
                        post(second); post(release)
                    }
                }
            }
        case .key(let key):
            guard owner == view.frontWindow else { throw InputNotSent() }
            focus = nil
            try await keyboard(key.code, command: key == .zoomIn || key == .zoomOut, view: view, at: point)
        case .find:
            focus = nil
            try await keyboard(3, command: true, view: view, at: point)
        case .type(let text):
            guard owner == view.frontWindow, let focus, focus.window == owner, focus.text == nil, abs(focus.point.y-point.y) < 12, abs(focus.point.x-point.x) < 80,
                  let field = step.referenceHit, field.target.field, io.focused(field, ""), !text.isEmpty, text.utf16.count <= 200,
                  !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw changed }
            var chunk = "", prefix = ""
            for scalar in text.unicodeScalars {
                if chunk.utf16.count + scalar.utf16.count > 20 {
                    guard io.focused(field, prefix) else { throw changed }
                    try await keyboard(0, text: chunk, view: view, at: point)
                    prefix += chunk
                    chunk = ""
                }
                chunk.unicodeScalars.append(scalar)
            }
            guard io.focused(field, prefix) else { throw changed }
            try await keyboard(0, text: chunk, view: view, at: point)
        case .submit: throw Authorization.Reason.submission
        }
        dispatched = (step, baseline, clock)
    }
    func verify(after screen: Screen) async throws -> String {
        switch try await assess(after: screen, action: .done) {
        case .progress(let note), .achieved(let note): return note
        case .noEffect, .uncertain: throw Issue("Could not verify the requested change. Not retrying.")
        }
    }
    func assess(after screen: Screen, action: Action) async throws -> Assessment {
        defer { dispatched = nil; navigation = nil; launching = nil }
        try Task.checkCancellation()
        if let launch = launching {
            while clock - launch.time < 10 {
                try Task.checkCancellation()
                if let view = try io.read(), view.time > launch.time, view.fresh(view.key, now: clock),
                   view.frontWindow != nil, io.application(view.key.pid) == launch.app.url {
                    return .progress(launch.app.name)
                }
                try await Task.sleep(for: .milliseconds(70))
            }
            return .uncertain
        }
        if let visit = navigation {
            while clock - visit.sent < 12 {
                try Task.checkCancellation()
                // A just-opened tab can still show the previous document under the new address.
                if var view = try io.read(), view.time >= visit.sent + 0.45, view.fresh(view.key, now: clock),
                   io.application(view.key.pid) == visit.browser, view.sameNavigationContext(as: view) {
                    view.browserDocument = io.document(view)
                    try Task.checkCancellation()
                    if view.fresh(view.key, now: clock), view.showsAddress(visit.url) {
                        return .achieved(visit.url.absoluteString)
                    }
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            return .uncertain
        }
        guard let (step, old, sent) = dispatched, screen.key == old.key else { throw changed }
        var last = sent
        var sawFrame = false
        let webClick = step.input == .click && step.expected == .semantic && !old.addresses.isEmpty
        let settleTime = step.referenceHit?.target.url != nil ? 2.6 : (webClick ? 1.5 : 0.14)
        var refreshes = settleTime > 0.16 ? [0.16, settleTime] : [0.16]
        while clock - sent < 4 {
            try Task.checkCancellation()
            // An idle stream may stop before the comparison gate opens.
            if let delay = refreshes.first, clock - sent >= delay {
                refreshes.removeFirst()
                io.requestFrame(sent + delay, old.key)
            }
            guard let view = try io.read(), view.time > last, view.fresh(old.key, now: clock) else {
                try await Task.sleep(for: .milliseconds(40)); continue
            }
            guard !view.obstructed, view.generation == old.generation, view.scale == old.scale, view.display == old.display else { return .uncertain }
            last = view.time
            sawFrame = true
            let returnedFromMenu = step.referenceHit?.target.role == "AXMenuItem" && old.windows.contains(where: { $0 == view.frontWindow })
            guard view.frontWindow == old.frontWindow || step.expected == .menu || returnedFromMenu else { return .uncertain }
            if returnedFromMenu, let window = view.frontWindow, window != old.frontWindow, view.title != old.title,
               view.title == step.label, !view.windows.contains(where: { $0 == old.frontWindow }) { return .progress("Menu destination verified") }
            if let hit = step.referenceHit, case .toggle(let prior) = hit.target.state, step.input == .click {
                guard step.desired == !prior else { return .uncertain }
                // Activity elsewhere (including a playing video) cannot prove a button changed state.
                guard view.frontWindow == hit.window, view.owner(at: hit.point) == hit.window else { return .uncertain }
                guard view.time - sent >= 0.15, let before = old.crop(hit.target.bounds), let after = view.crop(hit.target.bounds),
                      !Perception.samePixels(before, after), io.toggled(hit) else {
                    try await Task.sleep(for: .milliseconds(30)); continue
                }
                return .achieved(step.summary)
            }
            if let hit = step.referenceHit, !hit.target.visual, view.frontWindow == hit.window, view.time - sent >= 0.15 {
                if step.expected == .menu && VisibleControls.expanded(hit) { return .progress(step.summary) }
                if step.expected == .selected && VisibleControls.followed(hit, previous: old, current: view) { return .progress(step.summary) }
                if step.expected == .caret, io.focused(hit, "") {
                    focus = (hit.point, hit.window, old, nil)
                    return .progress("Verified field focus")
                }
                if case .typed(let text) = step.expected, io.focused(hit, text) {
                    focus = (hit.point, hit.window, view, text)
                    return .progress("Verified field contents")
                }
            }
            if step.expected == .cursor {
                guard step.input == .hover, view.frontWindow == old.frontWindow, view.unchanged(from: old, at: step.point),
                      await io.pointer?.visible(at: step.point) == true,
                      step.direct == nil || view.sameContext(as: old, hover: step.referenceHit) else { return .uncertain }
                return step.finishes ? .achieved(step.summary) : .progress(step.summary)
            }
            if step.referenceHit?.target.url != nil { try await Task.sleep(for: .milliseconds(40)); continue }
            if let binding = step.direct, [.selected, .semantic, .moved].contains(step.expected) {
                guard binding.frame.matches(view), view.owner(at: step.point) == view.frontWindow else { return .uncertain }
                guard view.time - sent >= max(settleTime, 0.18) else { try await Task.sleep(for: .milliseconds(35)); continue }
                if step.expected == .moved {
                    guard view.proves(step, after: old, sent: sent) else { try await Task.sleep(for: .milliseconds(35)); continue }
                } else if !view.changedAtTarget(step, after: old) {
                    try await Task.sleep(for: .milliseconds(35)); continue
                }
                guard let before = old.crop(old.activeRegion), let after = view.crop(view.activeRegion),
                      !Perception.samePixels(before, after) else { return .uncertain }
                let answer = try await model.compare(before: before, after: after, step: step)
                try Task.checkCancellation()
                guard case .achieved(let evidence) = answer, !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let live = try io.read(), live.time >= view.time, live.fresh(view.key, now: clock), live.sameContext(as: view),
                      live.owner(at: step.point) == live.frontWindow else { return .uncertain }
                if let end = binding.end, live.owner(at: end) != live.frontWindow { return .uncertain }
                return .progress(evidence)
            }
            if view.proves(step, after: old, sent: sent) {
                switch step.expected {
                case .caret, .typed:
                    guard let window = view.owner(at: step.point), window == view.frontWindow else { return .uncertain }
                    if let field = step.referenceHit {
                        let value: String = if case .typed(let text) = step.expected { text } else { "" }
                        guard io.focused(field, value) else { continue }
                    }
                    if case .typed(let text) = step.expected { focus = (step.point, window, view, text) }
                    else { focus = (step.point, window, old, nil) }
                default: focus = nil
                }
                if step.expected == .selected && step.referenceHit == nil {
                    guard view.time - sent >= 0.16, let window = view.frontWindow else { continue }
                    let area = window.bounds.intersection(view.key.bounds)
                    let top = max(area.minY, step.point.y + 20)
                    guard top < area.maxY else { return .uncertain }
                    let rect = CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top).integral
                    let labels = view.blocks.filter { rect.contains($0.bounds) && $0.confidence >= 0.8 && view.owner(at: $0.center) == window }
                    guard let body = view.crop(rect), try await model.supports(goal: step.goal, content: body, visible: labels.map(\.text)) else { return .uncertain }
                    try Task.checkCancellation()
                    guard let live = try io.read(), live.fresh(view.key, now: clock), live.time >= view.time,
                          live.frontWindow == window, live.proves(step, after: old, sent: sent) else { return .uncertain }
                }
                let evidence = "\(step.summary): verified \(step.expected)"
                return step.finishes ? .achieved(evidence) : .progress(evidence)
            }
            try await Task.sleep(for: .milliseconds(25))
            // Only compare fresh, settled views of the same window; never use a model to bypass focus checks.
            guard view.time - sent > settleTime, step.expected == .semantic || step.expected == .selected,
                  let window = old.frontWindow, view.frontWindow?.id == window.id,
                  let before = old.crop(window.bounds.intersection(old.key.bounds)),
                  let current = view.frontWindow, let after = view.crop(current.bounds.intersection(view.key.bounds)),
                  current.bounds != window.bounds ||
                      old.fingerprint(for: window.bounds.intersection(old.key.bounds)) != view.fingerprint(for: current.bounds.intersection(view.key.bounds)),
                  !Perception.samePixels(before, after) else { continue }
            if let row = old.label(at: step.point, named: step.label), old.navigationTab(row),
               let title = view.title, old.title != title, title.tokens != step.label.tokens { return .uncertain }
            let answer: Assessment
            do {
                answer = try await model.compare(before: before, after: after, step: step)
            } catch {
                // A failed comparison says nothing about whether the posted input took effect.
                try Task.checkCancellation()
                AgentFailure.verification.record(error)
                answer = .uncertain
            }
            try Task.checkCancellation()
            guard let live = try io.read(), !live.obstructed, live.fresh(view.key, now: clock), live.frontWindow == current,
                  live.time >= view.time else { return .uncertain }
            if live.proves(step, after: old, sent: sent) {
                return step.finishes ? .achieved(step.summary) : .progress(step.summary)
            }
            guard live.title == view.title, live.unchanged(from: view, at: step.point) else { return .uncertain }
            if case .progress = answer { return .uncertain }
            return answer
        }
        // Missing scroll evidence is not proof that the page stayed put.
        if step.expected == .scrolled { return .uncertain }
        return sawFrame ? .noEffect : .uncertain
    }
}

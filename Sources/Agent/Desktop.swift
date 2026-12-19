import AppKit
import ApplicationServices

extension AXUIElement {
    func attr<T>(_ key: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else { return nil }
        return value as? T
    }
    var bounds: CGRect? {
        guard let position: AXValue = attr(kAXPositionAttribute), let size: AXValue = attr(kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }
    var title: String { attr(kAXTitleAttribute) ?? "" }
    var role: String { attr(kAXRoleAttribute) ?? "" }
    var enabled: Bool { attr(kAXEnabledAttribute) ?? false }
    var label: String {
        let name = title
        if !name.isEmpty { return name }
        if let description: String = attr(kAXDescriptionAttribute), !description.isEmpty { return description }
        return attr(kAXPlaceholderValueAttribute) ?? ""
    }
    var url: URL? {
        if let value: URL = attr(kAXURLAttribute) { return value }
        return (attr(kAXURLAttribute) as String?).flatMap(URL.init(string:))
    }
    var isSearch: Bool {
        (attr(kAXSubroleAttribute) as String?) == "AXSearchField" || landmarkButton != nil
    }
    var searchButton: AXUIElement? {
        if let button: AXUIElement = attr(kAXSearchButtonAttribute) { return button }
        return landmarkButton
    }
    // Web forms can nest the input and submit button in separate layout groups.
    private var landmarkButton: AXUIElement? {
        var node = self
        for _ in 0..<8 {
            guard let parent: AXUIElement = node.attr(kAXParentAttribute), parent.role == kAXGroupRole else { return nil }
            node = parent
            if (node.attr(kAXSubroleAttribute) as String?) == "AXLandmarkSearch" { break }
        }
        guard (node.attr(kAXSubroleAttribute) as String?) == "AXLandmarkSearch" else { return nil }
        var groups = [node], fields = [AXUIElement](), buttons = [AXUIElement]()
        var budget = 48
        while let group = groups.popLast() {
            let children = group.children
            budget -= children.count
            guard budget >= 0, children.count < 32 else { return nil }
            for child in children {
                let role = child.role
                if role == kAXGroupRole { groups.append(child) }
                else if AXUIElement.kind(for: role) == "field" { fields.append(child) }
                else if role == kAXButtonRole, child.label.caseInsensitiveCompare("Search") == .orderedSame { buttons.append(child) }
            }
        }
        guard fields == [self], buttons.count == 1 else { return nil }
        return buttons[0]
    }
    var kind: String? { Self.kind(for: role) }
    static func kind(for role: String) -> String? {
        switch role {
        case "AXLink": "link"
        case kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole: "button"
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole: "field"
        case kAXScrollAreaRole: "scroll"
        default: nil
        }
    }
    var children: [AXUIElement] {
        var result: CFArray?
        guard AXUIElementCopyAttributeValues(self, kAXChildrenAttribute as CFString, 0, 32, &result) == .success else { return [] }
        return result as? [AXUIElement] ?? []
    }
}

package actor Desktop {
    private let restricted: pid_t?
    private var window: AXUIElement?
    private var elements = [Int: AXUIElement]()
    private var webArea: AXUIElement?
    private var resultsPage: URL?
    private var current: Screen?
    private var revision: UInt64 = 0
    private struct DispatchContext {
        let screen: Screen
        let pid: pid_t
        let window: AXUIElement?
        let focused: AXUIElement?
        let title: String
    }
    private var transaction: DispatchContext?
    private var pid: pid_t = 0
    private var focusedElement: AXUIElement?
    private var apps = [Int: URL]()
    private var installed: [URL]?
    private var effect: Effect?
    private var originalTitle = ""
    private enum Effect {
        case visit(URL, URL)
        case followed(URL)
        case searched(String)
        case visual(Double)
        case open(URL)
        case focus(AXUIElement)
        case typed(AXUIElement, String)
        case scrolled(AXUIElement, Double, down: Bool)
        case change(AXUIElement?, String?)
        case copy(Int)
    }
    nonisolated let feed: ScreenFeed?
    package init(target: pid_t? = nil, feed: ScreenFeed? = nil) {
        restricted = target
        self.feed = feed
    }
    private var app: AXUIElement { AXUIElementCreateApplication(pid) }
    private var frontPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    private var focus: AXUIElement? { app.attr(kAXFocusedUIElementAttribute) }
    private var changed: Issue { Issue("Target changed. Check the window and restart.") }
    private var uncertain: Issue { Issue("Could not verify the effect. Not retrying.") }
    private static let shortcuts: [String: CGKeyCode] = ["find": 3, "selectAll": 0, "copy": 8, "newWindow": 45]

    private func applications() -> [URL] {
        if installed == nil {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            installed = ["/System/Applications", "/System/Applications/Utilities", "/Applications", home + "/Applications"].flatMap {
                (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: $0), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            }.filter { $0.pathExtension == "app" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL)
        var seen: Set<URL> = [Bundle.main.bundleURL]
        return (running + (installed ?? [])).filter { seen.insert($0).inserted }.prefix(100).map { $0 }
    }

    package func observe() throws -> Screen {
        guard Permissions.canControl(), let front = NSWorkspace.shared.frontmostApplication else { throw Issue("Accessibility unavailable.") }
        if let restricted, restricted != front.processIdentifier { throw changed }
        let oldPID = pid, oldWindow = window, oldFocus = focusedElement
        let oldTitle = originalTitle, oldElements = elements, oldApps = apps
        pid = front.processIdentifier
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.15)
        let nextWindow: AXUIElement? = app.attr(kAXFocusedWindowAttribute)
        if restricted != nil, nextWindow == nil || (window != nil && window != nextWindow) { throw changed }
        window = nextWindow
        focusedElement = focus
        originalTitle = window?.title ?? ""
        elements.removeAll()
        apps.removeAll()
        var list = [Control]()
        var blocks = [Block](), links = [Int: URL]()
        var page: URL?, viewport: CGRect?
        var web: AXUIElement?
        var inspectResults = false
        let windowBounds = window?.bounds
        var queue = (window?.children ?? []).map { ($0, false, false, false) }
        let deadline = ContinuousClock.now + .milliseconds(220)
        var index = 0
        while index < queue.count && (web != nil || list.count < 90) && ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let (item, inPage, reply, inMain) = queue[index]
            index += 1
            let role = item.role
            let subrole: String = item.attr(kAXSubroleAttribute) ?? ""
            let isPage = role == "AXWebArea" && web == nil
            if isPage {
                web = item
                page = item.url
                if resultsPage != page { resultsPage = nil }
                if case .searched = effect { inspectResults = true }
                else { inspectResults = resultsPage != nil }
                viewport = item.bounds?.intersection(windowBounds ?? .null)
            }
            let article = subrole == "AXApplicationArticle" || subrole == "AXArticle" || role == "AXArticle"
            let nested = reply || subrole.localizedCaseInsensitiveContains("reply")
            if role == "AXStaticText" || role == "AXHeading" || role == "AXLink" || article {
                let value: String = item.attr(kAXValueAttribute) ?? ""
                let text = value.isEmpty ? item.label : value
                if !text.isEmpty, let box = item.bounds, !box.isEmpty, let area = viewport ?? windowBounds,
                   area.contains(CGPoint(x: box.midX, y: box.midY)) {
                    let kind: Block.Kind = nested ? .reply : article ? .article : role == "AXLink" ? .link : role == "AXHeading" ? .heading : .text
                    blocks.append(Block(text: String(text.prefix(1200)), bounds: box, kind: kind, url: item.url))
                }
            }
            if list.count < 90, let base = AXUIElement.kind(for: role), item.enabled || base == "scroll" || base == "link" {
                let kind = inPage && base == "field" && item.isSearch ? "search" : base
                let label = item.label
                if !label.isEmpty || kind != "button" {
                    let id = list.count + 1
                    list.append(Control(id, kind, label.isEmpty ? kind : String(label.prefix(70))))
                    elements[id] = item
                    if kind == "link", let url = item.url { links[id] = url }
                }
            }
            // Reserve deeper traversal for page content, not navigation or autocomplete menus.
            let main = inMain || (inPage && subrole == "AXLandmarkMain")
            let limit = inspectResults && main ? 900 : 400
            if queue.count < limit, role != "AXStaticText", role != "AXLink" {
                let children = item.children.prefix(limit - queue.count)
                queue.append(contentsOf: children.map { ($0, inPage || isPage, nested, main) })
            }
        }
        if window != nil {
            for field in list where field.role == "field" && elements[field.id] == focusedElement {
                let id = list.count + 1
                list.append(Control(id, "type into field", field.label))
                elements[id] = elements[field.id]
            }
            for key in Self.shortcuts.keys.sorted() { list.append(Control(list.count + 1, "shortcut", key)) }
        }
        for url in applications() {
            let id = list.count + 1
            apps[id] = url
            list.append(Control(id, "app", url.deletingPathExtension().lastPathComponent))
        }
        let title = (front.localizedName ?? "App") + " • " + originalTitle.prefix(100)
        // Even identically labeled controls can have been replaced underneath a decision.
        if pid != oldPID || window != oldWindow || focusedElement != oldFocus || originalTitle != oldTitle
            || oldApps != apps || oldElements != elements || current?.controls != list {
            revision &+= 1
        }
        var screen = Screen(String(title), list, revision: revision)
        if let scroll = list.first(where: { $0.role == "scroll" }), let bar: AXUIElement = elements[scroll.id]?.attr(kAXVerticalScrollBarAttribute),
           let value: Double = bar.attr(kAXValueAttribute), let maximum: Double = bar.attr(kAXMaxValueAttribute) {
            screen.atBottom = value >= maximum
        }
        webArea = web
        screen.page = page
        screen.viewport = viewport
        screen.links = links
        screen.blocks = blocks
        if let feed, transaction == nil || (transaction?.pid == pid && transaction?.window == window) {
            let windows = WindowKey.visible()
            let matches = windows.filter { $0.pid == pid && $0.bounds == windowBounds }
            let key = matches.count == 1 ? matches.first : nil
            feed.retarget(key)
            screen.key = key
            if let key, let sight = feed.latest(for: key) {
                // Transparent overlays can span an entire display. AX hit tests only supplement passive reading, never clicks.
                screen.blocks = Perception.merge(screen.blocks, sight, windows: windows) { box in
                    guard windows.contains(key), let window else { return false }
                    var hit: AXUIElement?
                    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(box.midX), Float(box.midY), &hit) == .success,
                          let hit else { return false }
                    return hit == window || (hit.attr(kAXWindowAttribute) as AXUIElement?) == window
                }
                screen.frameTime = sight.time
                screen.scale = sight.scale
                for line in screen.blocks where line.confidence >= 0.8 && (line.kind == .pixel || line.kind == .icon) {
                    if !list.contains(where: { $0.label.caseInsensitiveCompare(line.text) == .orderedSame }) {
                        screen.pixels[-screen.pixels.count - 1] = line
                    }
                }
            }
        }
        if let old = current?.key, transaction == nil, old.pid == pid, oldWindow == window, old != screen.key, feed != nil {
            throw changed
        }
        current = screen
        return screen
    }

    package func perform(_ action: Action, on screen: Screen) async throws {
        guard screen.authorized == action || restricted != nil else { throw Authorization.Reason.review }
        if restricted != nil {
            guard case .press = action, action.target(on: screen)?.role == "button" else { throw changed }
        }
        guard let control = action.target(on: screen), current == screen, transaction == nil,
              frontPID == pid, focusedElement == focus, (app.attr(kAXFocusedWindowAttribute) as AXUIElement?) == window,
              (window?.title ?? "") == originalTitle else { throw changed }
        transaction = DispatchContext(screen: screen, pid: pid, window: window, focused: focusedElement, title: originalTitle)
        effect = nil
        defer { if effect == nil { transaction = nil } }
        try Task.checkCancellation()
        if case .visit(let url, _) = action {
            guard Navigation.safe(url), url.path == "/", url.query == nil, url.fragment == nil,
                  let browser = NSWorkspace.shared.urlForApplication(toOpen: url) else { throw changed }
            try Task.checkCancellation()
            guard NSWorkspace.shared.open(url) else { throw uncertain }
            effect = .visit(url, browser)
            return
        }
        if case .visual(let id) = action {
            guard let key = screen.key, let feed, let block = screen.pixels[id],
                  let fresh = feed.latest(for: key), fresh.scale == screen.scale,
                  fresh.blocks.filter({ $0.text.lowercased() == block.text.lowercased() }) == [block],
                  key.exposed(block.bounds, in: WindowKey.visible()), window?.bounds == key.bounds,
                  try await feed.matches(fresh, block: block), frontPID == pid, focus == focusedElement,
                  current == screen, key.exposed(block.bounds, in: WindowKey.visible()) else { throw changed }
            let point = CGPoint(x: block.bounds.midX, y: block.bounds.midY)
            guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else { throw changed }
            try Task.checkCancellation()
            effect = .visual(ProcessInfo.processInfo.systemUptime)
            for event in [down, up] {
                event.setIntegerValueField(.eventSourceUserData, value: 0x534B59)
                event.postToPid(pid)
            }
            return
        }
        if case .open = action {
            guard let url = apps[control.id], InstalledApp.named(control.label)?.url == url, FileManager.default.fileExists(atPath: url.path) else { throw changed }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            try Task.checkCancellation()
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            effect = .open(url)
            return
        }
        guard let window else { throw changed }
        if case .shortcut(let name) = action {
            guard let code = Self.shortcuts[name], let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { throw changed }
            effect = name == "copy" ? .copy(NSPasteboard.general.changeCount) : .change(nil, nil)
            try Task.checkCancellation()
            for event in [down, up] {
                event.flags = .maskCommand
                event.setIntegerValueField(.eventSourceUserData, value: 0x534B59)
                event.postToPid(pid)
            }
            return
        }
        let kind = ["type into field", "search"].contains(control.role) ? "field" : control.role
        guard let item = elements[control.id], item.kind == kind,
              (item.label.isEmpty ? control.role : item.label) == control.label || (item.label.isEmpty && control.role == "type into field" && control.label == "field"),
              let owner: AXUIElement = item.attr(kAXWindowAttribute), CFEqual(owner, window),
              item.enabled || control.role == "scroll" || control.role == "link" else { throw changed }
        try Task.checkCancellation()
        switch action {
        case .search(_, let url, let query):
            guard control.role == "search", item.isSearch, Navigation.safe(url), !query.isEmpty,
                  query.count <= 200, !query.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  screen.page == url, try observe() == screen, (item.attr(kAXValueAttribute) as String?) == "",
                  let rect = item.bounds, screen.viewport?.contains(rect) == true else { throw changed }
            var actions: CFArray?
            AXUIElementCopyActionNames(item, &actions)
            let confirm = (actions as? [String])?.contains("AXConfirm") == true
            let button = item.searchButton
            guard confirm || (button?.enabled == true && button?.role == kAXButtonRole && (button?.attr(kAXWindowAttribute) as AXUIElement?) == window) else {
                throw Issue("No verified search submission control.")
            }
            try Task.checkCancellation()
            guard AXUIElementSetAttributeValue(item, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw uncertain }
            // Some browsers acknowledge the request before moving accessibility focus.
            let deadline = ContinuousClock.now + .milliseconds(350)
            let targetPID = pid, targetWindow = window, targetPage = webArea
            while focus != item && ContinuousClock.now < deadline {
                guard frontPID == targetPID, window == targetWindow else { throw changed }
                try await waitForChange(targetPID)
            }
            try Task.checkCancellation()
            guard frontPID == targetPID, pid == targetPID, window == targetWindow, webArea == targetPage, targetPage?.url == url,
                  (app.attr(kAXFocusedWindowAttribute) as AXUIElement?) == targetWindow,
                  focus == item, item.isSearch, (item.attr(kAXValueAttribute) as String?) == "",
                  AXUIElementSetAttributeValue(item, kAXValueAttribute as CFString, query as CFString) == .success else { throw uncertain }
            try Task.checkCancellation()
            guard try observe().page == url, focus == item, frontPID == pid, item.isSearch,
                  (item.attr(kAXValueAttribute) as String?) == query, (app.attr(kAXFocusedWindowAttribute) as AXUIElement?) == window else { throw uncertain }
            try Task.checkCancellation()
            if confirm {
                guard AXUIElementPerformAction(item, "AXConfirm" as CFString) == .success else { throw uncertain }
            } else {
                guard let button, item.searchButton == button, button.enabled,
                      AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { throw uncertain }
            }
            effect = .searched(query)
        case .press:
            if kind == "link" {
                guard let url = item.url, screen.links[control.id] == url, Navigation.safe(url) else { throw changed }
            }
            if let link = screen.links[control.id] { effect = .followed(link) }
            else { effect = .change(item, item.attr(kAXValueAttribute).map { String(describing: $0 as NSObject) }) }
            try Task.checkCancellation()
            guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { throw uncertain }
        case .focus:
            guard AXUIElementSetAttributeValue(item, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw uncertain }
            effect = .focus(item)
        case .type(_, let text):
            guard focus == item, !text.isEmpty, text.count <= 500, !text.contains(where: \.isNewline),
                  let value: NSString = item.attr(kAXValueAttribute), value.length < 100_000,
                  let selection: AXValue = item.attr(kAXSelectedTextRangeAttribute) else { throw changed }
            var range = CFRange()
            guard AXValueGetValue(selection, .cfRange, &range), range.location >= 0, range.length >= 0,
                  range.location <= value.length, range.length <= value.length - range.location else { throw changed }
            try Task.checkCancellation()
            guard AXUIElementSetAttributeValue(item, kAXSelectedTextAttribute as CFString, text as CFString) == .success else { throw uncertain }
            effect = .typed(item, value.replacingCharacters(in: NSRange(location: range.location, length: range.length), with: text))
        case .scroll(_, let direction):
            guard ["up", "down"].contains(direction), let bar: AXUIElement = item.attr(kAXVerticalScrollBarAttribute),
                  let offset: Double = bar.attr(kAXValueAttribute) else { throw Issue("No accessible scroll bar.") }
            let down = direction == "down"
            let op = down ? kAXIncrementAction : kAXDecrementAction
            var names: CFArray?
            AXUIElementCopyActionNames(bar, &names)
            if (names as? [String])?.contains(op) == true {
                try Task.checkCancellation()
                guard AXUIElementPerformAction(bar, op as CFString) == .success else { throw uncertain }
            } else {
                // Native scrollers may expose only a writable position, not increment/decrement.
                var writable: DarwinBoolean = false
                let minimum: Double = bar.attr(kAXMinValueAttribute) ?? 0
                let maximum: Double = bar.attr(kAXMaxValueAttribute) ?? 1
                guard AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &writable) == .success,
                      writable.boolValue, minimum < maximum, offset >= minimum, offset <= maximum else {
                    throw Issue("This scroll bar cannot be moved through Accessibility.")
                }
                let delta = (maximum - minimum) * (down ? 0.1 : -0.1)
                let next = min(maximum, max(minimum, offset + delta))
                guard next != offset else { throw Issue("Already at the scroll limit.") }
                try Task.checkCancellation()
                guard AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: next)) == .success else { throw uncertain }
            }
            effect = .scrolled(bar, offset, down: down)
        default: throw changed
        }
    }

    package func verify(after screen: Screen) async throws -> String {
        guard let effect, let transaction, transaction.screen == screen else { throw uncertain }
        defer { self.effect = nil; self.transaction = nil }
        // A stream update can install a different AX tree while verification is suspended.
        let pid = transaction.pid, window = transaction.window, focusedElement = transaction.focused
        let originalTitle = transaction.title, app = AXUIElementCreateApplication(pid)
        let timeout: Int = switch effect { case .visit, .searched, .followed: 12; case .visual: 4; default: 1 }
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if case .visit(let url, let browser) = effect {
                if NSWorkspace.shared.frontmostApplication?.bundleURL == browser {
                    let view = try observe()
                    if let page = view.page, Navigation.reached(page, destination: url), !view.blocks.isEmpty { return "Destination verified" }
                }
            } else if case .open(let url) = effect {
                if NSWorkspace.shared.frontmostApplication?.bundleURL == url { return "Frontmost" }
            } else {
                let focus: AXUIElement? = app.attr(kAXFocusedUIElementAttribute)
                guard frontPID == pid else { throw changed }
                switch effect {
                case .followed(let link):
                    let view = try observe()
                    if view.page == link, view.page != screen.page, !view.blocks.isEmpty { return "Link verified" }
                case .searched(let query):
                    guard (app.attr(kAXFocusedWindowAttribute) as AXUIElement?) == window else { throw changed }
                    let view = try observe()
                    if Navigation.results(view, after: screen, query: query) {
                        resultsPage = view.page
                        return "Results verified"
                    }
                case .visual(let time):
                    let view = try observe()
                    guard view.key == screen.key else { throw changed }
                    if let date = view.frameTime, date > time, view.blocks.contains(where: { line in !screen.blocks.contains(where: { $0.text == line.text }) }) { return "Visible content changed" }
                case .focus(let item): if focus == item { return "Focused" }
                case .typed(let item, let expected): if item.attr(kAXValueAttribute) == expected { return "Inserted" }
                case .scrolled(let bar, let old, let down):
                    if let value: Double = bar.attr(kAXValueAttribute), down ? value > old : value < old { return "Scrolled" }
                case .copy(let count): if NSPasteboard.general.changeCount != count { return "Copied" }
                case .change(let item, let old):
                    if let next: AXUIElement = app.attr(kAXFocusedWindowAttribute) {
                        if next != window && restricted != nil { throw changed }
                        let title = next.title
                        if next != window || title != originalTitle { return title }
                    }
                    if let item, let value: NSObject = item.attr(kAXValueAttribute), String(describing: value) != old { return "Value changed" }
                    if let focus, focus != focusedElement { return "Focus changed" }
                default: break
                }
            }
            try await waitForChange(pid)
        }
        throw uncertain
    }
}

// Keep the AX run loop and blocking Mach messages off the main actor.
private func waitForChange(_ pid: pid_t) async throws {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            var observer: AXObserver?
            if AXObserverCreate(pid, { _, _, _, _ in }, &observer) == .success, let observer {
                let app = AXUIElementCreateApplication(pid)
                for name in [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification, kAXValueChangedNotification] {
                    AXObserverAddNotification(observer, app, name as CFString, nil)
                }
                let source = AXObserverGetRunLoopSource(observer)
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
                CFRunLoopRunInMode(.defaultMode, 0.04, true)
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode)
            } else { Thread.sleep(forTimeInterval: 0.04) }
            continuation.resume()
        }
    }
    try Task.checkCancellation()
}

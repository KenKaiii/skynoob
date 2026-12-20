import AppKit

enum VisibleReference {
    struct Candidate: Equatable, Sendable {
        let role: String
        let name: String
        let bounds: CGRect
        var card: CGRect?
        var headline = false
        var url: URL?
        var expanded = false
        var enabled = true
        enum State: Equatable, Sendable { case momentary, toggle(Bool), unknown }
        var state: State = .momentary
        var toolbar = false
        var symbol: CGRect?
        var field: Bool { ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(role) }
        var visual: Bool { role.hasPrefix("visual") }
        func sameIdentity(_ live: String) -> Bool {
            if name == live { return true }
            guard case .toggle = state else { return false }
            guard let subject = name.tokens.firstIndex(of: "this"), subject > 0,
                  let count = name.tokens.firstIndex(where: { $0.first?.isNumber == true }), count > subject + 1,
                  live.tokens.starts(with: name.tokens.prefix(count)) else { return false }
            func identity(_ value: String) -> [String] {
                value.replacingOccurrences(of: #"\b[0-9]+(?:[.,][0-9]+)*\b"#, with: "#", options: .regularExpression).tokens
            }
            return !identity(name).isEmpty && identity(name) == identity(live) && name.contains(where: \.isNumber) && live.contains(where: \.isNumber)
        }
        var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    }
}

struct ReferenceHit: Equatable, Sendable {
    let target: VisibleReference.Candidate
    let point: CGPoint
    let window: WindowKey
    var sourcePage: URL?
    var groups: [CGRect] = []
    var peers: [VisibleReference.Candidate] = []
    var visualLabel: Bool { target.role == "visualLabel" }
    var pictureOnly: Bool { target.role == "visualCard" }
}

enum VisibleControls {
    typealias Candidate = VisibleReference.Candidate
    private static func application(_ window: WindowKey) -> AXUIElement? {
        guard Permissions.canControl(), NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid else { return nil }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        return app
    }

    private static func state(_ item: AXUIElement, role: String) -> Candidate.State {
        guard ["AXCheckBox", "AXRadioButton", "AXSwitch", "AXButton", "AXToggleButton"].contains(role) else { return .momentary }
        if let number: NSNumber = item.attr(kAXValueAttribute) {
            if number == 0 { return .toggle(false) }
            if number == 1 { return .toggle(true) }
            return .unknown
        }
        if let pressed: Bool = item.attr("AXPressed") { return .toggle(pressed) }
        if let selected: Bool = item.attr(kAXSelectedAttribute) { return .toggle(selected) }
        let subrole: String = item.attr(kAXSubroleAttribute) ?? ""
        return role == "AXButton" && !["AXToggle", "AXToggleButton", "AXSwitch"].contains(subrole) ? .momentary : .unknown
    }

    private static func name(_ item: AXUIElement) -> String {
        let label = item.label
        if !label.isEmpty { return label }
        return item.attr(kAXHelpAttribute) ?? ""
    }

    private static func element(at point: CGPoint, in app: AXUIElement, matching candidate: Candidate, afterToggle: Bool = false) -> AXUIElement? {
        var node: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &node) == .success else { return nil }
        for _ in 0..<6 {
            guard let item = node else { break }
            if item.role == candidate.role {
                let live = name(item)
                guard item.bounds == candidate.bounds, afterToggle ? candidate.sameIdentity(live) : live == candidate.name,
                      item.enabled, item.url == candidate.url else { return nil }
                return item
            }
            if item.kind != nil && item.role != "AXScrollArea" { return nil }
            node = item.attr(kAXParentAttribute)
        }
        return nil
    }

    static func current(_ hit: ReferenceHit) -> Bool {
        guard let app = application(hit.window) else { return false }
        guard let item = element(at: hit.point, in: app, matching: hit.target) else { return false }
        return state(item, role: hit.target.role) == hit.target.state && (hit.sourcePage == nil || page(at: hit.point, app: app) == hit.sourcePage)
    }

    static func focused(_ hit: ReferenceHit, text: String) -> Bool {
        guard current(hit), let app = application(hit.window),
              let item = element(at: hit.point, in: app, matching: hit.target),
              item.attr(kAXFocusedAttribute) == true, let value: String = item.attr(kAXValueAttribute) else { return false }
        return value == text
    }

    static func toggled(_ hit: ReferenceHit) -> Bool {
        guard case .toggle(let prior) = hit.target.state, let app = application(hit.window),
              let item = element(at: hit.point, in: app, matching: hit.target, afterToggle: true),
              hit.sourcePage == nil || page(at: hit.point, app: app) == hit.sourcePage else { return false }
        return state(item, role: hit.target.role) == .toggle(!prior)
    }

    static func browserDocument(_ view: Sight) -> URL? {
        guard let window = view.frontWindow, window.exposed(view.activeRegion, in: view.windows),
              let app = application(window), let focused: AXUIElement = app.attr(kAXFocusedWindowAttribute),
              let bounds = focused.bounds, abs(bounds.minX - window.bounds.minX) < 4,
              abs(bounds.minY - window.bounds.minY) < 4, abs(bounds.width - window.bounds.width) < 4,
              abs(bounds.height - window.bounds.height) < 4 else { return nil }
        if let document: String = focused.attr(kAXDocumentAttribute), let url = URL(string: document) { return url }
        // Only the outer document belongs to the tab; a nested frame is not a navigation receipt.
        var node: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(bounds.midX), Float(bounds.midY), &node) == .success else { return nil }
        var outer: URL?
        for _ in 0..<32 {
            guard let item = node else { break }
            if CFEqual(item, focused) { return outer }
            if item.role == "AXWebArea" { outer = item.url }
            node = item.attr(kAXParentAttribute)
        }
        return nil
    }

    private static func page(at point: CGPoint, app: AXUIElement) -> URL? {
        var node: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &node) == .success else { return nil }
        for _ in 0..<24 {
            guard let item = node else { break }
            if item.role == "AXWebArea" { return item.url }
            node = item.attr(kAXParentAttribute)
        }
        return nil
    }

    static func reachedLink(_ link: URL, page: URL) -> Bool {
        guard Navigation.reached(page, destination: link),
              let target = URLComponents(url: link, resolvingAgainstBaseURL: false),
              let actual = URLComponents(url: page, resolvingAgainstBaseURL: false),
              target.percentEncodedPath == actual.percentEncodedPath, target.fragment == actual.fragment else { return false }
        // Sites can add tracking parameters. The link's own keys and values must survive exactly.
        let required = target.queryItems ?? [], observed = actual.queryItems ?? []
        return required.allSatisfy { expected in
            observed.filter { $0.name == expected.name } == [expected]
        }
    }

    static func followed(_ hit: ReferenceHit, previous: Sight, current view: Sight) -> Bool {
        guard let url = hit.target.url, let original = hit.sourcePage, !reachedLink(url, page: original),
              let app = application(hit.window), let current = page(at: hit.point, app: app), current != original else { return false }
        if reachedLink(url, page: current) { return true }
        return confirmedRedirect(from: url, to: current, name: hit.target.name, oldTitle: previous.title, title: view.title)
    }

    static func confirmedRedirect(from link: URL, to page: URL, name: String, oldTitle: String?, title: String?) -> Bool {
        // A redirect can drop transient query items. Require both preserved identity and new page content.
        guard Navigation.reached(page, destination: link), let title, oldTitle != title,
              let expected = URLComponents(url: link, resolvingAgainstBaseURL: false),
              let current = URLComponents(url: page, resolvingAgainstBaseURL: false),
              current.percentEncodedPath == expected.percentEncodedPath, expected.fragment == current.fragment,
              let original = expected.queryItems, let actual = current.queryItems, !actual.isEmpty,
              actual.allSatisfy({ item in original.filter { $0.name == item.name } == [item] }),
              actual.contains(where: { ($0.value?.count ?? 0) >= 8 }) else { return false }
        let words = name.tokens
        guard words.count >= 3 else { return false }
        return (0...words.count - 3).contains { i in
            let phrase = words[i...i+2].joined(separator: " ")
            return phrase.count >= 12 && title.mentions(phrase) && oldTitle?.mentions(phrase) != true
        }
    }

    static func expanded(_ hit: ReferenceHit) -> Bool {
        guard !hit.target.expanded, let app = application(hit.window), let item = element(at: hit.point, in: app, matching: hit.target) else { return false }
        return item.attr(kAXExpandedAttribute) == true
    }

    static func inventory(_ view: Sight) throws -> ControlScene {
        guard let window = view.frontWindow else { return ControlScene() }
        var scene = try scan(view)?.scene ?? ControlScene()
        scene.checkPoint = { point, candidate in
            guard let app = application(window) else { return }
            var node: AXUIElement?
            let result = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &node)
            guard result == .success || result == .noValue || result == .attributeUnsupported else { throw Authorization.Reason.window }
            for _ in 0..<16 {
                guard let item = node else { break }
                guard (item.attr(kAXEnabledAttribute) as Bool?) != false else { throw Authorization.Reason.target }
                if item.role == "AXWindow" || item.role == "AXApplication" { break }
                if (item.kind != nil && item.role != "AXScrollArea") || ["AXMenuItem", "AXSwitch", "AXToggleButton"].contains(item.role) {
                    guard let candidate, candidate.role == item.role, candidate.bounds == item.bounds,
                          name(item) == candidate.name, state(item, role: item.role) == candidate.state else { throw Authorization.Reason.target }
                    break
                }
                node = item.attr(kAXParentAttribute)
            }
        }
        scene.sourcePage = { point in
            guard let app = application(window) else { return nil }
            return page(at: point, app: app)
        }
        return scene
    }

    private static func scan(_ view: Sight) throws -> (scene: ControlScene, app: AXUIElement)? {
        guard let window = view.frontWindow, !view.obstructed, let app = application(window) else { return nil }
        guard let focused: AXUIElement = app.attr(kAXFocusedWindowAttribute), let frame = focused.bounds,
              abs(frame.minX - window.bounds.minX) < 4, abs(frame.minY - window.bounds.minY) < 4,
              abs(frame.width - window.bounds.width) < 4, abs(frame.height - window.bounds.height) < 4 else { return nil }
        let deadline = ContinuousClock.now + .milliseconds(650)
        var nodes = [(focused, false, CGRect?.none, false, 0)], index = 0
        var scene = ControlScene()
        var siblingGroups = [Int: [CGRect]]()
        while index < nodes.count {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline, nodes.count <= 2400 else { throw PlanningFailure.grounding }
            let (item, heading, parent, toolbar, parentID) = nodes[index]
            index += 1
            let role = item.role
            if ["AXStaticText", "AXWebAreaPlaceholder"].contains(role) { continue }
            let controls = ["AXTextField", "AXComboBox", "AXTextArea", "AXSearchField", "AXButton", "AXLink",
                            "AXPopUpButton", "AXRadioButton", "AXCheckBox", "AXSwitch", "AXToggleButton", "AXMenuItem", "AXImage"]
            if controls.contains(role), let box = item.bounds, box.width >= 10, box.height >= 10,
               window.bounds.contains(box), view.key.bounds.contains(box) {
                var candidate = Candidate(role: role, name: name(item), bounds: box, card: parent, headline: heading, toolbar: toolbar)
                candidate.url = item.url
                candidate.expanded = item.attr(kAXExpandedAttribute) ?? false
                candidate.enabled = item.enabled
                candidate.state = state(item, role: role)
                scene.items.append(candidate)
                continue
            }
            var group = parent
            if ["AXGroup", "AXRow", "AXCell", "AXListItem", "AXArticle"].contains(role), let rect = item.bounds {
                if !rect.isEmpty && !window.bounds.intersects(rect) { continue }
                do {
                    if parent == nil, rect.width >= 100, rect.height >= 48, rect.height <= window.bounds.height * 0.85,
                       ["AXArticle", "AXListItem", "AXRow", "AXCell"].contains(role) || (item.attr(kAXSubroleAttribute) as String?) == "AXDocumentArticle" {
                        group = rect
                        scene.cards.append(rect)
                    } else if parent == nil, !toolbar, role == "AXGroup", rect.width >= 100,
                              rect.height >= 48, rect.height <= window.bounds.height * 0.85 {
                        siblingGroups[parentID, default: []].append(rect)
                    }
                }
            }
            var children: CFArray?
            let limit = 2400 - nodes.count
            guard AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, limit + 1, &children) == .success,
                  let kids = children as? [AXUIElement] else { continue }
            guard kids.count <= limit else { throw PlanningFailure.grounding }
            nodes.append(contentsOf: kids.map { ($0, heading || role == "AXHeading", group, toolbar || role == "AXToolbar", index) })
        }
        if scene.cards.isEmpty {
            scene.bindRepeatedGroups(Array(siblingGroups.values))
        }
        return (scene, app)
    }

}

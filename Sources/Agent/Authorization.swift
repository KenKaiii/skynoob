import AppKit

enum Authorization: Equatable {
    case automatic, review, blocked

    enum Reason: String, Error {
        case window, target, submission, review
        var message: String {
            switch self {
            case .window: "Target window changed or covered"
            case .target: "Target unclear · name the control"
            case .submission: "Pressing Return is not supported yet"
            case .review: "Action not supported"
            }
        }
    }

    static func decide(_ step: VisualStep, request: String, screen: Screen, final: Bool) -> Self {
        var reason = Reason.review
        return evaluate(step, request: request, screen: screen, final: final, reason: &reason)
    }

    static func evaluate(_ step: VisualStep, request: String, screen: Screen, final: Bool, reason: inout Reason) -> Self {
        reason = .target
        guard final else { return .review }
        guard let view = screen.sight, !view.obstructed, let window = view.frontWindow,
              view.owner(at: step.point) == window, window.pid == view.key.pid else { reason = .window; return .blocked }
        guard step.binding == screen.observation, step.goal == request else { return .blocked }
        if let direct = step.direct {
            guard direct.frame.observation == step.binding, direct.frame.matches(view, original: true),
                  step.targetID == 0, step.point == direct.point, step.destinationHit == nil || direct.end == step.destinationHit?.point,
                  !step.purpose.isEmpty else { return .blocked }
            if case .drag(let end) = step.input {
                guard end == direct.end else { return .blocked }
            } else if direct.end != nil { return .blocked }
            for point in [direct.point, direct.end].compactMap({ $0 }) {
                guard view.owner(at: point) == window else { reason = .window; return .blocked }
            }
        }
        for hit in [step.referenceHit, step.destinationHit].compactMap({ $0 }) {
            let item = hit.target
            guard hit.window == window, step.direct == nil ? hit.point == item.center : item.bounds.contains(hit.point), item.enabled, item.state != .unknown,
                  view.owner(at: hit.point) == window, window.exposed(item.bounds, in: view.windows),
                  view.key.bounds.contains(item.bounds) else { return .blocked }
        }
        let hit = step.referenceHit
        if let hit {
            guard hit.point == step.point, step.label == hit.target.name, step.targetID > 0 || step.direct != nil else { return .blocked }
        }
        if step.input == .submit { reason = .submission; return .review }
        guard let effect = step.assessed else { reason = .review; return .review }
        switch step.input {
        case .hover: return (hit != nil || step.direct != nil) && effect == .point ? .automatic : .blocked
        case .scroll(let down): return effect == (down ? .down : .up) ? .automatic : .blocked
        case .find: return effect == .find ? .automatic : .blocked
        case .key(let key): return (key == .zoomIn && effect == .zoomIn) || (key == .zoomOut && effect == .zoomOut) ? .automatic : .blocked
        case .click:
            if step.direct != nil, hit == nil || (hit?.target.visual == true && hit?.target.state == .momentary) {
                if effect == .canvas && step.expected == .semantic && step.desired == nil {
                    return .automatic
                }
                if effect == .navigate && step.expected == .selected { return .automatic }
                if effect == .menu && step.expected == .menu { return .automatic }
                if let desired = step.desired, effect == (desired ? .enable : .disable), step.expected == .semantic { return .automatic }
                return .blocked
            }
            guard let item = hit?.target else { return .blocked }
            if step.expected == .caret {
                guard effect == .focus, item.field else { return .blocked }
                return .automatic
            }
            guard !item.field else { return .blocked }
            if case .toggle(let old) = item.state {
                guard step.desired == !old, effect == (old ? .disable : .enable), step.expected == .semantic else { return .blocked }
                return .automatic
            }
            guard item.state == .momentary else { return .blocked }
            if step.expected == .menu && effect == .menu && !item.expanded { return .automatic }
            guard step.expected == .selected, effect == .navigate,
                  item.toolbar || item.role == "AXMenuItem" || item.role == "AXLink" || item.role == "AXButton" || item.visual else { return .blocked }
            return .automatic
        case .drag(let end):
            guard effect == .drag, hit?.target.field != true, step.destinationHit?.target.field != true else { return .blocked }
            if step.direct == nil {
                guard let source = hit, let target = step.destinationHit, target.point == end,
                      !source.target.bounds.intersects(target.target.bounds) else { return .blocked }
            } else {
                guard [hit, step.destinationHit].compactMap({ $0 }).allSatisfy({
                    $0.target.state == .momentary && $0.target.url == nil && !$0.target.toolbar
                }) else { return .blocked }
            }
            return .automatic
        case .type(let text):
            guard effect == .type, hit?.target.field == true, screen.memory.focus == step.point,
                  !text.isEmpty, text.utf16.count <= 200, request.contains(text), step.expected == .typed(text),
                  !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return .blocked }
            return .automatic
        default: return .blocked
        }
    }

    static func require(_ action: Action, on screen: Screen, request: String) throws {
        switch action {
        case .interact(let step):
            var reason = Reason.review
            guard evaluate(step, request: request, screen: screen, final: true, reason: &reason) == .automatic else { throw reason }
        case .launch(let name):
            let catalog = screen.applications ?? InstalledApp.catalog
            guard catalog.filter({ $0.name == name }).count == 1 else { throw Reason.target }
        case .visit(let url, false):
            guard let host = url.host, Navigation.destination(host, request: request, memory: screen.memory) == url else { throw Reason.target }
        case .open:
            guard let c = action.target(on: screen), c.role == "app", InstalledApp.named(c.label) != nil else { throw Reason.target }
        case .scroll(_, let direction):
            guard action.target(on: screen)?.role == "scroll", ["up", "down"].contains(direction) else { throw Reason.target }
        case .press(let id):
            guard let c = action.target(on: screen), c.role == "link", screen.links[id] != nil else { throw Reason.review }
        case .focus, .type:
            guard let c = action.target(on: screen) else { throw Reason.target }
            if case .type(_, let text) = action {
                guard c.role == "type into field", !text.isEmpty, request.contains(text) else { throw Reason.target }
            } else if !["field", "search"].contains(c.role) { throw Reason.target }
        case .read: break
        default: throw Reason.review
        }
    }
}

struct InstalledApp: Sendable, Equatable {
    let name: String
    let url: URL
    static let catalog: [InstalledApp] = {
        let roots = ["/System/Applications", "/System/Applications/Utilities", "/Applications"]
        return roots.flatMap { root in
            let entries = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            return (entries ?? []).compactMap { file -> InstalledApp? in
                guard file.pathExtension == "app", file != Bundle.main.bundleURL, file.resolvingSymlinksInPath().deletingLastPathComponent().path == root else { return nil }
                return InstalledApp(name: file.deletingPathExtension().lastPathComponent, url: file)
            }
        }
    }()
    static func named(_ name: String) -> InstalledApp? {
        let matches = catalog.filter { $0.name == name }
        return matches.count == 1 ? matches[0] : nil
    }
}

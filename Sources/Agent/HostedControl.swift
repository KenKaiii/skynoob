import ApplicationServices
import Foundation

// A hosted view can receive accessibility actions even when the window that embeds it ignores posted events.
@MainActor struct HostedControl {
    let window: AXUIElement
    private let path: [(element: AXUIElement, role: String)]
    var pid: pid_t { Reach.owner(window) }

    init?(_ element: AXUIElement) {
        // These controls advertise AXWindow but return no value. The host is still in the parent chain.
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &value) == .noValue else { return nil }
        var nodes = [(AXUIElement, String)](), current = element
        for _ in 0..<20 {
            let role = Reach.text(current, kAXRoleAttribute)
            switch role {
            case kAXSheetRole, kAXWindowRole:
                window = current
                path = nodes
                return
            case kAXApplicationRole, "AXWebArea": return nil
            default: nodes.append((current, role))
            }
            guard let parent: AXUIElement = current.attr(kAXParentAttribute) else { return nil }
            current = parent
        }
        return nil
    }

    private static func writable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var canSet = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &canSet) == .success && canSet.boolValue
    }

    struct Part {
        var role: String
        var actions: [String] = []
        var editable = false
        var selectsChildren = false
    }

    enum Click: Equatable {
        case action(Int, String), focus(Int), select(Int), selectChild(Int, in: Int)

        static func resolve(_ path: [Part], right: Bool, count: Int) -> Self? {
            if right {
                return path.firstIndex { $0.actions.contains(kAXShowMenuAction) }.map { .action($0, kAXShowMenuAction) }
            }
            if count == 2, let index = path.firstIndex(where: { $0.actions.contains("AXOpen") }) { return .action(index, "AXOpen") }
            var item: Int?
            for (index, part) in path.enumerated() {
                if part.actions.contains(kAXPressAction) { return .action(index, kAXPressAction) }
                if part.editable { return .focus(index) }
                if part.role == kAXRowRole { return .select(index) }
                if part.role == kAXListRole {
                    // In a sectioned collection the outer list selects the item, not its section or the image inside it.
                    guard index > 0 else { return nil }
                    if item == nil { item = index - 1 }
                    if let item, part.selectsChildren { return .selectChild(item, in: index) }
                }
            }
            return nil
        }
    }

    enum Delivery { case accepted, unconfirmed }

    func click(right: Bool, count: Int) throws -> Delivery? {
        let parts = path.map { element, role in
            Part(role: role, actions: Reach.actions(element), editable: Self.writable(element, kAXSelectedTextAttribute),
                 selectsChildren: role == kAXListRole && Self.writable(element, kAXSelectedChildrenAttribute))
        }
        guard let click = Click.resolve(parts, right: right, count: count) else { return nil }
        let result: AXError
        switch click {
        case .action(let index, let name):
            result = AXUIElementPerformAction(path[index].element, name as CFString)
            // Opening an item or dismissing a sheet can invalidate the reply. Never send a second click through it.
            if result == .cannotComplete || result == .attributeUnsupported { return .unconfirmed }
        case .focus(let index):
            result = AXUIElementSetAttributeValue(path[index].element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        case .select(let index):
            let row = path[index].element
            result = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
            if result != .success, row.attr(kAXSelectedAttribute) == true { return .accepted }
        case .selectChild(let item, let index):
            let list = path[index].element, child = path[item].element
            result = AXUIElementSetAttributeValue(list, kAXSelectedChildrenAttribute as CFString, [child] as CFArray)
            // Changing columns can produce an error even though the selection took effect.
            if result != .success, let selected: [AXUIElement] = list.attr(kAXSelectedChildrenAttribute), selected == [child] { return .accepted }
        }
        guard result == .success else { throw Issue("the hosted control did not take the click (\(result.rawValue))") }
        return .accepted
    }

    static func editor(in pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let field: AXUIElement = app.attr(kAXFocusedUIElementAttribute), HostedControl(field)?.pid == pid,
              writable(field, kAXSelectedTextAttribute) else { return nil }
        return field
    }

    static func selectAll(in field: AXUIElement) throws {
        guard let count: Int = field.attr(kAXNumberOfCharactersAttribute) else { throw Issue("could not measure the text selection") }
        var range = CFRange(location: 0, length: count)
        guard let value = AXValueCreate(.cfRange, &range),
              AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value) == .success else { throw Issue("could not select the text") }
    }

    func scroll(dx: Int, dy: Int) throws -> Bool {
        guard (dx == 0) != (dy == 0) else { return false }
        let vertical = dy != 0
        let attribute = vertical ? kAXVerticalScrollBarAttribute : kAXHorizontalScrollBarAttribute
        for (content, pane) in zip(path, path.dropFirst()) where pane.role == kAXScrollAreaRole {
            guard let bar: AXUIElement = pane.element.attr(attribute), Self.writable(bar, kAXValueAttribute), let position: Double = bar.attr(kAXValueAttribute),
                  let frame = pane.element.bounds, let inner = content.element.bounds else { continue }
            let distance = vertical ? inner.height - frame.height : inner.width - frame.width
            guard distance > 0 else { continue }
            let next = min(1, max(0, position + Double(vertical ? dy : dx) / distance))
            guard AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: next)) == .success else { throw Issue("could not move the scroll bar") }
            return true
        }
        return false
    }
}

import AppKit
import ApplicationServices

extension AXUIElement {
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
    var children: [AXUIElement] {
        var result: CFArray?
        guard AXUIElementCopyAttributeValues(self, kAXChildrenAttribute as CFString, 0, 32, &result) == .success else { return [] }
        return result as? [AXUIElement] ?? []
    }
}

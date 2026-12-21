import AppKit
import Testing
@testable import Agent

struct WindowKeyTests {
    @Test func cursorCannotStealTargetOwnership() {
        func window(_ id: CGWindowID, _ layer: CGWindowLevel) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid_t(2), kCGWindowNumber as String: id, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 30, height: 40).dictionaryRepresentation]
        }
        let rows = [window(1, CGWindowLevelForKey(.cursorWindow)), window(2, CGWindowLevelForKey(.popUpMenuWindow)), window(3, 0)]
        #expect(WindowKey.visible(rows).map(\.id) == [2, 3])
    }
}

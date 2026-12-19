import AppKit
import ImageIO
import ScreenCaptureKit
import Synchronization

private final class DisplayFilter: @unchecked Sendable {
    let id: CGDirectDisplayID
    let bounds: CGRect
    let filter: SCContentFilter
    init(id: CGDirectDisplayID, bounds: CGRect, filter: SCContentFilter) { self.id = id; self.bounds = bounds; self.filter = filter }
}

/// Takes one picture of the display the user is working on, leaving this app's own windows out. No OCR, no analysis.
package final class Eyes: Sendable {
    private let cache = Mutex<DisplayFilter?>(nil)
    package init() {}

    static func activeDisplay() -> CGDirectDisplayID {
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let window = WindowKey.desktop().first(where: { $0.pid == pid && $0.bounds.height > 40 }) {
            var id: CGDirectDisplayID = 0, count: UInt32 = 0
            if CGGetDisplaysWithPoint(CGPoint(x: window.bounds.midX, y: window.bounds.midY), 1, &id, &count) == .success, count == 1 { return id }
        }
        return CGMainDisplayID()
    }

    package func capture() async throws -> Shot {
        guard CGPreflightScreenCaptureAccess() else { throw Issue("Screen Recording is off · right-click to enable") }
        let began = Marks.now
        let id = Self.activeDisplay()
        let bounds = CGDisplayBounds(id)
        var display = cache.withLock { $0 }
        if display?.id != id || display?.bounds != bounds {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let screen = content.displays.first(where: { $0.displayID == id }) else { throw Issue("Display unavailable") }
            let own = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: screen, excludingApplications: own, exceptingWindows: [])
            filter.includeMenuBar = true
            let fresh = DisplayFilter(id: id, bounds: bounds, filter: filter)
            cache.withLock { $0 = fresh }
            display = fresh
            Marks.note("find display", since: began)
        }
        guard let display else { throw Issue("Display unavailable") }
        // One screen point per pixel is enough to read and locate controls. Jev rejects pictures over 1568 pixels a side.
        let scale = min(1, 1568 / max(bounds.width, bounds.height, 1))
        let config = SCStreamConfiguration()
        config.width = Int((bounds.width * scale).rounded())
        config.height = Int((bounds.height * scale).rounded())
        config.showsCursor = false
        config.capturesAudio = false
        let captureStart = Marks.now
        let image: CGImage
        do { image = try await SCScreenshotManager.captureImage(contentFilter: display.filter, configuration: config) }
        catch {
            cache.withLock { $0 = nil }
            throw Issue("Could not capture the screen")
        }
        Marks.note("capture", since: captureStart)
        let encodeStart = Marks.now
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { throw Issue("Could not encode the screen") }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw Issue("Could not encode the screen") }
        Marks.note("encode", since: encodeStart)
        return Shot(jpeg: data as Data, width: image.width, height: image.height, bounds: bounds)
    }
}

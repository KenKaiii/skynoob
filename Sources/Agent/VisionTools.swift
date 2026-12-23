import AppKit
import ImageIO

struct ScreenLayout: Sendable, Equatable {
    struct Monitor: Sendable, Equatable {
        let id: CGDirectDisplayID, bounds: CGRect, scale: Double
    }
    let monitors: [Monitor]
    static func current() -> ScreenLayout {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ScreenLayout(monitors: ids.prefix(Int(count)).sorted().map { id in
            let box = CGDisplayBounds(id)
            let pixels = CGDisplayCopyDisplayMode(id)?.pixelWidth ?? Int(box.width)
            return Monitor(id: id, bounds: box, scale: Double(pixels) / max(1, box.width))
        })
    }
    func monitor(_ id: CGDirectDisplayID?) -> Monitor? { monitors.first { $0.id == id } }
    /// The windows on the monitors the picture does not show, front to back, so the model can go to one without looking for it first.
    func elsewhere(_ shown: CGDirectDisplayID, _ info: [[String: Any]], own: pid_t = getpid()) -> String {
        var rows = [CGDirectDisplayID: [String]]()
        for window in WindowKey.visible(info) where window.level == 0 && window.pid != own && window.bounds.width > 80 && window.bounds.height > 40 {
            guard let monitor = covering(window.bounds), monitor.id != shown, rows[monitor.id, default: []].count < 8,
                  let row = info.first(where: { $0[kCGWindowNumber as String] as? CGWindowID == window.id }),
                  let app = row[kCGWindowOwnerName as String] as? String else { continue }
            let title = (row[kCGWindowName as String] as? String ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").clipped(80)
            let name = app + (title.isEmpty || title == app ? "" : " “\(title)”")
            if !rows[monitor.id, default: []].contains(name) { rows[monitor.id, default: []].append(name) }
        }
        return monitors.compactMap { monitor in rows[monitor.id].map { "\nOn display \(monitor.id), not in this picture: " + $0.joined(separator: "; ") + "." } }.joined()
    }
    func covering(_ rect: CGRect) -> Monitor? {
        func area(_ monitor: Monitor) -> Double {
            let common = monitor.bounds.intersection(rect)
            return common.isNull ? 0 : common.width * common.height
        }
        return monitors.max { area($0) < area($1) }
    }
}

extension Shot {
    var displayMap: String {
        guard let layout, let displayID else { return "" }
        func box(_ rect: CGRect) -> String { "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))" }
        let list = layout.monitors.map { "\($0.id):\(box($0.bounds))" }.joined(separator: "; ")
        return "\nDisplays id:origin size in Mac points: \(list). Viewing \(displayID) \(box(bounds)). Use picture coordinates only." + elsewhere
    }
    @MainActor func copyRegion(_ call: ToolCall, to board: NSPasteboard) throws -> String {
        let rect = try call.region()
        guard let image = crop(rect), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw Issue("Screen region unavailable")
        }
        board.clearContents()
        guard board.setData(png, forType: .png) else { throw Issue("Could not copy the screen region") }
        return "copied the screen region to the clipboard"
    }
    func crop(_ rect: CGRect) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil), !bounds.isEmpty else { return nil }
        let area = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        return image.cropping(to: area.applying(CGAffineTransform(scaleX: Double(image.width) / bounds.width, y: Double(image.height) / bounds.height)).integral)
    }
}

extension ToolCall {
    func region() throws -> CGRect {
        guard let corners = arguments["region"] as? [Any], corners.count == 2 else { throw Issue("Expected region [[x,y],[x2,y2]]") }
        let a = try point(corners[0]), b = try point(corners[1])
        let area = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).integral.intersection(bounds)
        guard area.width >= 10, area.height >= 10 else { throw Issue("Region too small") }
        return area
    }
}

struct VisualWait {
    enum Condition: String { case change, settle, show, hide }
    let condition: Condition
    var query = ""
    var before: [UInt8]?
    var steadySince: Double?
    mutating func matches(pixels: [UInt8]?, text: String?, now: Double) -> Bool {
        if condition == .show || condition == .hide {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return text.localizedCaseInsensitiveContains(query) == (condition == .show)
        }
        guard let pixels, !pixels.isEmpty else { steadySince = nil; return false }
        guard let before, before.count == pixels.count else {
            if condition == .settle { self.before = pixels; steadySince = now }
            return false
        }
        let different = zip(before, pixels).count { abs(Int($0) - Int($1)) > 25 } * 1000 >= before.count * 20
        if condition == .change { return different }
        if different || steadySince == nil { self.before = pixels; steadySince = now; return false }
        return now - (steadySince ?? now) >= 0.35
    }
}

extension Eyes {
    static func patch(_ picture: CGImage) -> [UInt8]? {
        let size = 40
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: size, height: size))
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: size * size))
    }
    func watch(_ call: ToolCall, source: Shot, clock: SessionClock = SessionClock()) async throws -> String {
        let args = call.arguments, rect = try call.region(), ms = try args.integer("ms", default: 5000)
        let interval = try args.integer("intervalMs", default: ms > 30_000 ? 1_000 : 100)
        guard ms >= 100, interval >= 100, Step.delay(ms: Double(ms)) != nil, let condition = VisualWait.Condition(rawValue: try args.string("until")) else {
            throw Issue("Use change, settle, show or hide and at least 100 ms")
        }
        var wait = VisualWait(condition: condition)
        let reading = condition == .show || condition == .hide
        if reading {
            wait.query = try args.string("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !wait.query.isEmpty else { throw Issue("Specify text") }
        } else if condition == .change {
            guard let baseline = source.crop(rect).flatMap(Self.patch) else { throw Issue("Source region unavailable") }
            wait.before = baseline
        }
        let end = clock.now().addingTimeInterval(Double(ms) / 1000)
        while clock.now() < end {
            try Task.checkCancellation()
            guard source.layout == ScreenLayout.current() else { throw Issue("Display layout changed") }
            let text = reading ? await words(in: rect)?.map(\.text).joined(separator: " ") : nil
            let pixels = reading ? nil : await picture(of: rect).flatMap { Self.patch($0.0) }
            try Task.checkCancellation()
            let now = clock.now()
            if now <= end, wait.matches(pixels: pixels, text: text, now: now.timeIntervalSinceReferenceDate) { return "Observed " + condition.rawValue }
            try await clock.sleep(min(end, now.addingTimeInterval(Double(interval) / 1000)))
        }
        throw Issue("Wait timed out without reliable evidence")
    }
}

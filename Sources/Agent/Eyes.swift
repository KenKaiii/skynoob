import AppKit
import ImageIO
import ScreenCaptureKit
import Synchronization
import VideoToolbox
import Vision

private final class DisplayFilter: @unchecked Sendable {
    let id: CGDirectDisplayID
    let bounds: CGRect
    let filter: SCContentFilter
    init(id: CGDirectDisplayID, bounds: CGRect, filter: SCContentFilter) { self.id = id; self.bounds = bounds; self.filter = filter }
}

/// The screen as a running stream: holds the newest frame and remembers when the picture last changed.
private final class Feed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let id: CGDirectDisplayID
    let bounds: CGRect
    private let lock = NSLock()
    private var stream: SCStream?
    private var frame: CVPixelBuffer?
    private var encoded: Shot?
    private var frameAt = 0.0, tickAt = Marks.now
    /// How much of the picture each recent frame redrew, newest last.
    private var redraws = [(at: Double, share: Double)]()
    private var dead = false
    private let queue = DispatchQueue(label: "skynoob.eyes", qos: .userInteractive)

    init(_ display: DisplayFilter, width: Int, height: Int) async throws {
        id = display.id; bounds = display.bounds
        super.init()
        let config = SCStreamConfiguration()
        config.width = width; config.height = height
        config.showsCursor = false
        config.capturesAudio = false
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let stream = SCStream(filter: display.filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        lock.withLock { self.stream = stream }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        let now = Marks.now
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        let complete = (info?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)) == .complete
        guard complete, let buffer = sample.imageBuffer else { lock.withLock { tickAt = now }; return }
        var share = 1.0
        if let rects = info?[.dirtyRects] as? [NSDictionary] {
            let area = rects.compactMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }.reduce(0.0) { $0 + Double($1.width * $1.height) }
            share = min(1, area / Double(max(1, CVPixelBufferGetWidth(buffer) * CVPixelBufferGetHeight(buffer))))
        }
        lock.withLock {
            frame = buffer; frameAt = now; tickAt = now; encoded = nil
            redraws.append((now, share))
            if redraws.count > 240 { redraws.removeFirst(redraws.count - 240) }
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { lock.withLock { dead = true } }

    /// The newest frame, or nil when the stream has gone quiet for too long to be trusted.
    var newest: (buffer: CVPixelBuffer, at: Double, encoded: Shot?)? {
        lock.withLock {
            guard !dead, let frame, Marks.now - tickAt < 2 else { return nil }
            return (frame, frameAt, encoded)
        }
    }
    func keep(_ shot: Shot, at time: Double) {
        // A newer frame may have arrived during JPEG encoding.
        lock.withLock { if !dead, frameAt == time { encoded = shot } }
    }
    /// The largest redraw between two moments: what the screen was already doing on its own (a video, an animation).
    func busiest(from start: Double, to end: Double) -> Double {
        lock.withLock { redraws.filter { $0.at > start && $0.at <= end }.map(\.share).max() ?? 0 }
    }
    /// When the picture last redrew more than `bar` of itself after `start`.
    func lastChange(over bar: Double, after start: Double) -> Double? {
        lock.withLock { redraws.last { $0.at > start && $0.share > bar }?.at }
    }
    var alive: Bool { lock.withLock { !dead && (frame == nil || Marks.now - tickAt < 2) } }
    func stop() {
        let stream = lock.withLock { dead = true; frame = nil; encoded = nil; let old = self.stream; self.stream = nil; return old }
        stream?.stopCapture { _ in }
    }
}

/// Looks at the display the user is working on, leaving this app's own windows out. Reads writing only when asked to (`words`).
package final class Eyes: Sendable {
    private let cache = Mutex<DisplayFilter?>(nil)
    private let feed = Mutex<Feed?>(nil)
    /// Which recogniser suited the pane last read.
    private let suited = Mutex<(rect: CGRect, careful: Bool, at: Double)?>(nil)
    private struct View { let layout: ScreenLayout, id: CGDirectDisplayID, crop: CGRect? }
    private let view = Mutex<View?>(nil)
    func resetView() { view.withLock { $0 = nil } }
    func select(_ call: ToolCall, from shot: Shot) throws -> String {
        guard let layout = shot.layout, layout == .current(), var id = shot.displayID else { throw Issue("Display layout changed") }
        if call.name == .display {
            guard let next = CGDirectDisplayID(exactly: try call.arguments.integer("id")), layout.monitor(next) != nil else { throw Issue("Display unavailable") }
            id = next
        }
        let crop = call.name == .zoom ? try call.region() : nil
        view.withLock { $0 = View(layout: layout, id: id, crop: crop) }
        return crop == nil ? "Full display \(id)" : "Zoomed display \(id)"
    }
    private let live: Bool
    private let side: Double
    private let prewarm: Bool
    private let quality: Double
    package init(live: Bool = true, side: Int = 1568, prewarm: Bool = true, quality: Double = 0.7) {
        self.live = live; self.side = Double(side); self.prewarm = prewarm; self.quality = quality
    }

    static func activeDisplay(in windows: [WindowKey] = WindowKey.desktop()) -> CGDirectDisplayID {
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let window = windows.first(where: { $0.pid == pid && $0.bounds.height > 40 }) {
            var id: CGDirectDisplayID = 0, count: UInt32 = 0
            if CGGetDisplaysWithPoint(CGPoint(x: window.bounds.midX, y: window.bounds.midY), 1, &id, &count) == .success, count == 1 { return id }
        }
        return CGMainDisplayID()
    }

    private func display(_ id: CGDirectDisplayID = Eyes.activeDisplay()) async throws -> DisplayFilter {
        let began = Marks.now
        let bounds = CGDisplayBounds(id)
        if let known = cache.withLock({ $0 }), known.id == id, known.bounds == bounds { return known }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let screen = content.displays.first(where: { $0.displayID == id }) else { throw Issue("Display unavailable") }
        let own = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: screen, excludingApplications: own, exceptingWindows: [])
        filter.includeMenuBar = true
        let fresh = DisplayFilter(id: id, bounds: bounds, filter: filter)
        cache.withLock { $0 = fresh }
        Marks.note("find display", since: began)
        return fresh
    }
    /// One screen point per pixel is enough to read and locate controls; `side` caps the longest edge.
    private func size(_ bounds: CGRect) -> (width: Int, height: Int) {
        let scale = min(1, side / max(bounds.width, bounds.height, 1))
        return (Int((bounds.width * scale).rounded()), Int((bounds.height * scale).rounded()))
    }
    package static func keepProbe(_ image: CGImage, in folder: String?) throws -> URL? {
        guard let folder else { return nil }
        guard !folder.isEmpty, !folder.hasPrefix("--") else { throw Issue("Choose a folder for --keep") }
        let file = URL(fileURLWithPath: folder, isDirectory: true).appending(path: "skynoob-words-\(UUID().uuidString).png")
        let bytes = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil) else { throw Issue("Could not encode the picture") }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw Issue("Could not encode the picture") }
        let descriptor = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw Issue("Could not create a private picture") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: bytes as Data)
        try handle.close()
        return file
    }
    private func encode(_ image: CGImage, bounds: CGRect) throws -> Shot {
        let began = Marks.now
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { throw Issue("Could not encode the screen") }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw Issue("Could not encode the screen") }
        Marks.note("encode", since: began, phase: .encode)
        return Shot(jpeg: data as Data, width: image.width, height: image.height, bounds: bounds)
    }

    /// One app's front window by itself on an empty screen, with its controls read as if it were in front: for a check on a real app that
    /// must show nothing else of the owner's. The window is photographed alone, so what lies over or beside it is never in the picture.
    /// `inside` keeps one part of the window (screen points) and leaves out the rest, picture and controls alike.
    package func alone(_ pid: pid_t, inside: CGRect? = nil) async throws -> Shot {
        guard CGPreflightScreenCaptureAccess() else { throw Issue("Screen Recording is off · right-click to enable") }
        let display = CGDisplayBounds(CGMainDisplayID()), app = AXUIElementCreateApplication(pid)
        // Every window is looked through, on this desktop or another: the check must not depend on what the owner has in front.
        let everywhere = WindowKey.visible(CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
        guard let window: AXUIElement = app.attr(kAXFocusedWindowAttribute) ?? app.attr(kAXMainWindowAttribute), let frame = window.bounds,
              display.contains(frame), let key = everywhere.first(where: { $0.pid == pid && $0.level == 0 && $0.bounds.integral == frame.integral })
        else { throw Issue("No whole window of that app on the main display") }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let source = content.windows.first(where: { $0.windowID == key.id }) else { throw Issue("That window cannot be photographed") }
        let (width, height) = size(display)
        let scale = Double(width) / display.width
        let config = SCStreamConfiguration()
        config.width = Int((frame.width * scale).rounded()); config.height = Int((frame.height * scale).rounded())
        config.showsCursor = false; config.capturesAudio = false; config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: source), configuration: config)
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Issue("Could not draw the picture") }
        canvas.setFillColor(CGColor(gray: 0.25, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func place(_ rect: CGRect) -> CGRect {
            CGRect(x: (rect.minX - display.minX) * scale, y: Double(height) - (rect.maxY - display.minY) * scale, width: rect.width * scale, height: rect.height * scale)
        }
        let kept = inside.map { $0.intersection(frame) } ?? frame
        canvas.clip(to: place(kept))
        canvas.draw(image, in: place(frame))
        guard let whole = canvas.makeImage() else { throw Issue("Could not draw the picture") }
        var shot = try encode(whole, bounds: display)
        var controls = WindowControls.read(pid: pid, windows: [key], display: display)
        controls.receivesKeys = true
        controls.items.removeAll { !kept.contains($0.point) }
        shot.windows = [key]; shot.controls = [controls]
        return shot
    }

    /// Starts the screen stream ahead of the first look. Does nothing when the stream is switched off.
    package func open() async {
        guard live, !Task.isCancelled, CGPreflightScreenCaptureAccess() else { return }
        if prewarm { _ = try? await capture() }
        else { _ = try? await running() }
    }
    package func close() { feed.withLock { let old = $0; $0 = nil; return old }?.stop() }

    private func running(_ id: CGDirectDisplayID = Eyes.activeDisplay()) async throws -> Feed {
        try Task.checkCancellation()
        let display = try await display(id)
        try Task.checkCancellation()
        if let current = feed.withLock({ $0 }), current.id == display.id, current.bounds == display.bounds, current.alive { return current }
        close()
        let began = Marks.now
        let (width, height) = size(display.bounds)
        let fresh: Feed
        do { fresh = try await Feed(display, width: width, height: height) }
        catch { cache.withLock { $0 = nil }; throw Issue("Could not capture the screen") }
        // Two looks can ask at once; the first stream to start is kept.
        let kept = feed.withLock { current -> Feed? in
            guard !Task.isCancelled else { return nil }
            if let current, current.id == fresh.id, current.bounds == fresh.bounds, current.alive { return current }
            current?.stop()
            current = fresh; return fresh
        }
        if kept !== fresh { fresh.stop() }
        guard let kept else { throw CancellationError() }
        Marks.note("start stream", since: began)
        return kept
    }

    package func capture(target: pid_t? = nil, uncached: Bool = false) async throws -> Shot {
        guard CGPreflightScreenCaptureAccess() else { throw Issue("Screen Recording is off · right-click to enable") }
        let began = Marks.now
        let windows = WindowKey.desktop()
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let layout = ScreenLayout.current()
        let selection = view.withLock { value in
            if value?.layout != layout { value = nil }
            return value
        }
        let id = selection?.id ?? Self.activeDisplay(in: windows)
        let display = selection?.crop ?? CGDisplayBounds(id)
        async let controls = WindowControls.visible(front: pid, target: target, windows: windows, display: display)
        // A failure can leave a partial effect newer than the stream's last encoded frame.
        var shot: Shot
        if selection?.crop != nil {
            guard let (image, area) = await picture(of: display, limit: side) else { throw Issue("Could not capture zoomed region") }
            shot = try encode(image, bounds: area)
        } else { shot = try await (uncached ? once(id) : capture(on: id)) }
        // The picture, and then how much longer the look waited for the list of controls.
        let pictured = Marks.now
        Marks.current?.measure(.picture, since: began, until: pictured)
        shot.layout = layout; shot.displayID = id
        shot.windows = windows.filter { $0.bounds.intersects(display) }
        let fresh = await controls
        Marks.current?.measure(.controls, since: pictured)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { shot.controls = fresh }
        return shot
    }

    private func capture(on id: CGDirectDisplayID) async throws -> Shot {
        guard live else { return try await once(id) }
        let began = Marks.now
        guard let feed = try? await running(id) else { try Task.checkCancellation(); return try await once(id) }
        var frame = feed.newest
        while frame == nil, feed.alive, Marks.now - began < 1.5 {
            try await Task.sleep(for: .milliseconds(4))
            frame = feed.newest
        }
        // A stream that stopped or never produced a frame is not trusted: take a picture the slow way and restart it next time.
        guard let frame else { close(); return try await once(id) }
        Marks.note("frame age", since: frame.at)
        if let encoded = frame.encoded { Marks.remark("frame already encoded"); return encoded }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(frame.buffer, options: nil, imageOut: &image)
        guard let image else { return try await once(id) }
        let shot = try encode(image, bounds: feed.bounds)
        if prewarm { feed.keep(shot, at: frame.at) }
        return shot
    }

    private func once(_ id: CGDirectDisplayID) async throws -> Shot {
        let display = try await display(id)
        let (width, height) = size(display.bounds)
        let config = SCStreamConfiguration()
        config.width = width; config.height = height
        config.showsCursor = false
        config.capturesAudio = false
        let began = Marks.now
        let image: CGImage
        do { image = try await SCScreenshotManager.captureImage(contentFilter: display.filter, configuration: config) }
        catch {
            cache.withLock { $0 = nil }
            throw Issue("Could not capture the screen")
        }
        Marks.note("capture", since: began)
        return try encode(image, bounds: display.bounds)
    }

    /// A coarse grid of brightness over one part of the screen (in screen points), read from the newest frame. Nil when no stream is running to read from.
    package func patch(_ rect: CGRect) -> [UInt8]? {
        guard live, let feed = feed.withLock({ $0 }), let frame = feed.newest else { return nil }
        let area = rect.intersection(feed.bounds)
        guard area.width > 8, area.height > 8 else { return nil }
        let buffer = frame.buffer
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var cells = [UInt8]()
        cells.reserveCapacity(Self.grid * Self.grid)
        for j in 0..<Self.grid {
            for i in 0..<Self.grid {
                let px = (area.minX - feed.bounds.minX + area.width * (Double(i) + 0.5) / Double(Self.grid)) * Double(width) / feed.bounds.width
                let py = (area.minY - feed.bounds.minY + area.height * (Double(j) + 0.5) / Double(Self.grid)) * Double(height) / feed.bounds.height
                let at = pixels + min(height - 1, max(0, Int(py))) * row + min(width - 1, max(0, Int(px))) * 4
                cells.append(UInt8((Int(at[0]) + Int(at[1]) + Int(at[2])) / 3))
            }
        }
        return cells
    }
    private static let grid = 40
    /// Whether that part of the screen now looks different from `before`, waiting a moment for the change to show. Judged on that part alone,
    /// so a video or a window appearing elsewhere does not count. With nothing to compare against it cannot tell, and says yes.
    package func changed(from before: [UInt8]?, in rect: CGRect, within: Double = 0.5) async -> Bool {
        guard let before else { return true }
        let began = Marks.now
        repeat {
            if let now = patch(rect), now.count == before.count {
                let different = zip(before, now).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 12 ? 1 : 0) }
                if different * 1000 >= before.count * 12 { return true }
            }
            try? await Task.sleep(for: .milliseconds(10))
        } while !Task.isCancelled && Marks.now - began < within
        return false
    }

    /// The lines of writing that can be read in one part of the screen (in screen points). A picture of just that part is taken for it at two pixels
    /// a point: the running stream is kept small for the model and is too coarse for small print. Nil when the screen cannot be captured.
    ///
    /// The quick recogniser reads close-set small writing right where the careful one garbles it (numbers upside down, words dropped), in a fifth
    /// of the time; the careful one reads scripts the quick one cannot. So the careful one is used only for a pane where it reads clearly more,
    /// which is settled on the first look at that pane and kept while it is read through.
    package func words(in rect: CGRect) async -> [SeenLine]? {
        guard let (picture, area) = await picture(of: rect) else { return nil }
        if let known = suited.withLock({ $0 }), known.rect == rect, Marks.now - known.at < 60 { return await Self.recognise(picture, in: area, careful: known.careful) }
        async let quick = Self.recognise(picture, in: area, careful: false)
        async let slow = Self.recognise(picture, in: area, careful: true)
        let (fast, careful) = await (quick, slow)
        func amount(_ lines: [SeenLine]?) -> Int { (lines ?? []).reduce(0) { $0 + $1.text.count { $0.isLetter || $0.isNumber } } }
        let better = amount(careful) * 10 > amount(fast) * 13
        suited.withLock { $0 = (rect, better, Marks.now) }
        return better ? careful : fast
    }

    /// A sharp picture of one part of the screen, and the part it really covers.
    package func picture(of rect: CGRect, limit: Double = .infinity) async -> (CGImage, CGRect)? {
        guard let screen = ScreenLayout.current().covering(rect), let display = try? await display(screen.id) else { return nil }
        let area = rect.intersection(display.bounds)
        guard area.width >= 10, area.height >= 10 else { return nil }
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: area.minX - display.bounds.minX, y: area.minY - display.bounds.minY, width: area.width, height: area.height)
        let scale = min(2, limit / max(area.width, area.height))
        config.width = max(1, Int(area.width * scale)); config.height = max(1, Int(area.height * scale))
        config.showsCursor = false
        config.capturesAudio = false
        guard let picture = try? await SCScreenshotManager.captureImage(contentFilter: display.filter, configuration: config) else {
            cache.withLock { $0 = nil }
            return nil
        }
        return (picture, area)
    }

    package static func recognise(_ picture: CGImage, in area: CGRect, careful: Bool = false) async -> [SeenLine]? {
        await Task.detached(priority: .userInitiated) { () -> [SeenLine]? in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = careful ? .accurate : .fast
            request.usesLanguageCorrection = false
            guard (try? VNImageRequestHandler(cgImage: picture, options: [:]).perform([request])) != nil, let results = request.results else { return nil }
            return results.compactMap { seen in
                guard let best = seen.topCandidates(1).first else { return nil }
                let box = seen.boundingBox
                return SeenLine(text: best.string, box: CGRect(x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height,
                                                               width: box.width * area.width, height: box.height * area.height))
            }
        }.value
    }

    /// Waits until one part of the screen has stopped changing for `calm` seconds, or `most` have passed. Judged on that part alone, so
    /// something moving elsewhere on the screen does not hold it up.
    package func still(in rect: CGRect, for calm: Double, most: Double) async {
        guard var last = patch(rect) else { try? await Task.sleep(for: .milliseconds(150)); return }
        let began = Marks.now
        var since = began
        while !Task.isCancelled, Marks.now - began < most, Marks.now - since < calm {
            try? await Task.sleep(for: .milliseconds(10))
            guard let now = patch(rect), now.count == last.count else { return }
            let different = zip(last, now).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 12 ? 1 : 0) }
            if different * 1000 >= last.count * 12 { since = Marks.now; last = now }
        }
    }

    /// Waits until nothing on the screen has changed for `calm` seconds, or `most` have passed. For a page that has only just finished loading.
    package func still(for calm: Double, most: Double) async {
        guard live, let feed = feed.withLock({ $0 }), feed.alive else { return }
        let began = Marks.now
        while !Task.isCancelled, Marks.now - began < most {
            guard let changed = feed.lastChange(over: 0.004, after: began - calm), Marks.now - changed < calm else { return }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    /// Waits for the screen to finish reacting to what was just done. `slow` is for steps that open something, which take longer to show.
    /// Without a running stream this is the older fixed pause.
    package func settle(since: Double, slow: Bool) async {
        guard live, let feed = feed.withLock({ $0 }), feed.alive else {
            try? await Task.sleep(for: .milliseconds(slow ? 900 : 150))
            return
        }
        // Nothing changing within `first` means nothing is coming; once it changes, `calm` without change means it has finished.
        // A blinking caret is not a change, and neither is motion that was already there before the step, such as a playing video:
        // on a screen that busy the step's own effect cannot be told apart, and this falls back to the older fixed wait.
        let first = slow ? 0.9 : 0.15, calm = slow ? 0.3 : 0.1, most = slow ? 1.5 : 0.6
        let bar = max(0.004, feed.busiest(from: since - 0.5, to: since) * 1.5 + 0.002)
        while !Task.isCancelled {
            let now = Marks.now
            if let changed = feed.lastChange(over: bar, after: since) { if now - changed >= calm { return } }
            else if now - since >= first { return }
            if now - since >= most { return }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
}

extension Shot {
    /// The same look with fewer pixels: the picture is made smaller and everything else, the screen it shows and the controls on it, is kept,
    /// so a position read off the smaller picture is the same place on the screen. Nil when it is already that small or cannot be read.
    func scaled(to side: Int, quality: Double) -> Shot? {
        guard side > 0, side < max(width, height), let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                             kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { return nil }
        var copy = Shot(jpeg: data as Data, width: image.width, height: image.height, bounds: bounds)
        copy.windows = windows; copy.controls = controls; copy.layout = layout; copy.displayID = displayID
        return copy
    }
}

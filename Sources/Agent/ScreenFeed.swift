import AppKit
import ScreenCaptureKit
import Synchronization

private struct Frame: Sendable {
    let image: CGImage
    let time: Double
    let cursor = CGEvent(source: nil)?.location
    let windows = WindowKey.desktop()

    @MainActor func visibleWindows(on key: WindowKey) -> [WindowKey] {
        // Full-screen click-through overlays can precede every normal window in the CG list.
        guard let front = windows.first(where: { $0.pid == key.pid && $0.bounds.height > 40 }) else { return windows }
        let point = CGPoint(x: front.bounds.midX, y: front.bounds.midY)
        let hit = WindowKey.hit(at: point)
        guard let index = windows.firstIndex(where: { $0.id == hit }) else { return windows }
        let overlays = windows[..<index].filter { window in
            guard window.pid != key.pid else { return false }
            if window.bounds.contains(key.bounds) { return true }
            // Some pointer renderers use a tiny floating window instead of the cursor layer.
            return window.isPointerOverlay(over: front, hit: WindowKey.hit)
        }
        return windows.filter { !overlays.contains($0) }
    }
}
private final class StreamStop: Sendable {
    private let stream: Mutex<SCStream?>
    init(_ stream: sending SCStream) { self.stream = Mutex(stream) }
    func refresh(width: Int, height: Int) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            stream.withLock { stream in
                guard let stream else { done.resume(throwing: CancellationError()); return }
                stream.updateConfiguration(ScreenFeed.configuration(width: width, height: height)) { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                }
            }
        }
    }
    func stop() {
        stream.withLock {
            $0?.stopCapture(completionHandler: nil)
            $0 = nil
        }
    }
}
private final class Output: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let frames = AsyncStream.makeStream(of: Frame.self, bufferingPolicy: .bufferingNewest(1))
    let requests = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
    private static let context = CIContext()
    private let raw = Mutex<Frame?>(nil)
    var latest: Frame? { raw.withLock { $0 } }
    func publish(_ frame: Frame) {
        raw.withLock {
            guard ($0?.time ?? 0) < frame.time else { return }
            $0 = frame
            frames.continuation.yield(frame)
        }
    }
    private static func render(_ buffer: CVPixelBuffer) -> CGImage? {
        let input = CIImage(cvPixelBuffer: buffer)
        return context.createCGImage(input, from: input.extent)
    }
    // Use the stream's color conversion for idle refreshes and pre-click comparisons too.
    static func snapshot(_ filter: SCContentFilter, _ config: SCStreamConfiguration) async throws -> CGImage {
        let sample = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
        guard let buffer = sample.imageBuffer, let image = render(buffer) else { throw Issue("Empty screen frame.") }
        return image
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { frames.continuation.finish() }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let data = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = data.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        let age = CMClockGetTime(CMClockGetHostTimeClock()).seconds - sampleBuffer.presentationTimeStamp.seconds
        guard age.isFinite, age >= 0 else { return }
        let time = ProcessInfo.processInfo.systemUptime - age
        if let image = Self.render(buffer) {
            publish(Frame(image: image, time: time))
        }
    }
}

struct DisplayScope: Sendable {
    let id: CGDirectDisplayID
    let bounds: CGRect

    func permits(_ key: WindowKey, display: CGDirectDisplayID?) -> Bool {
        display == id && key.id == id && key.bounds == bounds
    }
}

// The picker owns this filter. Never mutate it or rebuild it from a display ID.
final class PickedDisplay: @unchecked Sendable {
    fileprivate let filter: SCContentFilter
    let scope: DisplayScope
    init?(_ filter: SCContentFilter) {
        guard filter.style == .display, filter.includedDisplays.count == 1,
              let display = filter.includedDisplays.first else { return nil }
        self.filter = filter
        scope = DisplayScope(id: display.displayID, bounds: display.frame)
    }
}

package final class ScreenFeed: Sendable {
    private struct State {
        var enabled = false
        var key: WindowKey?
        var display: CGDirectDisplayID?
        var generation = 0
        var epoch = 0
        var changedAt = 0.0
        var worker: Task<Void, Never>?
        var stream: StreamStop?
        var refresh: Task<Void, Error>?
        var sight: Sight?
        var output: Output?
        var mode = "Screen off"
        var times = [Double]()
    }
    private let state = Mutex(State())
    private let picked: PickedDisplay?
    package init() { picked = nil }
    init(picked: PickedDisplay) { self.picked = picked }
    package var mode: String { state.withLock { $0.mode } }
    var times: [Double] { state.withLock { $0.times } }
    package func start() {
        let allowed = CGPreflightScreenCaptureAccess()
        state.withLock {
            $0.enabled = allowed
            $0.mode = allowed ? "Screen ready" : "Screen access missing"
        }
    }
    static func activeDisplay() -> WindowKey? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let window = WindowKey.desktop().first { $0.pid == pid && $0.bounds.height > 40 }
        guard let point = window.map({ CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) }) ?? CGEvent(source: nil)?.location else { return nil }
        var id: CGDirectDisplayID = 0, count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count == 1 else { return nil }
        return WindowKey(pid: pid, id: id, bounds: CGDisplayBounds(id))
    }
    func latest() throws -> Sight? {
        guard CGPreflightScreenCaptureAccess() else { throw Issue("Display unavailable.") }
        // Launch Services can leave the foreground PID unset during a browser handoff.
        guard let key = Self.activeDisplay() else { return nil }
        try state.withLock { s in
            guard s.enabled, s.mode != "Screen unavailable" else { throw Issue("Screen capture stopped.") }
        }
        if let picked, !picked.scope.permits(key, display: key.id) { throw Issue("Target is not on the shared display.") }
        retarget(key, display: key.id)
        if let ready = latest(for: key) { return ready }
        // Raw frames have no obstruction or security analysis yet.
        return nil
    }
    func latest(for key: WindowKey) -> Sight? {
        state.withLock { s in
            guard let view = s.sight, view.fresh(key, now: ProcessInfo.processInfo.systemUptime) else { return nil }
            return view
        }
    }
    package func stop() {
        state.withLock { s in
            s.worker?.cancel()
            s.refresh?.cancel()
            s.stream?.stop()
            let next = s.generation + 1
            s = State()
            s.generation = next
        }
    }
    private static func capture(_ key: WindowKey, display: CGDirectDisplayID?, picked: PickedDisplay? = nil) async throws -> (SCContentFilter, SCStreamConfiguration) {
        if let picked {
            guard picked.scope.permits(key, display: display) else { throw Issue("Display changed.") }
            return (picked.filter, configuration(key, filter: picked.filter))
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let filter: SCContentFilter
        if let display {
            guard let screen = content.displays.first(where: { $0.displayID == display && $0.frame == key.bounds }),
                  let agent = content.applications.first(where: { $0.processID == getpid() }) else { throw Issue("Display changed.") }
            filter = SCContentFilter(display: screen, excludingApplications: [agent], exceptingWindows: [])
            filter.includeMenuBar = true
        } else {
            guard let window = content.windows.first(where: {
                $0.windowID == key.id && $0.owningApplication?.processID == key.pid && $0.frame == key.bounds
            }) else { throw Issue("Window unavailable") }
            filter = SCContentFilter(desktopIndependentWindow: window)
        }
        return (filter, configuration(key, filter: filter))
    }
    private static func configuration(_ key: WindowKey, filter: SCContentFilter) -> SCStreamConfiguration {
        configuration(width: Int(key.bounds.width * CGFloat(filter.pointPixelScale)),
                      height: Int(key.bounds.height * CGFloat(filter.pointPixelScale)))
    }
    fileprivate static func configuration(width: Int, height: Int) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.capturesAudio = false
        config.captureMicrophone = false
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(value: 1, timescale: 8)
        return config
    }
    static func sameDisplay(_ previous: WindowKey?, _ current: WindowKey?, display: CGDirectDisplayID?) -> Bool {
        guard let previous, let current, let display else { return false }
        return previous.id == display && current.id == display && previous.bounds == current.bounds
    }
    func retarget(_ key: WindowKey?, display: CGDirectDisplayID? = nil) {
        state.withLock { s in
            guard s.enabled, s.key != key || s.display != display else { return }
            if let picked, let key, !picked.scope.permits(key, display: display) { return }
            s.epoch += 1
            // The display filter excludes this process, not the foreground app. Invalidate its evidence, not the stream.
            if s.display == display, Self.sameDisplay(s.key, key, display: display) {
                s.key = key
                s.sight = nil
                s.changedAt = ProcessInfo.processInfo.systemUptime
                s.output?.requests.continuation.yield(s.changedAt)
                return
            }
            s.display = display
            s.worker?.cancel()
            s.refresh?.cancel()
            s.stream?.stop()
            s.sight = nil
            s.output = nil
            s.key = key
            s.generation += 1
            let generation = s.generation
            guard let key else { s.mode = "No visible window"; return }
            s.mode = "Starting screen"
            s.worker = Task.detached(priority: .userInitiated) { [weak self, picked] in
                do {
                    guard CGPreflightScreenCaptureAccess() else { throw Issue("Screen access missing") }
                    let (filter, config) = try await Self.capture(key, display: display, picked: picked)
                    let output = Output()
                    let stream = SCStream(filter: filter, configuration: config, delegate: output)
                    try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "Skynoob.pixels"))
                    try Task.checkCancellation()
                    try await stream.startCapture()
                    let width = config.width, height = config.height
                    let stop = StreamStop(stream)
                    // A configuration update can wake an idle stream. Only consume real, timestamped frames.
                    let refresh = Task {
                        let ticker = Task {
                            while !Task.isCancelled {
                                try await Task.sleep(for: .milliseconds(450))
                                let now = ProcessInfo.processInfo.systemUptime
                                if now - (output.latest?.time ?? 0) >= 0.4 { output.requests.continuation.yield(now) }
                            }
                        }
                        defer {
                            ticker.cancel()
                            output.requests.continuation.finish()
                            output.frames.continuation.finish()
                        }
                        for await request in output.requests.stream {
                            try Task.checkCancellation()
                            if let latest = output.latest, latest.time >= request { continue }
                            try await stop.refresh(width: width, height: height)
                            // Coalesce bursts during hover. Never publish a previous image as a new frame.
                            for _ in 0..<20 {
                                if (output.latest?.time ?? 0) >= request { break }
                                try await Task.sleep(for: .milliseconds(8))
                            }
                        }
                    }
                    let installed = self?.state.withLock { s in
                        guard s.generation == generation else { return false }
                        s.output = output
                        s.stream = stop
                        s.refresh = refresh
                        return true
                    }
                    guard installed == true else { stop.stop(); refresh.cancel(); return }
                    var prior: Sight?
                    for await frame in output.frames.stream {
                        if Task.isCancelled { break }
                        guard frame.time > (prior?.time ?? 0), let key = self?.state.withLock({ state in
                            state.generation == generation && frame.time >= state.changedAt ? state.key : nil
                        }) else { continue }
                        if prior?.key != key { prior = nil }
                        let start = ProcessInfo.processInfo.systemUptime
                        let windows = display == nil ? frame.windows : await frame.visibleWindows(on: key)
                        guard var view = try? Perception.analyze(frame.image, key: key, time: frame.time,
                                                                 previous: prior, cursor: frame.cursor, windows: windows, display: display) else { continue }
                        if display != nil {
                            view.obstructed = await view.hasObstruction()
                            view.labelHits = await view.confirmedLabelHits(previous: prior)
                        }
                        if let window = view.frontWindow,
                           let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, window.id) as? [[String: Any]])?.first {
                            view.title = row[kCGWindowName as String] as? String
                        }
                        view.analysisTime = ProcessInfo.processInfo.systemUptime - start
                        prior = view
                        self?.state.withLock { s in
                            guard s.generation == generation, s.key == key, frame.time >= s.changedAt else { return }
                            s.times = Array(s.times.suffix(255)) + [(ProcessInfo.processInfo.systemUptime - start) * 1000]
                            s.mode = "Screen · OCR"
                            view.generation = s.epoch
                            s.sight = view
                        }
                    }
                    refresh.cancel()
                    stop.stop()
                } catch { }
                self?.state.withLock { s in
                    if s.generation == generation { s.sight = nil; s.mode = "Screen unavailable" }
                }
            }
        }
    }
}

extension ScreenFeed {
    func requestFrame(after time: Double, for key: WindowKey) {
        let output = state.withLock { $0.key == key ? $0.output : nil }
        if let output, (output.latest?.time ?? 0) <= time {
            output.requests.continuation.yield(ProcessInfo.processInfo.systemUptime)
        }
    }

    func matches(_ sight: Sight, block: Block) async throws -> Bool {
        guard CGPreflightScreenCaptureAccess(), sight.fresh(sight.key, now: ProcessInfo.processInfo.systemUptime),
              sight.display == nil || Self.activeDisplay() == sight.key else { return false }
        if let display = sight.display {
            guard let output = state.withLock({ $0.key == sight.key && $0.display == display && $0.epoch == sight.generation ? $0.output : nil }),
                  let original = sight.crop(block.bounds) else { return false }
            let start = ProcessInfo.processInfo.systemUptime
            let earliest = max(sight.time, start - 0.03)
            if (output.latest?.time ?? 0) < earliest { output.requests.continuation.yield(start) }
            while ProcessInfo.processInfo.systemUptime - start < 1.2 {
                try Task.checkCancellation()
                if let frame = output.latest, frame.time >= earliest {
                    guard frame.image.width == sight.image?.width, frame.image.height == sight.image?.height,
                          let current = frame.image.cropping(to: sight.pixels(block.bounds)) else { return false }
                    let matched = Perception.samePixels(original, current) || (!block.text.isEmpty && sight.matchesLabel(block, in: frame.image))
                    return matched && sight.fresh(sight.key, now: ProcessInfo.processInfo.systemUptime) &&
                        state.withLock { $0.output === output && $0.epoch == sight.generation && $0.mode != "Screen unavailable" }
                }
                try await Task.sleep(for: .milliseconds(8))
            }
            return false
        }
        guard picked == nil else { return false }
        let (filter, config) = try await Self.capture(sight.key, display: nil)
        guard CGFloat(filter.pointPixelScale) == sight.scale else { return false }
        let image = try await Output.snapshot(filter, config)
        let bands = Perception.bands(image)
        let top = Int((block.bounds.minY - sight.key.bounds.minY) * sight.scale) / 96
        let bottom = Int((block.bounds.maxY - sight.key.bounds.minY) * sight.scale - 1) / 96
        return sight.fresh(sight.key, now: ProcessInfo.processInfo.systemUptime) && top >= 0 && bottom >= top &&
            bottom < bands.count && bands.count == sight.tiles.count && bands[top...bottom] == sight.tiles[top...bottom]
    }
}

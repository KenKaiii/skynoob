import AppKit
import ScreenCaptureKit
import Synchronization

// Only our own static panel is shareable; the trial doesn't need an external screen grant.
private final class Samples: NSObject, SCStreamOutput, Sendable {
    let latest = Mutex(0.0)
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let data = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = data.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              sample.imageBuffer != nil else { return }
        latest.withLock { $0 = sample.presentationTimeStamp.seconds }
    }
}

@main @MainActor struct RefreshTrial {
    enum Failure: Error { case panel, image, stale }
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await run(); exit(0) }
            catch { print("Refresh failed:", error); exit(1) }
        }
        app.run()
    }
    static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    static func run() async throws {
        let panel = NSPanel(contentRect: CGRect(x: 10, y: 20, width: 250, height: 125), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let content = try await SCShareableContent.currentProcess
        guard let own = content.windows.first(where: { $0.windowID == panel.windowNumber && $0.owningApplication?.processID == getpid() }) else { throw Failure.panel }
        let filter = SCContentFilter(desktopIndependentWindow: own)
        let output = Samples()
        func config() -> SCStreamConfiguration {
            let settings = SCStreamConfiguration()
            let large = CommandLine.arguments.contains("--large")
            settings.width = large ? 3600 : 500
            settings.height = large ? 2250 : 250
            settings.queueDepth = 3
            settings.showsCursor = false
            settings.ignoreShadowsSingleWindow = true
            settings.capturesAudio = false
            settings.captureMicrophone = false
            settings.minimumFrameInterval = CMTime(value: 1, timescale: 8)
            return settings
        }
        let stream = SCStream(filter: filter, configuration: config(), delegate: nil)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
        try await stream.startCapture()
        try await Task.sleep(for: .seconds(1))
        var misses = 0
        for _ in 0..<12 {
            for update in [true, false].shuffled() {
                let start = now
                if update {
                    try await stream.updateConfiguration(config())
                    while output.latest.withLock({ $0 }) < start && now-start < 1.2 { try await Task.sleep(for: .milliseconds(8)) }
                    if output.latest.withLock({ $0 }) < start { misses += 1; continue }
                } else {
                    let sample = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config())
                    guard sample.imageBuffer != nil else { throw Failure.image }
                }
                print(update ? "stream" : "snapshot", Int((now-start)*1000))
                try await Task.sleep(for: .milliseconds(160))
            }
        }
        try await stream.stopCapture()
        print("misses", misses)
        if misses != 0 { throw Failure.stale }
    }
}

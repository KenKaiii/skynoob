import Agent
import AppKit
import ScreenCaptureKit

/// Films the screen while a request is carried out, when the owner has switched that on. The file stays on this Mac.
@MainActor final class TaskRecorder: NSObject, SCRecordingOutputDelegate {
    static let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Skynoob")
    private var stream: SCStream?
    private var work: Task<Void, Never>?
    private var ending: Task<Void, Never>?
    private let failed: (String) -> Void
    var running: Bool { work != nil }
    init(failed: @escaping (String) -> Void) { self.failed = failed }

    func begin() {
        ending?.cancel(); ending = nil
        guard work == nil else { return }
        work = Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let id = Eyes.display()
                guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else { throw Issue("Display unavailable") }
                let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
                filter.includeMenuBar = true
                let config = SCStreamConfiguration()
                config.width = display.width; config.height = display.height
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.showsCursor = true; config.capturesAudio = false
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let output = SCRecordingOutputConfiguration()
                let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                                       timeZone: .current, calendar: .current))
                output.outputURL = Self.folder.appendingPathComponent("Skynoob \(stamp).mp4")
                output.outputFileType = .mp4; output.videoCodecType = .hevc
                let next = SCStream(filter: filter, configuration: config, delegate: nil)
                try next.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: self))
                try await next.startCapture()
                stream = next
            } catch { failed("Couldn’t record this request.") }
        }
    }
    /// A follow-up within a second and a half stays in the same film.
    func end() {
        guard work != nil, ending == nil else { return }
        ending = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await finish()
        }
    }
    func finish() async {
        await work?.value
        let current = stream
        stream = nil; work = nil; ending = nil
        try? await current?.stopCapture()
    }
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.failed("The recording stopped early.") }
    }
}

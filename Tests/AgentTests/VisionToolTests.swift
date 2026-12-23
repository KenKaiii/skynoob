import AppKit
import Testing
@testable import Agent

@Suite struct VisionToolTests {
    let screens = ScreenLayout(monitors: [
        .init(id: 1, bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1),
        .init(id: 2, bounds: CGRect(x: -1400, y: -200, width: 1400, height: 900), scale: 2)
    ])
    @Test func wordProbeKeepsOnlyRequestedPicturesAndNeverReusesAPath() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        #expect(try Eyes.keepProbe(image, in: nil) == nil)
        let first = try #require(try Eyes.keepProbe(image, in: folder.path))
        let second = try #require(try Eyes.keepProbe(image, in: folder.path))
        #expect(first != second && first.deletingLastPathComponent().path == folder.path)
        let attributes = try FileManager.default.attributesOfItem(atPath: first.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        #expect(try Data(contentsOf: first).starts(with: [137, 80, 78, 71]))
    }
    @Test func croppedCoordinates() throws {
        var shot = Shot(jpeg: Data(), width: 800, height: 400, bounds: CGRect(x: -700, y: -100, width: 400, height: 200))
        shot.layout = screens; shot.displayID = 2
        #expect(screens.covering(shot.bounds)?.id == 2)
        let normalized = Briefing.frame(shot, .thousand)
        #expect(normalized.displayID == 2 && normalized.layout == screens)
        #expect(normalized.point(500, 500).x == -499.8)
        #expect(shot.point(400, 200).y == 0.25)
        let zoom = ToolCall("zoom", ["region": [[0, 0], [500, 500]]], shot: normalized)
        #expect(try zoom.region() == CGRect(x: -700, y: -100, width: 201, height: 101))
        #expect(Reply.line("label a 500,500 Here", shot: normalized)?.move.focus == normalized.point(500, 500))
    }
    @Test func windowsOnTheMonitorsNotInThePictureAreNamedInWords() {
        func row(_ id: Int, _ app: String, _ title: String, x: Double, y: Double, wide: Double = 600, level: Int = 0, pid: Int = 40) -> [String: Any] {
            [kCGWindowNumber as String: CGWindowID(id), kCGWindowOwnerPID as String: pid_t(pid), kCGWindowOwnerName as String: app, kCGWindowName as String: title,
             kCGWindowLayer as String: CGWindowLevel(level), kCGWindowBounds as String: ["X": x, "Y": y, "Width": wide, "Height": 400.0] as NSDictionary]
        }
        let info = [row(1, "Mail", "Inbox", x: 100, y: 100), row(2, "Safari", "Trains\nto York", x: -1300, y: 0), row(3, "Notes", "Notes", x: -900, y: 100),
                    row(4, "Safari", "Trains\nto York", x: -1200, y: 50), row(5, "Dock", "", x: -1000, y: 0, level: 20),
                    row(6, "Skynoob", "Ink", x: -1000, y: 0, pid: 7), row(7, "Tip", "", x: -1000, y: 0, wide: 20)]
        #expect(screens.elsewhere(1, info, own: 7) == "\nOn display 2, not in this picture: Safari “Trains to York”; Notes.")
        #expect(screens.elsewhere(2, info, own: 7) == "\nOn display 1, not in this picture: Mail “Inbox”.")
        #expect(screens.elsewhere(1, [info[0]], own: 7).isEmpty)
        let crowd = (0..<12).map { row(20 + $0, "App \($0)", String(repeating: "long ", count: 60), x: -1000, y: 0) }
        let words = screens.elsewhere(1, crowd, own: 7)
        #expect(words.contains("App 7") && !words.contains("App 8") && words.utf8.count < 1_000)
    }
    @Test func badFramesNeverCountAndFirstChangeCounts() {
        var changed = VisualWait(condition: .change, before: [0, 0])
        let observation0 = !changed.matches(pixels: nil, text: nil, now: 0)
        #expect(observation0)
        let observation1 = changed.matches(pixels: [255, 255], text: nil, now: 0.1)
        #expect(observation1)
        var settle = VisualWait(condition: .settle)
        let observation2 = !settle.matches(pixels: [2], text: nil, now: 0)
        #expect(observation2)
        let observation3 = !settle.matches(pixels: nil, text: nil, now: 1)
        #expect(observation3)
        let observation4 = !settle.matches(pixels: [2], text: nil, now: 2)
        #expect(observation4)
        let observation5 = settle.matches(pixels: [2], text: nil, now: 2.4)
        #expect(observation5)
        var hide = VisualWait(condition: .hide, query: "working")
        let observation6 = !hide.matches(pixels: nil, text: "", now: 0)
        #expect(observation6)
        let observation7 = hide.matches(pixels: nil, text: "Ready", now: 0)
        #expect(observation7)
    }
    @Test func timeoutWithoutFrames() async throws {
        var source = Shot(jpeg: Data(), width: 100, height: 100, bounds: CGRect(x: -999999, y: 0, width: 100, height: 100))
        source.layout = .current()
        let call = ToolCall.parse(#"watch {"region":[[0,0],[99,99]],"until":"settle","ms":100}"#, shot: source)
        await #expect(throws: Agent.Issue.self) { try await Eyes(live: false).watch(call, source: source) }
    }
}

extension VisionToolTests {
    @Test func unreadableHourLongWatchWaitsLocallyAndDoesNotMatch() async throws {
        var source = Shot(jpeg: Data(), width: 100, height: 100, bounds: CGRect(x: -999999, y: 0, width: 100, height: 100))
        source.layout = .current()
        let call = ToolCall.parse(#"watch {"region":[[0,0],[99,99]],"until":"settle","ms":3600000,"intervalMs":60000}"#, shot: source)
        let time = ManualTime(), frame = source
        let watch = Task { try await Eyes(live: false).watch(call, source: frame, clock: time.clock) }
        for _ in 0..<200 where !time.sleeping { try await Task.sleep(for: .milliseconds(5)) }
        #expect(time.sleeping)
        time.advance(3600)
        await #expect(throws: Agent.Issue.self) { try await watch.value }
    }
}

extension VisionToolTests {
    @MainActor @Test func imageCopyUsesTheRequestedRegionAndANamedPasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 100, pixelsHigh: 100, bitsPerSample: 8,
                                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        let source = Shot(jpeg: data, width: 100, height: 100, bounds: CGRect(x: 30, y: 70, width: 100, height: 100))
        let call = ToolCall.parse(#"copy_region {"region":[[10,20],[60,90]]}"#, shot: source)
        _ = try source.copyRegion(call, to: board)
        let output = try #require(board.data(forType: .png).flatMap(NSBitmapImageRep.init(data:)))
        #expect(output.pixelsWide == 51 && output.pixelsHigh == 71)
    }
}

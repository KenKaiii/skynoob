import AppKit
@preconcurrency import ScreenCaptureKit

/// Writes made-up answers on a real card the way a model streams them, films it, and counts the frames in which its top left corner is not where
/// it was put. Fails if there is one.
/// `.build/CardTrial [--keep DIR]`. The card belongs to a child process and nothing is clicked, typed or asked of a model.
private let answers: [(name: String, text: String)] = [
    ("plain", "The library on Marsh Street opens at nine on weekdays and at ten on Saturday. It is closed on Sunday and on public holidays, so the first day you can collect the books you reserved is Tuesday the fifth. Bring the card with the blue stripe, since the older one stopped working in the autumn."),
    ("list", "Here is what is left on the list for this week:\n- **Garden:** water the tomatoes and tie up the beans before the wind arrives on Thursday.\n- **Kitchen:** the filter needs changing, and the new one is in the cupboard under the sink.\n- **Post:** two parcels are waiting at the counter until Friday."),
    ("steps", "## Before you leave\n1. Close the *upper* window and check `heating` is on low.\n2. Take the spare key from the hook by the door.\n\nThe train goes at **10:42** from platform 3, and the later one still gets you there in time for lunch.")
]

/// The pieces a reply arrives in: a few letters at a time, unevenly.
private struct Pieces: Sequence, IteratorProtocol {
    var rest: Substring, seed: UInt64 = 7
    mutating func roll(_ n: UInt64) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % n) }
    mutating func next() -> (text: String, wait: Int)? {
        guard !rest.isEmpty else { return nil }
        let piece = rest.prefix(2 + roll(12)); rest = rest.dropFirst(piece.count)
        return (String(piece), roll(5) == 0 ? 90 : 8 + roll(26))
    }
}

@MainActor private func write(_ index: Int) async throws {
    let screen = ScreenInk(), display = CGDisplayBounds(CGMainDisplayID())
    // Something of this program has to be on screen before it can be filmed.
    let dot = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 2, height: 2), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    dot.ignoresMouseEvents = true; dot.level = .floating; dot.orderFrontRegardless()
    print("ready"); fflush(stdout)
    try await Task.sleep(for: .milliseconds(1500))
    let near = CGPoint(x: display.midX - 200, y: display.midY - 150)
    var text = ""
    let whole = answers[index].text
    func stamp(_ kind: String) { print("\(kind) \(CACurrentMediaTime()) \(screen.replyFrame.map { "\($0.minX) \($0.maxY) \($0.width) \($0.height)" } ?? "-")"); fflush(stdout) }
    for piece in Pieces(rest: whole[...]) {
        text += piece.text
        screen.draft(.done(text, near: near), on: display, over: [])
        stamp("draft")
        try await Task.sleep(for: .milliseconds(piece.wait))
    }
    screen.answer(whole, on: display, near: near, asking: false)
    stamp("answer")
    try await Task.sleep(for: .milliseconds(900))
    print("end"); fflush(stdout)
    try await Task.sleep(for: .milliseconds(200))
}

private final class Film: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Frame { var at: Double, width: Int, height: Int, bytes: [UInt8] }
    private let lock = NSLock()
    private var kept = [Frame]()
    var frames: [Frame] { lock.withLock { kept } }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let image = buffer.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly); defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image), row = CVPixelBufferGetBytesPerRow(image)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { out in
            guard let start = out.baseAddress else { return }
            for y in 0..<h { memcpy(start + y * w * 4, base + y * row, w * 4) }
        }
        lock.withLock { kept.append(Frame(at: buffer.presentationTimeStamp.seconds, width: w, height: h, bytes: bytes)) }
    }
}

/// The top left corner of the card in a picture, which is empty but for it.
private func corner(_ frame: Film.Frame) -> (x: Int, y: Int)? {
    func solid(_ x: Int, _ y: Int) -> Bool { frame.bytes[(y * frame.width + x) * 4 + 3] > 230 }
    guard let y = (0..<frame.height).first(where: { y in (0..<frame.width).count { solid($0, y) } > 200 }),
          let x = (0..<frame.width).first(where: { x in (0..<frame.height).count { solid(x, $0) } > 20 }) else { return nil }
    return (x, y)
}

private func save(_ frame: Film.Frame, to path: String) {
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let source = CGDataProvider(data: Data(frame.bytes) as CFData),
          let image = CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frame.width * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: source, decode: nil,
                              shouldInterpolate: false, intent: .defaultIntent) else { return }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

@MainActor private func film(_ index: Int, keep: String?) async throws {
    let child = Process(), pipe = Pipe()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); child.arguments = ["--child", "\(index)"]; child.standardOutput = pipe
    try child.run()
    defer { if child.isRunning { child.terminate() } }
    var lines = pipe.fileHandleForReading.bytes.lines.makeAsyncIterator()
    guard try await lines.next() == "ready" else { throw Issue("the child did not start") }
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let app = content.applications.first(where: { $0.processID == child.processIdentifier }),
          let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { throw Issue("the child cannot be filmed") }
    let setup = SCStreamConfiguration(), bounds = CGDisplayBounds(CGMainDisplayID())
    setup.sourceRect = CGRect(x: bounds.midX - 260, y: bounds.midY - 260, width: 760, height: 520)
    setup.width = 760; setup.height = 520; setup.minimumFrameInterval = CMTime(value: 1, timescale: 120); setup.queueDepth = 8
    setup.showsCursor = false; setup.pixelFormat = kCVPixelFormatType_32BGRA
    let film = Film(), stream = SCStream(filter: SCContentFilter(display: display, including: [app], exceptingWindows: []), configuration: setup, delegate: nil)
    try stream.addStreamOutput(film, type: .screen, sampleHandlerQueue: DispatchQueue(label: "film"))
    try await stream.startCapture()
    var log = [String]()
    while let line = try await lines.next(), line != "end" { log.append(line) }
    try await stream.stopCapture()
    let frames = film.frames
    var cards = Set<String>()
    for line in log { cards.insert(line.split(separator: " ").dropFirst(2).joined(separator: " ")) }
    let corners = frames.compactMap(corner)
    guard let home = corners.last else { throw Issue("no card was filmed") }
    // It comes up a little smaller than it is, which moves the corner by a few points.
    let jumps = corners.count { abs($0.x - home.x) > 8 || abs($0.y - home.y) > 8 }
    print("\(answers[index].name): \(log.count) pieces, \(corners.count) frames with a card, \(cards.count) card sizes, \(jumps) frames out of place")
    if jumps > 0 { failed = true }
    guard let keep else { return }
    let folder = keep + "/" + answers[index].name
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    for (n, frame) in frames.enumerated() { save(frame, to: folder + String(format: "/%04d.png", n)) }
    try (log + frames.enumerated().map { "frame \($0.offset) \($0.element.at)" }).joined(separator: "\n").write(toFile: folder + "/log.txt", atomically: true, encoding: .utf8)
}

@MainActor private var failed = false

@MainActor @main struct CardTrial {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let words = CommandLine.arguments
        Task {
            do {
                if words.count > 2, words[1] == "--child", let index = Int(words[2]) { try await write(index); exit(0) }
                let keep = words.firstIndex(of: "--keep").flatMap { words.indices.contains($0 + 1) ? words[$0 + 1] : nil }
                for index in answers.indices { try await film(index, keep: keep) }
                exit(failed ? 1 : 0)
            } catch { print("failed: \(error)"); exit(1) }
        }
        app.run()
    }
}

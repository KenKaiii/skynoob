import AppKit

/// Opens three made-up pages one after the other in a small disposable window, with real clicks and real pictures and a scripted model, and
/// checks that what each showed is still told once it has been left. `.build/GlanceTrial --fixture [--reply MS]`. Nothing is posted to any process but the child.
private let parcels = [("Redwood", "RW-2207-5518-0364", "Thursday 7 January"), ("Juniper", "JN-4471-9026-8835", "Friday 8 January"),
                       ("Cypress", "CY-8106-3392-7741", "Tuesday 5 January")]
private let size = CGSize(width: 440, height: 300)

@MainActor private final class Panel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class Board: NSView {
    private var open: Int?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        func text(_ words: String, _ x: CGFloat, _ y: CGFloat) {
            (words as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.2, alpha: 1)])
        }
        text("Deliveries for this trial", 20, 12)
        guard let open else {
            for (i, parcel) in parcels.enumerated() { text(parcel.0, 20, CGFloat(60 + i * 60)); text("Open", 340, CGFloat(60 + i * 60)) }
            return
        }
        let parcel = parcels[open]
        text("Back", 20, 40); text(parcel.0, 20, 100); text("Tracking number " + parcel.1, 20, 140); text("Arrives " + parcel.2, 20, 180)
    }
    override func mouseUp(with event: NSEvent) {
        let at = convert(event.locationInWindow, from: nil)
        if open != nil { if at.y < 70 { open = nil } } else { open = min(max(Int((at.y - 40) / 60), 0), 2) }
        needsDisplay = true
        print("page " + (open.map { parcels[$0].0 } ?? "list")); fflush(stdout)
    }
}

@MainActor private final class Told { var turns = [[String]]() }

private struct Script: Brain {
    let told: Told, reply: Int
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let index = await MainActor.run { told.turns.append(turn.glances); return told.turns.count - 1 }
        try await Task.sleep(for: .milliseconds(reply))
        guard index < 5 else { return [Step(.done(""))] }
        // In turn: open one, go back.
        let y = index.isMultiple(of: 2) ? CGFloat(68 + index / 2 * 60) : 48
        return [Step(.click(CGPoint(x: shot.bounds.minX + 40, y: shot.bounds.minY + y), right: false, count: 1))]
    }
}

@MainActor @main struct GlanceTrial {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            do {
                if CommandLine.arguments.contains("--child") { try await fixture() } else { try await run() }
                exit(0)
            } catch { print("Trial stopped:", error.localizedDescription); exit(1) }
        }
        app.run()
    }
    private static func fixture() async throws {
        guard let area = NSScreen.main?.visibleFrame else { throw Issue("No display") }
        let left = NSEvent.mouseLocation.x > area.midX ? area.minX + 24 : area.maxX - size.width - 24
        let panel = Panel(contentRect: CGRect(origin: CGPoint(x: left, y: area.minY + 48), size: size),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = Board(frame: CGRect(origin: .zero, size: size))
        panel.title = "Skynoob disposable page trial"; panel.level = .floating; panel.hidesOnDeactivate = false
        panel.orderFrontRegardless()
        try await Task.sleep(for: .seconds(25))
    }
    private static func run() async throws {
        let arguments = CommandLine.arguments
        guard arguments.contains("--fixture"), Permissions.canPost(), Permissions.screen(), !WindowInput.userBusy else { throw Issue("Not available") }
        let reply = arguments.firstIndex(of: "--reply").flatMap { arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil } ?? 1_200
        await Eyes.wakeReader()
        let process = Process()
        process.executableURL = URL(filePath: arguments[0]); process.arguments = ["--child"]
        try process.run()
        defer { process.terminate() }
        let pid = process.processIdentifier
        var window: WindowKey?
        for _ in 0..<200 where window == nil {
            try await Task.sleep(for: .milliseconds(25))
            window = WindowKey.desktop().first { $0.pid == pid && $0.bounds.size == size }
        }
        guard let window else { throw Issue("Missing disposable window") }
        let eyes = Eyes(live: false), hands = Hands(cursor: false), told = Told()
        let look: @Sendable () async throws -> Shot = {
            guard let (picture, area) = await eyes.picture(of: window.bounds, limit: 440),
                  let bytes = NSBitmapImageRep(cgImage: picture).representation(using: .jpeg, properties: [.compressionFactor: 0.5]) else { throw Issue("Missing picture") }
            var frame = Shot(jpeg: bytes, width: picture.width, height: picture.height, bounds: area)
            frame.windows = [window]
            return frame
        }
        let post: @MainActor @Sendable (CGEvent, pid_t) -> Bool = { event, target in
            guard target == pid, !WindowInput.userBusy, WindowKey.desktop().contains(window) else { return false }
            WindowInput.post(event, to: pid)
            return true
        }
        try await Reach.$deliver.withValue(post) {
            defer { hands.rest() }
            let agent = DirectAgent(brain: Script(told: told, reply: reply), hands: hands, eyes: look, calm: { _, _ in try? await Task.sleep(for: .milliseconds(250)) },
                                    status: { print("status: \($0)") })
            agent.recoveryEyes = look
            agent.readPages(with: eyes)
            agent.submit("Which arrives first?")
            let start = Marks.now
            while agent.busy, Marks.now - start < 20 { try await Task.sleep(for: .milliseconds(20)) }
            agent.cancel()
        }
        let last = told.turns.last ?? []
        for page in last { print("  " + page) }
        let kept = parcels.dropLast().filter { parcel in last.contains { $0.contains(parcel.1) && $0.contains(parcel.2) } }
        guard told.turns.count >= 6, kept.count == 2, last.first?.contains("Cypress") == true else { throw Issue("Lost a page: \(told.turns.count) looks, \(kept.map(\.0))") }
        print("Both pages left behind were told in full, with the list they came from, at \(reply) ms a reply.")
    }
}

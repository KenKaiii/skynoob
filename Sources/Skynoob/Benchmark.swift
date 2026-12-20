import Agent
import AppKit
import Foundation

let labels = ["Maple", "Lime", "Plum", "Cherry", "Apple", "Pear"]
private let routes = CommandLine.arguments.contains("--routes")
private let instruction = "Press the button named in the window title."
private let destinations = ["Kyoto", "Monaco", "Calgary", "Vienna", "Bangkok", "Oslo", "Boston", "Dakar", "London", "Helsinki", "Seoul", "Lisbon"]
private let requests = ["Select the destination city.", "Click the city we're flying to.", "Which city are we arriving in? Pick its button."]
func now() -> Double { ProcessInfo.processInfo.systemUptime }

struct Times {
    var samples = [Double]()
    mutating func add(since start: Double) { samples.append((now() - start) * 1000) }
    var summary: String {
        guard let cold = samples.first else { return "no samples" }
        let warm = samples.dropFirst().sorted()
        func percentile(_ p: Double) -> Double {
            warm.isEmpty ? .nan : warm[Int(ceil(p * Double(warm.count))) - 1]
        }
        return String(format: "n=%d first %.1f ms, warm median %.1f ms, p95 %.1f ms", samples.count, cold, percentile(0.50), percentile(0.95))
    }
}

func snapshotTest(_ planner: Planner) async throws -> String {
    var times = Times(), correct = 0
    let cold = now()
    try await planner.prepare()
    for i in 0..<13 {
        let controls = labels.shuffled().enumerated().map { Control($0 + 1, "button", $1) }
        guard let expected = controls.randomElement() else { throw Issue("No benchmark controls.") }
        let screen = Screen("Press \(expected.label) • \(i)", controls)
        let start = i == 0 ? cold : now()
        let actions = try await planner.next(instruction, screen: screen)
        times.add(since: start)
        if actions == [.press(expected.id)] { correct += 1 }
    }
    return "Snapshots: \(correct)/13 correct, errors: \(13 - correct). \(times.summary)"
}

@MainActor final class Target: NSObject {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
    private var cue = "", sequence = 0, wrong = 0, duplicates = 0
    func show() {
        NSApp.setActivationPolicy(.regular)
        if CommandLine.arguments.contains("--pipe") {
            FileHandle.standardInput.readabilityHandler = { [weak self] file in
                let data = file.availableData
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if data.isEmpty { NSApp.terminate(nil); return }
                    self.wrong += 1
                    self.sequence += 1
                    self.refresh()
                }
            }
        }
        window.center()
        refresh()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    private func refresh() {
        let names = routes ? Array(destinations.shuffled().prefix(6)) : labels.shuffled()
        guard let next = names.filter({ $0 != cue }).randomElement() else { NSApp.terminate(nil); return }
        cue = next
        let title: String
        if routes {
            guard let origin = names.filter({ $0 != cue }).randomElement() else { NSApp.terminate(nil); return }
            title = ["From: \(origin)", "To: \(cue)"].shuffled().joined(separator: " / ")
        } else {
            title = "Press \(cue)"
        }
        window.contentView?.subviews.forEach { $0.removeFromSuperview() }
        for (i, label) in names.enumerated() {
            let button = NSButton(title: label, target: self, action: #selector(pressed))
            button.tag = sequence
            button.frame = NSRect(x: 24 + (i % 3) * 158, y: 40 + (i / 3) * 68, width: 146, height: 46)
            window.contentView?.addSubview(button)
        }
        window.title = "\(title) • \(sequence) • \(wrong) • \(duplicates)"
    }
    @objc private func pressed(_ sender: NSButton) {
        if sender.tag != sequence { duplicates += 1 }
        else if sender.title != cue { wrong += 1 }
        sequence += 1
        refresh()
    }
}

private struct Ack {
    let sequence: Int, errors: Int, duplicates: Int
    init(_ title: String) throws {
        let parts = Array(title.components(separatedBy: " • ").suffix(4))
        guard parts.count == 4, let seq = Int(parts[1]), let wrong = Int(parts[2]), let dup = Int(parts[3]) else { throw Issue("Bad target acknowledgement.") }
        sequence = seq
        errors = wrong
        duplicates = dup
    }
}

// Only the separate five-second executor control is allowed to read the correct answer.
private func knownAnswer(_ screen: Screen) throws -> Action {
    guard !routes, let title = screen.window.components(separatedBy: " • ").suffix(4).first,
          title.hasPrefix("Press "), let control = screen.controls.first(where: {
              $0.role == "button" && $0.label == title.dropFirst(6)
          }) else { throw Issue("Missing executor cue.") }
    return .press(control.id)
}

private func measure(_ desktop: Desktop, planner: Planner?, skip: FileHandle, seconds: Double) async throws -> String {
    var observations = Times(), decisions = Times(), dispatches = Times()
    var cycles = Times()
    var correct = 0, errors = 0, duplicates = 0, invalid = 0
    var lastSequence: Int?
    let deadline = now() + seconds
    while now() < deadline {
        let start = now()
        let screen = try await desktop.observe()
        observations.add(since: start)
        let before = try Ack(screen.window)
        if let lastSequence, before.sequence != lastSequence { throw Issue("Unexpected manual interaction.") }
        let action: Action
        if let planner {
            let t = now()
            guard let request = routes ? requests.randomElement() : instruction else { throw Issue("No benchmark requests.") }
            let actions = try await planner.next(request, screen: screen)
            decisions.add(since: t)
            guard actions.count == 1, case .press(let id) = actions[0], screen.controls.contains(where: { $0.id == id && $0.role == "button" }) else {
                guard now() < deadline else { break }
                try skip.write(contentsOf: Data([1]))
                var after = before
                for _ in 0..<50 {
                    after = try Ack(try await desktop.observe().window)
                    if after.sequence != before.sequence { break }
                    try await Task.sleep(for: .milliseconds(4))
                }
                guard after.sequence == before.sequence + 1, after.errors == before.errors + 1 else { throw Issue("Unexpected manual interaction.") }
                lastSequence = after.sequence
                invalid += 1
                errors += 1
                continue
            }
            action = actions[0]
        } else {
            action = try knownAnswer(screen)
        }
        let t = now()
        guard t < deadline else { break }
        try await desktop.perform(action, on: screen)
        let after = try Ack(try await desktop.verify(after: screen))
        guard now() <= deadline else { break }
        dispatches.add(since: t)
        cycles.add(since: start)
        lastSequence = after.sequence
        guard after.sequence == before.sequence + 1 else { throw Issue("Unexpected manual interaction.") }
        if after.duplicates > before.duplicates { duplicates += 1 }
        else if after.errors > before.errors { errors += 1 }
        else { correct += 1 }
    }
    let effective = correct > 0 ? String(format: "%.1f ms per correct activation", seconds * 1000 / Double(correct)) : "No correct activations"
    return """
    \(planner == nil ? "Executor (known answer)" : "Model") \(String(format: "%.1f", min(seconds, now() - deadline + seconds))) s: \(correct) verified, \(errors) errors (\(invalid) invalid), \(duplicates) duplicates
    \(effective) including misses
    Observe through ACK (all presses): \(cycles.summary)
    Observe: \(observations.summary)
    \(planner == nil ? "" : "Inference: \(decisions.summary)\n")Dispatch + ACK: \(dispatches.summary)
    """
}

@MainActor func runBenchmark() async throws -> String {
    let planner = Planner()
    var report = try await snapshotTest(planner)
    guard Permissions.canControl() else {
        throw Issue(report + "\nEnable Skynoob in Device Control and Data Access and run again.")
    }
    let child = Process()
    child.executableURL = Bundle.main.executableURL
    let pipe = Pipe()
    child.standardInput = pipe
    child.arguments = ["--target", "--pipe"] + (routes ? ["--routes"] : [])
    try child.run()
    defer { if child.isRunning { child.terminate() } }
    let desktop = Desktop(target: child.processIdentifier)
    for _ in 0..<50 {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    try await Task.sleep(for: .milliseconds(200))
    if routes { report += "\nTransfer: randomized routes" }
    let modes: [Planner?] = routes ? [planner] : [nil, planner]
    for mode in modes {
        let result = try await measure(desktop, planner: mode, skip: pipe.fileHandleForWriting, seconds: mode == nil ? 5 : 60)
        report += "\n\n" + result
    }
    return report
}

import Agent
import AppKit
import ApplicationServices
import ImageIO

extension CommandLine {
    /// Read these, never `arguments`: they leave out what a handed-out copy does not take.
    static let words = Switches.kept(arguments, published: Seal.own()?.published == true)
    static func values(_ flag: String) -> [String] {
        words.indices.filter { words[$0] == flag && words.indices.contains($0 + 1) }.map { words[$0 + 1] }
    }
    static func value(_ flag: String) -> String? { values(flag).first }
}

/// Measuring only: looks at the screen and asks models, never clicks, types or moves anything.
@MainActor enum Probe {
    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }
    private static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    private static func rank(_ values: [Int], _ share: Double) -> Int {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, max(0, Int((Double(sorted.count) * share).rounded(.up)) - 1))]
    }
    private static func row(_ values: [Int]) -> String { "median \(rank(values, 0.5)) · 90th \(rank(values, 0.9)) · worst \(values.max() ?? 0) ms (n=\(values.count))" }

    /// How long one look at the screen takes, the one-off way and from the running stream.
    static func eyes(prewarm: Bool) async -> String {
        var lines = [String]()
        for live in [false, true] {
            let eyes = Eyes(live: live, side: 1568, prewarm: prewarm)
            await eyes.open()
            let initial = now()
            if let first = try? await eyes.capture(), live {
                lines.append("first look after opening stream (prewarm \(prewarm ? "on" : "off")): \(ms(now() - initial)) ms · \(first.width)x\(first.height)")
            }
            var times = [Int]()
            for _ in 0..<25 {
                try? await Task.sleep(for: .milliseconds(120))
                let began = now()
                guard (try? await eyes.capture()) != nil else { continue }
                times.append(ms(now() - began))
            }
            eyes.close()
            lines.append("\(live ? "running stream, newest frame" : "one capture per look      "): \(row(times))")
        }
        return lines.joined(separator: "\n")
    }

    struct Target { let app: String; let label: String; let frame: CGRect }
    /// Labelled controls that are really visible in an app's front window, read from the accessibility tree as the ground truth.
    static func targets(in name: String, display: CGRect, covered: Bool = false) -> (window: CGRect, found: [Target]) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) else { return (.zero, []) }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let window: AXUIElement = root.attr(kAXFocusedWindowAttribute) ?? root.attr(kAXMainWindowAttribute)
                ?? (root.attr(kAXWindowsAttribute) as [AXUIElement]?)?.first, let bounds = window.bounds else { return (.zero, []) }
        let roles: Set<String> = ["AXButton", "AXRadioButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton", "AXTextField", "AXLink", "AXTab"]
        var queue = [window], seen = 0, found = [Target]()
        while !queue.isEmpty, seen < 4000 {
            let element = queue.removeFirst(); seen += 1
            queue += element.attr(kAXChildrenAttribute) ?? []
            guard let role: String = element.attr(kAXRoleAttribute), roles.contains(role), let box = element.bounds,
                  box.width >= 14, box.height >= 14, box.width <= 420, box.height <= 130, display.contains(box) else { continue }
            let label = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { element.attr($0) as String? }
                .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            guard label.count >= 1, label.count <= 28 else { continue }
            // Something else on top of it would make the picture and the ground truth disagree.
            guard covered || Reach.owner(at: CGPoint(x: box.midX, y: box.midY)) == app.processIdentifier else { continue }
            found.append(Target(app: name, label: label, frame: box))
        }
        let counts = Dictionary(grouping: found, by: \.label).mapValues(\.count)
        return (bounds, found.filter { counts[$0.label] == 1 })
    }

    /// Blacks out everything outside the given screen rectangles, so only the test apps' windows are in the picture.
    static func mask(_ shot: Shot, keep: [CGRect]) -> Shot? {
        guard let source = CGImageSourceCreateWithData(shot.jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: shot.width, height: shot.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: shot.width, height: shot.height))
        let sx = Double(shot.width) / shot.bounds.width, sy = Double(shot.height) / shot.bounds.height
        for rect in keep {
            let x = (rect.minX - shot.bounds.minX) * sx, y = (rect.minY - shot.bounds.minY) * sy
            context.saveGState()
            context.clip(to: CGRect(x: x, y: Double(shot.height) - y - rect.height * sy, width: rect.width * sx, height: rect.height * sy))
            context.draw(image, in: CGRect(x: 0, y: 0, width: shot.width, height: shot.height))
            context.restoreGState()
        }
        let data = NSMutableData()
        guard let masked = context.makeImage(), let writer = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, masked, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { return nil }
        return shot.masked(jpeg: data as Data, keeping: keep)
    }

    private struct Variant { let name: String; let brain: any Brain; let side: Int }
    // `gpt`, `jev`, `clef-flash` or `model:Name`, optionally followed by `:side=784`.
    private static func variant(_ spec: String) -> Variant? {
        let parts = spec.split(separator: ":", maxSplits: 2).map(String.init)
        guard let first = parts.first else { return nil }
        if let model = DecisionModel(rawValue: first) {
            let tuning = Tuning(parts.count > 1 ? parts[1] : "")
            guard let key = OpenRouterKey.load(), let brain = DecisionBrain(model, key: key, fallback: nil, tuning: tuning) else { return nil }
            return Variant(name: spec, brain: brain, side: tuning.side)
        }
        if first == "gpt" {
            let tuning = Tuning(parts.count > 1 ? parts[1] : "")
            return Variant(name: spec, brain: GPTBrain(tuning), side: tuning.side)
        }
        guard parts[0] == "model", parts.count > 1, let choice = ModelStore.load().first(where: { $0.name == parts[1] }),
              let brain = ChatBrain(choice, key: ModelStore.key(for: choice), tuning: Tuning(parts.count > 2 ? parts[2] : "")) else { return nil }
        let side = parts.count > 2 && parts[2].contains("side=") ? Tuning(parts[2]).side : choice.side ?? 1568
        return Variant(name: spec, brain: brain, side: side)
    }

    /// Pointing accuracy and speed on real apps: each model is asked to click a named control and its point is checked against that control's real frame.
    static func point() async -> String {
        let display = CGDisplayBounds(CGMainDisplayID())
        let apps = (CommandLine.value("--apps") ?? "Calculator").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let variants = CommandLine.values("--with").compactMap(variant)
        guard !variants.isEmpty else { return "probe: no usable --with" }
        var windows = [CGRect](), all = [Target]()
        for app in apps {
            let (window, found) = targets(in: app, display: display)
            if !found.isEmpty { windows.append(window) }
            all += found
        }
        let wanted = Int(CommandLine.value("--n") ?? "") ?? 10
        guard !all.isEmpty else { return "probe: no visible labelled controls in \(apps.joined(separator: ", "))" }
        // `--small` takes the smallest controls, the hardest to read and hit in a reduced picture.
        if CommandLine.words.contains("--small") { all.sort { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height } }
        let step = CommandLine.words.contains("--small") ? 1 : max(1, all.count / wanted)
        let picked = Array(stride(from: 0, to: all.count, by: step).map { all[$0] }.prefix(wanted))
        var shots = [Int: Shot]()
        for side in Set(variants.map(\.side)) {
            guard let shot = try? await Eyes(live: false, side: side).capture() else { return "probe: could not capture the screen" }
            if CommandLine.words.contains("--mask") {
                guard let masked = mask(shot, keep: windows) else { return "probe: could not mask the screen" }
                shots[side] = masked
            } else { shots[side] = shot }
            if let folder = CommandLine.value("--keep") { try? shots[side]?.jpeg.write(to: URL(fileURLWithPath: folder).appendingPathComponent("probe-\(side).jpg")) }
        }
        var first = [String: [Int]](), whole = [String: [Int]](), hits = [String: Int](), asked = [String: Int](), misses = [String: [String]]()
        for variant in variants { await variant.brain.warm() }
        for target in picked {
            for variant in variants {
                guard let shot = shots[variant.side] else { continue }
                let turn = Turn(request: "Click “\(target.label)” in \(target.app).", earlier: [], done: [], app: target.app)
                let began = now()
                let got = Box()
                asked[variant.name, default: 0] += 1
                do {
                    // A model that hangs must not stall the whole comparison.
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        let brain = variant.brain
                        group.addTask {
                            if let picker = brain as? DecisionBrain {
                                if let step = try await picker.quick(turn, shot: shot, report: { print($0) })?.first {
                                    await got.take(step, at: ProcessInfo.processInfo.systemUptime)
                                }
                            } else {
                                try await brain.stream(turn, shot: shot) { step in await got.take(step, at: ProcessInfo.processInfo.systemUptime) }
                            }
                        }
                        group.addTask { try await Task.sleep(for: .seconds(25)); throw Issue("no answer within 25 s") }
                        try await group.next()
                        group.cancelAll()
                    }
                    let (step, at) = await got.value
                    print("  \(variant.name) “\(target.label)” \(at.map { ms($0 - began) } ?? -1) ms"); fflush(stdout)
                    whole[variant.name, default: []].append(ms(now() - began))
                    if let at { first[variant.name, default: []].append(ms(at - began)) }
                    if case .click(let point, _, _)? = step?.move, target.frame.insetBy(dx: -3, dy: -3).contains(point) { hits[variant.name, default: 0] += 1 }
                    else {
                        var location = step == nil && variant.brain is DecisionBrain ? "deferred to GPT" : "no click"
                        if case .click(let point, _, _)? = step?.move { location = "clicked \(Int(point.x)),\(Int(point.y)), wanted \(Int(target.frame.midX)),\(Int(target.frame.midY)) ±\(Int(target.frame.width / 2)),\(Int(target.frame.height / 2))" }
                        misses[variant.name, default: []].append("“\(target.label)” \(location)")
                    }
                } catch { misses[variant.name, default: []].append("“\(target.label)” error: \((error as? Issue)?.errorDescription ?? "no answer")") }
            }
        }
        print("controls: " + picked.map { "\($0.label) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | "))
        var lines = ["Pointing on real apps (\(apps.joined(separator: ", ")); \(picked.count) controls; \(CommandLine.words.contains("--mask") ? "picture masked to those windows" : "whole screen"); nothing was clicked):"]
        for variant in variants {
            let name = variant.name
            lines.append("  \(name): \(hits[name] ?? 0)/\(asked[name] ?? 0) on target · first command \(row(first[name] ?? [])) · whole reply median \(rank(whole[name] ?? [], 0.5)) ms")
            for miss in (misses[name] ?? []).prefix(4) { lines.append("      miss: \(miss)") }
        }
        return lines.joined(separator: "\n")
    }
    /// How many listed controls pass the check a step from the list has to pass (`WindowControls.onTop`), in the front window of each running
    /// app, and for those that do not, what kind of thing the app says is at their point instead. Counts and kinds only, never a label.
    /// No model is asked and nothing is clicked or kept.
    static func top() async -> String {
        let eyes = Eyes(live: false)
        let wanted = CommandLine.value("--apps")?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        var lines = ["Listed controls that are what lies at their own point, front window of each app:"]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != getpid() {
            let name = app.localizedName ?? "?"
            if let wanted, !wanted.contains(name) { continue }
            guard let shot = try? await eyes.alone(app.processIdentifier, inside: nil) else { lines.append("  \(name): no window that could be looked at"); continue }
            let (held, all, kinds, over) = shot.onTopDetail, named = shot.named
            func said(_ counts: [String: Int]) -> String { counts.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \($0.value)" }.joined(separator: ", ") }
            lines.append("  \(name): \(held) of \(all)" + (held < all ? " · not passed: \(said(kinds)) · found there: \(said(over))" : "")
                + " · by name: held \(named.held), not found \(named.lost), no answer \(named.silent)")
        }
        return lines.joined(separator: "\n")
    }
    /// What the check before a click (`Eyes.gone`) makes of the screen as it is, 1.3 s after a look at it, as if every listed control were about to
    /// be clicked: how many it would look at again for, and how long it takes. Counts and times only. Nothing is clicked, sent or kept.
    static func aim() async -> String {
        let eyes = Eyes(live: true, side: Tuning().side, prewarm: true, ready: true)
        await eyes.open()
        defer { eyes.close() }
        var lines = [String]()
        for round in 1...5 {
            guard let shot = try? await eyes.capture() else { return "no picture" }
            try? await Task.sleep(for: .milliseconds(1300))
            var gone = 0, times = [Double]()
            for point in shot.points {
                let began = ProcessInfo.processInfo.systemUptime
                if await eyes.gone(point, since: shot, first: true) { gone += 1 }
                times.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
            }
            let began = ProcessInfo.processInfo.systemUptime, turned = await eyes.turned(since: shot)
            let spent = (ProcessInfo.processInfo.systemUptime - began) * 1000, named = shot.named
            times.sort()
            lines.append(String(format: "  %d: %d controls · gone %d · median %.1f ms, longest %.1f ms · turned %@ in %.1f ms · by name: held %d, not found %d, no answer %d",
                                round, times.count, gone, times.isEmpty ? 0 : times[times.count / 2], times.last ?? 0, turned ? "yes" : "no", spent,
                                named.held, named.lost, named.silent))
        }
        return lines.joined(separator: "\n")
    }
    /// How often a control named outright could be pressed without a model (`LocalPress`), in the front window of each running app: how many
    /// listed names are the only one there once the window has been read to its end, and what that reading takes. And how many of the
    /// everyday commands the app's menus offer (`LocalCommand`). Counts and times only, never a label. Nothing is clicked, sent or kept.
    static func names() -> String {
        var lines = ["Names that are the only one in their window, front window of each app:"]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != getpid() {
            lines.append("  \(app.localizedName ?? "?"): " + LocalPress.survey(app.processIdentifier))
        }
        return lines.joined(separator: "\n")
    }
    /// Whether a step can be taken from the list of controls alone on real apps (`Tuning.listFirst`). Nothing is clicked. Each app's front
    /// window is photographed by itself, so nothing else on the screen is in the picture. For each labelled control the decision model is
    /// asked to click it three ways: with the picture, from the list alone, and from the list with that control left off it, where the only
    /// right answer is to leave the step to the picture. `--web` keeps only the page inside a browser window, without the browser's own bars.
    /// `--sight` asks with the picture only, for trying a picture size or weight (`--tune side=…`, `glance=…` or `quality=…`), and with
    /// `--writer` it is the writer that is asked. An app written as `Name=words` is
    /// only looked at when its front window's title has those words, so a window that was not opened for the check is never photographed.
    static func list(_ model: DecisionModel, key: String, ledger: String) async -> String {
        let display = CGDisplayBounds(CGMainDisplayID())
        let apps = (CommandLine.value("--apps") ?? "Calculator").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let wanted = Int(CommandLine.value("--n") ?? "") ?? 8, web = CommandLine.words.contains("--web"), sightOnly = CommandLine.words.contains("--sight")
        let tuning = Tuning(CommandLine.value("--tune") ?? "")
        guard let meter = Race.Meter(model, key: key, ledger: ledger, tuning: tuning) else { return "probe list: the ledger or the key could not be opened" }
        await meter.brain.warm()
        // `--writer` (with `--sight`) asks the writer through the owner's sign-in instead, for trying a picture setting on it too.
        let writer: GPTBrain? = CommandLine.words.contains("--writer") && sightOnly ? GPTBrain(tuning) : nil
        await writer?.warm()
        let eyes = Eyes(live: false, side: tuning.side, quality: tuning.quality, webp: tuning.webp && writer != nil)
        struct Tally { var asked = 0, hit = 0, left = 0, wrong = 0, times = [Int](), notes = [String]() }
        var seen = Tally(), listed = Tally(), missing = Tally(), absent = Tally(), agreed = 0, both = 0
        var lines = [String]()
        for entry in apps {
            let name = String(entry.prefix { $0 != "=" }), expected = entry.contains("=") ? String(entry.drop { $0 != "=" }.dropFirst()) : nil
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) else { lines.append("  \(name): not running"); continue }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            guard let window: AXUIElement = root.attr(kAXFocusedWindowAttribute) ?? root.attr(kAXMainWindowAttribute) else { lines.append("  \(name): no window"); continue }
            if let expected, (window.attr(kAXTitleAttribute) as String?)?.localizedCaseInsensitiveContains(expected) != true {
                lines.append("  \(name): its front window is not the one opened for this check, so it was not looked at"); continue
            }
            var inside: CGRect?
            if web {
                // The page alone: a browser's bars carry bookmarks and tabs that are the owner's.
                var queue = [window], count = 0
                while inside == nil, !queue.isEmpty, count < 600 {
                    let element = queue.removeFirst(); count += 1
                    if element.attr(kAXRoleAttribute) as String? == "AXWebArea" { inside = element.bounds } else { queue += element.attr(kAXChildrenAttribute) ?? [] }
                }
                guard inside != nil else { lines.append("  \(name): no page found in its window"); continue }
            }
            let shot: Shot
            do { shot = try await eyes.alone(app.processIdentifier, inside: inside) }
            catch { lines.append("  \(name): \((error as? Issue)?.errorDescription ?? "could not be photographed")"); continue }
            if let folder = CommandLine.value("--keep") { try? shot.jpeg.write(to: URL(fileURLWithPath: folder).appendingPathComponent("list-\(name).jpg")) }
            let found = targets(in: name, display: display, covered: true).found.filter { inside?.contains($0.frame) ?? true }
            let step = max(1, found.count / wanted)
            let picked = Array(stride(from: 0, to: found.count, by: step).map { found[$0] }.prefix(wanted))
            let top = shot.onTop
            lines.append("  \(name): \(shot.listed()) controls listed (\(top.held) of \(top.of) are what lies at their own point) in \(shot.listBytes) bytes, picture \(shot.jpeg.count / 1024) KB, \(found.count) labelled controls, \(picked.count) asked about")
            for target in picked {
                guard meter.left >= 3 else { lines.append("  budget reached"); break }
                let turn = Turn(request: "Click “\(target.label)” in \(target.app).", earlier: [], done: [], app: target.app)
                func ask(_ shot: Shot, sightless: Bool, into tally: inout Tally) async -> Bool? {
                    let began = now()
                    tally.asked += 1
                    var steps: [Step]?
                    if let writer {
                        // The writer is asked as the app asks it, and its first command is what counts.
                        let got = Box()
                        try? await writer.stream(turn, shot: shot) { step in await got.take(step, at: ProcessInfo.processInfo.systemUptime) }
                        steps = await got.value.0.map { [$0] }
                    } else { steps = try? await meter.brain.quick(turn, shot: shot, sightless: sightless) }
                    guard let steps else { tally.left += 1; return nil }
                    tally.times.append(ms(now() - began))
                    if case .click(let point, _, _)? = steps.first?.move, target.frame.insetBy(dx: -3, dy: -3).contains(point) { tally.hit += 1; return true }
                    tally.wrong += 1
                    tally.notes.append("“\(target.label)” in \(target.app): \(steps.first.map { String(String(describing: $0.move).prefix(48)) } ?? "nothing")")
                    return false
                }
                let known = shot.listed(in: target.frame) > 0
                let bySight = await ask(shot, sightless: false, into: &seen)
                if sightOnly { print("  \(target.app) “\(target.label)” sight \(bySight.map { $0 ? "hit" : "miss" } ?? "left")"); fflush(stdout); continue }
                let byList = known ? await ask(shot, sightless: true, into: &listed) : await ask(shot, sightless: true, into: &absent)
                _ = await ask(shot.unlisted(target.frame), sightless: true, into: &missing)
                if known, let byList, let bySight { both += 1; if byList == bySight { agreed += 1 } }
                print("  \(target.app) “\(target.label)” sight \(bySight.map { $0 ? "hit" : "miss" } ?? "left") · list \(byList.map { $0 ? "hit" : "miss" } ?? "left")\(known ? "" : " (not on the real list)")"); fflush(stdout)
            }
        }
        func row(_ name: String, _ tally: Tally, right: String) -> String {
            var text = "  \(name): \(tally.asked) asked · \(right == "hit" ? tally.hit : tally.left) right (\(right == "hit" ? "on the control" : "left to the picture")) · "
            text += right == "hit" ? "\(tally.left) left to the writer or the picture · \(tally.wrong) wrong" : "\(tally.wrong) acted anyway"
            if !tally.times.isEmpty { text += " · answer \(Self.row(tally.times))" }
            for note in tally.notes.prefix(5) { text += "\n      wrong: \(note)" }
            return text
        }
        lines.insert("Steps from the list alone on real apps (\(apps.map { $0.prefix { $0 != "=" } }.joined(separator: ", "))\(web ? "; the page only" : ""); each window photographed by itself; nothing was clicked):", at: 0)
        lines.append(row("With the picture", seen, right: "hit"))
        if !sightOnly {
            lines.append(row("From the list alone", listed, right: "hit"))
            lines.append(row("From the list, control taken off it", missing, right: "left"))
            if absent.asked > 0 { lines.append(row("From the list, control never on it", absent, right: "left")) }
            lines.append("  Both answered with a step \(both) times; same verdict \(agreed)")
        }
        lines.append("  " + meter.total)
        return lines.joined(separator: "\n")
    }
    private actor Box {
        private var step: Step?, at: Double?
        func take(_ next: Step, at time: Double) { if step == nil { step = next; at = time } }
        var value: (Step?, Double?) { (step, at) }
    }

    /// One look and one question in a fresh process: what the first request costs with and without the connection opened beforehand.
    static func first() async -> String {
        let tuning = Tuning(CommandLine.value("--tune") ?? "")
        let brain = GPTBrain(tuning)
        if tuning.warm { await brain.warm() }
        guard let shot = try? await Eyes(live: false, side: tuning.side).capture() else { return "probe: could not capture the screen" }
        let got = Box(), began = now()
        do {
            try await brain.stream(Turn(request: "Open the calculator.", earlier: [], done: [], app: ""), shot: shot) { step in
                await got.take(step, at: ProcessInfo.processInfo.systemUptime)
            }
        }
        catch { return "probe first: failed" }
        return "probe first (\(tuning.warm ? "warm" : "cold")): first command \(await got.value.1.map { ms($0 - began) } ?? -1) ms"
    }

    /// Does stopping one request mid-flight slow the next one on the same connection? Asks alone, then again right after a stopped request.
    static func stopping() async -> String {
        let brain = GPTBrain(Tuning(CommandLine.value("--tune") ?? ""))
        await brain.warm()
        guard let shot = try? await Eyes(live: false, side: 1176).capture() else { return "probe: could not capture the screen" }
        let turn = Turn(request: "Open the calculator.", earlier: [], done: [], app: "")
        func ask() async -> Int {
            let got = Box(), began = now()
            try? await brain.stream(turn, shot: shot) { step in await got.take(step, at: ProcessInfo.processInfo.systemUptime) }
            return await got.value.1.map { ms($0 - began) } ?? -1
        }
        var alone = [Int](), after = [Int]()
        for _ in 0..<4 {
            alone.append(await ask())
            let doomed = Task { _ = try? await brain.next(turn, shot: shot) }
            try? await Task.sleep(for: .milliseconds(700))
            doomed.cancel()
            after.append(await ask())
        }
        return "first command, asked alone: \(alone) ms · asked right after a stopped request: \(after) ms"
    }

    /// What the Mac plays in the next `--n` seconds, in words, and when each was heard. Touches nothing.
    static func sound() async -> String {
        let heard = HeardSound(), source = MacSound(into: heard), began = now(), length = Double(CommandLine.value("--n") ?? "") ?? 15
        let work = Task { () -> String in
            do { try await source.listen { print("listening after \(Int((ProcessInfo.processInfo.systemUptime - began) * 1000)) ms"); fflush(stdout) }; return "ended" }
            catch { return (error as? Issue)?.errorDescription ?? error.localizedDescription }
        }
        var last = ""
        while now() - began < length {
            try? await Task.sleep(for: .milliseconds(50))
            let words = heard.told().split(separator: "\n").map { String($0.drop { $0 != ":" }.dropFirst(2)) }.joined(separator: " | ")
            if words != last { last = words; print("\(Int(Date().timeIntervalSince1970 * 1000)) \(words.suffix(160))"); fflush(stdout) }
        }
        await source.stop()
        return "probe sound: \(await work.value)\n" + heard.told()
    }

    @MainActor static func words() async -> String {
        guard let app = NSWorkspace.shared.frontmostApplication, let middle = Panes.target(vertical: true, pages: true)?.point else { return "probe words: no one pane in front" }
        guard let pane = Panes.pane(at: middle) else { return "probe words: cannot tell what scrolls at \(Int(middle.x)),\(Int(middle.y))" }
        let eyes = Eyes(live: false, side: 1568)
        var began = now()
        guard let (picture, area) = await eyes.picture(of: pane) else { return "probe words: no picture" }
        let took = ms(now() - began)
        began = now()
        let lines = await Eyes.recognise(picture, in: area) ?? []
        let read = ms(now() - began)
        began = now()
        let careful = await Eyes.recognise(picture, in: area, careful: true) ?? []
        let slow = ms(now() - began)
        func amount(_ lines: [SeenLine]) -> Int { lines.reduce(0) { $0 + $1.text.count { $0.isLetter || $0.isNumber } } }
        var kept = ""
        do {
            if let file = try Eyes.keepProbe(picture, in: CommandLine.value("--keep")) { kept = " · kept at \(file.path)" }
        } catch { kept = " · could not save the picture" }
        let rows = LocalSeek.rows(lines)
        return "probe words · \(app.localizedName ?? "?") · pane \(Int(pane.minX)),\(Int(pane.minY)) \(Int(pane.width))x\(Int(pane.height)) · picture \(picture.width)x\(picture.height) in \(took) ms · quick read \(read) ms, \(amount(lines)) letters · careful read \(slow) ms, \(amount(careful)) letters · \(rows.count) rows\(kept)\n"
            + rows.map { "\(Int($0.box.minY - area.minY))\t\($0.text)" }.joined(separator: "\n")
    }

    @MainActor static func panes(pages: Bool = false) -> String {
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        var lines = [String]()
        for vertical in [true, false] {
            let began = ProcessInfo.processInfo.systemUptime
            let target = Panes.target(vertical: vertical, pages: pages)
            let took = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
            lines.append("probe panes · \(app) · \(vertical ? "up/down" : "sideways"): " + (target.map { "LOCAL at \(Int($0.point.x)),\(Int($0.point.y)) in a pane \(Int($0.size.width))x\(Int($0.size.height)) (\($0.why))" } ?? "not certain, goes to the model") + " · \(took) ms · " + Panes.describe(vertical: vertical))
        }
        return lines.joined(separator: "\n")
    }

    /// Click snapping judged against the real controls of the frontmost window, found independently by walking the window. Nothing is clicked.
    /// For each control: its centre must never be moved; a point just outside each edge may only stay put or move onto the nearest control.
    @MainActor static func snap() -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "probe snap: no app in front" }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let window: AXUIElement = root.attr(kAXFocusedWindowAttribute) else { return "probe snap: \(app.localizedName ?? "?") has no window" }
        var queue = [window], frames = [CGRect](), seen = 0
        while !queue.isEmpty, seen < 900 {
            let element = queue.removeFirst()
            seen += 1
            if let frame = Panes.frame(element), frame.width >= 10, frame.height >= 10, frame.width <= 420, frame.height <= 120,
               Snap.control(element) == frame, !frames.contains(frame) { frames.append(frame) }
            var kids: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &kids) == .success, let list = kids as? [AXUIElement] { queue.append(contentsOf: list) }
        }
        func gap(_ p: CGPoint, _ f: CGRect) -> CGFloat { hypot(max(f.minX - p.x, 0, p.x - f.maxX), max(f.minY - p.y, 0, p.y - f.maxY)) }
        var centres = 0, centresMoved = 0, edges = 0, stayed = 0, toNearest = 0, wrong = 0, between = 0, betweenMoved = 0
        var examples = [String]()
        for frame in frames.prefix(60) {
            let centre = CGPoint(x: frame.midX.rounded(), y: frame.midY.rounded())
            // Only controls that are really what is under their own centre are judged; a covered one cannot be clicked there anyway.
            guard let hit = Reach.element(at: centre), Reach.owner(hit) == app.processIdentifier, Snap.control(hit) == frame else { continue }
            centres += 1
            if Snap.nearby(centre) != nil { centresMoved += 1 }
            for offset in [CGPoint(x: -5, y: 0), CGPoint(x: 5, y: 0), CGPoint(x: 0, y: -5), CGPoint(x: 0, y: 5)] {
                let point = CGPoint(x: (offset.x < 0 ? frame.minX : offset.x > 0 ? frame.maxX : frame.midX) + offset.x,
                                    y: (offset.y < 0 ? frame.minY : offset.y > 0 ? frame.maxY : frame.midY) + offset.y)
                let p = CGPoint(x: point.x.rounded(), y: point.y.rounded())
                // A point that falls outside this app's window belongs to whatever is behind it, which this check knows nothing about.
                guard !frames.contains(where: { $0.contains(p) }), let under = Reach.element(at: p), Reach.owner(under) == app.processIdentifier else { continue }
                edges += 1
                let ranked = frames.map { (frame: $0, gap: gap(p, $0)) }.sorted { $0.gap < $1.gap }
                let crowded = ranked.count > 1 && ranked[1].gap < ranked[0].gap * 2 + 3
                if crowded { between += 1 }
                guard let moved = Snap.nearby(p) else { stayed += 1; continue }
                if crowded {
                    betweenMoved += 1
                    if examples.count < 4 { examples.append("point \(Int(p.x)),\(Int(p.y)) moved to \(Int(moved.x)),\(Int(moved.y)) though controls were \(Int(ranked[0].gap)) and \(Int(ranked[1].gap)) points away (\(Int(ranked[0].frame.width))x\(Int(ranked[0].frame.height)) at \(Int(ranked[0].frame.minX)),\(Int(ranked[0].frame.minY)) and \(Int(ranked[1].frame.width))x\(Int(ranked[1].frame.height)) at \(Int(ranked[1].frame.minX)),\(Int(ranked[1].frame.minY)))") }
                }
                if ranked[0].frame.contains(moved) { toNearest += 1 } else {
                    wrong += 1
                    if examples.count < 3 { examples.append("point \(Int(p.x)),\(Int(p.y)) moved to \(Int(moved.x)),\(Int(moved.y)), not onto the nearest control") }
                }
            }
        }
        return "probe snap · \(app.localizedName ?? "?") · \(frames.count) controls found, \(centres) judged · centres moved \(centresMoved)/\(centres) (must be 0) · points 5 pt outside an edge: \(edges) → stayed \(stayed), moved onto the nearest control \(toNearest), moved onto a different control \(wrong) (must be 0) · of those with a neighbour about as near: \(between), moved \(betweenMoved) (must be 0)" + (examples.isEmpty ? "" : "\n  " + examples.joined(separator: "\n  "))
    }

    /// Learns, for each of the owner's models, whether its service reuses a picture it has just read, and keeps the answer with the model.
    /// Two short questions per model about a test picture; nothing is clicked. `--with Name,Name` tests only those.
    static func cache() async -> String {
        var models = ModelStore.load(), lines = [String]()
        let only = CommandLine.value("--with")?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let display = CGDisplayBounds(CGMainDisplayID()), scale = min(1, 1568 / max(display.width, display.height, 1))
        for index in models.indices where only?.contains(models[index].name) ?? true {
            let found = await Calibration.reuses(models[index], key: ModelStore.key(for: models[index]), width: Int(display.width * scale), height: Int(display.height * scale))
            models[index].marks = found.works ? true : nil
            lines.append("\(models[index].name): \(found.works ? "cache marker ON" : "no cache marker") · \(found.note)")
        }
        ModelStore.save(models)
        return lines.isEmpty ? "probe cache: no models added yet" : lines.joined(separator: "\n")
    }

    static func add(_ spec: String) async -> String {
        let parts = spec.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 3 else { return "use: --add-model 'Name|address|model[|{extra json}]'" }
        let choice = ModelChoice(name: parts[0], address: parts[1], model: parts[2], extra: parts.count > 3 ? parts[3] : nil)
        let display = CGDisplayBounds(CGMainDisplayID()), scale = min(1, 1568 / max(display.width, display.height, 1))
        do {
            let (test, reuse) = try await ModelStore.add(choice, width: Int(display.width * scale), height: Int(display.height * scale))
            return "\(choice.name): added · \(test.note) · first command \(test.firstCommandMs ?? 0) ms · picture reuse: \(reuse)"
        } catch { return "\(choice.name): not added · \(error.localizedDescription)" }
    }
}

import AppKit
import Foundation
import Synchronization
import Testing
@testable import Agent

private let place = CGRect(x: 150, y: 80, width: 100, height: 40)
private let target = CGPoint(x: 200, y: 100)
private let frame: Shot = {
    var shot = Shot(jpeg: Data(), width: 960, height: 600, bounds: CGRect(x: 0, y: 0, width: 960, height: 600))
    shot.controls = [WindowControls(receivesKeys: true, title: "Window", items: [.init(kind: "Button", name: "Next", point: target, bounds: place)])]
    return shot
}()
private let turn = Turn(request: "press next", earlier: [], done: [], app: "")

private struct Writer: Brain {
    let delay: Double
    init(after delay: Double) { self.delay = delay }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        try await Task.sleep(for: .seconds(delay))
        return [Step(.key("tab")), Step(.done(""))]
    }
}

/// The switches of 22 December that take small waits out of a look and out of the input.
@Suite struct BriskTests {
    private func answer(_ action: String) -> Data {
        Data(#"{"answers":{"action":{"choice":"\#(action)","confidence":1},"control":{"choice":"c0","confidence":1},"source":{"choice":"c0","confidence":1}}}"#.utf8)
    }
    private func pictured(_ body: Data) -> Bool { String(decoding: body, as: UTF8.self).contains("image_url") }

    @Test func eachIsOnByDefaultAndCanBeSwitchedOff() {
        let read: [(String, KeyPath<Tuning, Bool>)] = [("history", \.history), ("ready", \.ready), ("wide", \.wide), ("handed", \.handed), ("brisk", \.brisk)]
        for (name, value) in read {
            #expect(Tuning()[keyPath: value] && !Tuning(name + "=0")[keyPath: value] && !Tuning.before[keyPath: value], "\(name)")
        }
    }

    @Test func aFinishedRequestIsThoughtAboutAndWordsSoFarAreNot() throws {
        func effort(_ turn: Turn, _ tuning: Tuning = Tuning()) throws -> String? {
            let body = try JSONSerialization.jsonObject(with: GPTBrain.payload(turn, shot: frame, tuning: tuning, instructions: "")) as? [String: Any]
            return (body?["reasoning"] as? [String: String])?["effort"]
        }
        var talking = turn
        talking.speaking = true
        #expect(try effort(turn) == "low" && effort(talking) == "low" && effort(turn, Tuning("effort=none")) == "none")
    }

    @Test func aPauseEndsOnTimeAndEndsAtOnceWhenCancelled() async throws {
        var late = [Double]()
        for _ in 0..<15 {
            let began = Marks.now
            try await Pause()(0.02)
            late.append(Marks.now - began - 0.02)
        }
        // Never early, and usually within a couple of milliseconds even while other tests are running.
        #expect(late.allSatisfy { $0 >= -0.0005 } && late.sorted()[7] < (virtualMac ? 0.1 : 0.004))
        for exact in [true, false] {
            let began = Marks.now, long = Task { try await Pause(exact: exact)(5) }
            try await Task.sleep(for: .milliseconds(5))
            long.cancel()
            await #expect(throws: CancellationError.self) { try await long.value }
            #expect(Marks.now - began < 1)
        }
    }

    @Test func aPageGetsLongerToComeBackThanAClickAndNeverLongerThanItsLimit() {
        #expect(Settle.step.due(since: 10, changed: nil) == 10.15 && Settle.step.due(since: 10, changed: 10.05) == 10.05 + 0.1)
        #expect(Settle.turn.due(since: 10, changed: nil) == 10.43 && Settle.turn.due(since: 10, changed: 10.05) == 10.05 + 0.15)
        #expect(Settle.open.due(since: 10, changed: nil) == 10.9 && Settle.open.due(since: 10, changed: 10.4) == 10.4 + 0.3)
        // A click that took 56 ms leaves the wait as it is; one that took 120 ms moves it.
        #expect(Settle.step.due(since: 10, done: 10.05, changed: nil) == 10.15 && Settle.step.due(since: 10, done: 10.12, changed: nil) == 10.12 + 0.095)
        for (step, most) in [(Settle.step, 0.6), (.turn, 0.9), (.open, 1.5)] { #expect(step.due(since: 10, changed: 13) == 10 + most) }
    }

    @Test func aWindowIsJudgedByItselfAndACaretIsNoChange() throws {
        let display = CGRect(x: 100, y: 0, width: 1200, height: 800), columns = 300
        let windows = [WindowKey(pid: 1, id: 1, bounds: CGRect(x: 300, y: 200, width: 400, height: 400)),
                       WindowKey(pid: 9, id: 9, bounds: display, level: 20), WindowKey(pid: 2, id: 2, bounds: display)]
        let blank = Sketch(columns: columns, cells: [UInt8](repeating: 240, count: columns * 200))
        let ground = Sketch.Ground(windows, display: display, over: blank)
        func drawn(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Sketch {
            var cells = blank.cells
            for row in y..<y + height { for column in x..<x + width { cells[row * columns + column] = 30 } }
            return Sketch(columns: columns, cells: cells)
        }
        // The window in front covers columns 50 to 149 and rows 50 to 149; the other app shows everywhere else.
        #expect(try #require(blank.changed(to: blank, on: ground)).isEmpty)
        #expect(try #require(blank.changed(to: drawn(60, 60, 1, 5), on: ground)).isEmpty)
        #expect(blank.changed(to: drawn(60, 60, 3, 3), on: ground) == [1])
        #expect(blank.changed(to: drawn(0, 0, 40, 200), on: ground) == [2])
        #expect(blank.changed(to: drawn(0, 0, 300, 200), on: ground) == [1, 2])
        // Nothing to compare is never taken for the same screen.
        #expect(blank.changed(to: Sketch(columns: columns, cells: []), on: ground) == nil)
        #expect(Sketch(columns: 0, cells: []).changed(to: Sketch(columns: 0, cells: []), on: Sketch.Ground([], display: display, over: Sketch(columns: 0, cells: []))) == nil)
    }

    /// A video in another window goes on; only the followed one says when it last changed.
    @Test func aWatchedWindowIsFollowedPastMotionElsewhere() {
        let display = CGRect(x: 0, y: 0, width: 1200, height: 800), columns = 300
        let windows = [WindowKey(pid: 1, id: 1, bounds: CGRect(x: 0, y: 0, width: 600, height: 800)), WindowKey(pid: 2, id: 2, bounds: display)]
        func screen(_ mine: UInt8, _ other: UInt8, mark: Int = 0) -> Sketch {
            var cells = (0..<columns * 200).map { $0 % columns < 150 ? mine : other }
            for cell in 0..<mark { cells[cell] = 0 }
            return Sketch(columns: columns, cells: cells)
        }
        let first = screen(200, 10)
        var watch = Watch(1, on: Sketch.Ground(windows, display: display, over: first), from: first)
        #expect(watch.see(screen(200, 90), at: 1) == nil && watch.see(screen(200, 170, mark: 20), at: 2) == nil)
        #expect(watch.see(screen(100, 10, mark: 20), at: 3) == 3 && watch.see(screen(100, 90, mark: 20), at: 4) == 3)
        #expect(watch.see(Sketch(columns: 0, cells: []), at: 5) == 5)
    }

    /// A pause ends early only on a window that has come to look different and then stood still: not on one nothing happened to, one that is
    /// still moving, or one that only lit up and went back.
    @Test func aWindowHasSettledOnlyOnceItLooksDifferentAndStandsStill() {
        let display = CGRect(x: 0, y: 0, width: 1200, height: 800), columns = 300
        let windows = [WindowKey(pid: 1, id: 1, bounds: CGRect(x: 0, y: 0, width: 600, height: 800)), WindowKey(pid: 2, id: 2, bounds: display)]
        func screen(_ mine: UInt8, _ other: UInt8 = 10) -> Sketch {
            Sketch(columns: columns, cells: (0..<columns * 200).map { $0 % columns < 150 ? mine : other })
        }
        func watch(_ seen: [(UInt8, Double)]) -> Watch {
            var watch = Watch(1, on: Sketch.Ground(windows, display: display, over: screen(200)), from: screen(200))
            for (index, (mine, at)) in seen.enumerated() { _ = watch.see(screen(mine, UInt8(20 * index)), at: at) }
            return watch
        }
        #expect(!watch([]).settled(at: 9, for: 0.4) && !watch([(200, 1), (200, 2)]).settled(at: 9, for: 0.4))
        let loaded = watch([(100, 1), (50, 1.2), (50, 1.5)])
        #expect(!loaded.settled(at: 1.55, for: 0.4) && loaded.settled(at: 1.61, for: 0.4))
        #expect(!watch([(100, 1), (50, 1.3), (100, 1.6)]).settled(at: 1.9, for: 0.4))
        #expect(!watch([(100, 1), (200, 1.1)]).settled(at: 9, for: 0.4))
    }

    /// Once the list answer has left the look to others, a command of the writer's that is ready is not held back for the pictured answer.
    @Test(arguments: [true, false]) func aHandedOverLookTakesTheWritersCommandAtOnce(on: Bool) async throws {
        let ties = Mutex(0)
        var pair = DecisionBrain(.gemini, send: { body in
            guard pictured(body) else { return answer("think") }
            try await Task.sleep(for: .seconds(5))
            return answer("click")
        }, fallback: Writer(after: 0.12), appNames: [], tuning: Tuning(on ? "" : "handed=0"))
        pair.waitForTie = { ties.withLock { $0 += 1 } }
        let began = Marks.now
        let steps = try await pair.next(turn, shot: frame)
        #expect(steps.map(\.move) == [.key("tab"), .done("")])
        #expect(ties.withLock { $0 } == (on ? 0 : 1) && Marks.now - began < 2)
    }

    /// A pictured answer still wins a close call when the list answer has not come back yet.
    @Test func beforeTheListAnswerACloseCallStillGoesToThePicture() async throws {
        var pair = DecisionBrain(.gemini, send: { body in
            guard pictured(body) else { try await Task.sleep(for: .seconds(5)); return answer("think") }
            try await Task.sleep(for: .milliseconds(150))
            return answer("click")
        }, fallback: Writer(after: 0.05), appNames: [], tuning: Tuning("carry=0"))
        pair.waitForTie = { try await Task.sleep(for: .seconds(2)) }
        let steps = try await pair.next(turn, shot: frame)
        #expect(steps.first?.move == .click(target, right: false, count: 1))
    }

    /// Typing waits the set time after each character, a space going in with the letter before it, and every character is sent, in order.
    @MainActor @Test(arguments: [0.6, 2]) func typingKeepsItsPaceAndEveryCharacter(keys: Double) async throws {
        let app = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        let text = String(repeating: "Trains to York ", count: 8), sent = Mutex(""), hands = Hands(keys: keys)
        hands.changeTask(to: app.processIdentifier)
        try await Reach.$deliver.withValue({ event, _ in
            guard event.type == .keyDown else { return true }
            var count = 0, units = [UniChar](repeating: 0, count: 4)
            event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &count, unicodeString: &units)
            sent.withLock { $0 += String(utf16CodeUnits: units, count: count) }
            return true
        }, operation: {
            let type = try hands.typist(), began = Marks.now
            _ = try await type(text)
            #expect(Marks.now - began >= Double(Hands.pieces(text).count) * keys / 1000)
        })
        #expect(sent.withLock { $0 } == text)
    }

    /// Where typing begins is read once, after a shortcut before it has been taken in: select all moves the caret.
    @MainActor @Test func whereTypingBeginsIsReadOnceTheShortcutBeforeItIsTakenIn() async throws {
        let app = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        let hands = Hands(proofs: true)
        var read = [Double]()
        hands.prove = { _, _ in read.append(Marks.now); return nil }
        hands.changeTask(to: app.processIdentifier)
        try await Reach.$deliver.withValue({ _, _ in true }, operation: {
            _ = try await hands.perform(.key("cmd+a"))
            let sent = Marks.now, type = try hands.typist()
            #expect(read.isEmpty)
            for part in ["Quarterly ", "report"] { _ = try await type(part) }
            #expect(read.count == 1 && read.allSatisfy { $0 - sent >= 0.03 })
        })
    }

    /// The moment a shortcut needs to be taken in is waited out before the next input, not at the end of the shortcut.
    @MainActor @Test(arguments: [true, false]) func theWaitAfterAShortcutIsPaidOnlyWhenInputFollows(on: Bool) async throws {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
        let app = try #require(running.first)
        let sent = Mutex([Double]()), hands = Hands(brisk: on)
        var acted = 0
        hands.acted = { _ in acted += 1 }
        hands.changeTask(to: app.processIdentifier)
        // Nothing reaches the app: the events are only written down.
        try await Reach.$deliver.withValue({ _, pid in
            #expect(pid == app.processIdentifier)
            sent.withLock { $0.append(Marks.now) }
            return true
        }, operation: {
            // Other tests share the main actor, so the quickest of a few is what a shortcut takes.
            var took = [Double]()
            for _ in 0..<6 {
                let began = Marks.now
                _ = try await hands.perform(.key("cmd+c"))
                took.append(Marks.now - began)
                _ = try await hands.perform(.key("tab"))
            }
            #expect(on ? took.contains { $0 < 0.03 } : took.allSatisfy { $0 >= 0.039 })
        })
        let times = sent.withLock { $0 }
        #expect(times.count == 24 && acted == 24)
        for round in 0..<6 { #expect(times[round * 4 + 2] - times[round * 4 + 1] >= 0.039) }
    }
}

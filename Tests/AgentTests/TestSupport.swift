import Foundation
import Synchronization
import CoreGraphics
import Testing
@testable import Agent

/// GitHub's Macs are virtual, and their timers run late.
let virtualMac: Bool = {
    var value: Int32 = 0, size = MemoryLayout<Int32>.size
    return sysctlbyname("kern.hv_vmm_present", &value, &size, nil, 0) == 0 && value == 1
}()

let shot = Shot(jpeg: Data(), width: 960, height: 600, bounds: CGRect(x: 100, y: 50, width: 1920, height: 1200))

@MainActor final class RecordingHands: Acting {
    var target: pid_t?
    var moves = [Move]()
    private(set) var acted: Double?
    var previews = [CGPoint?]()
    func preview(_ point: CGPoint?) { previews.append(point) }
    var failing: Move?
    func perform(_ move: Move) async throws -> String {
        if move == failing { throw Issue("no app named “Nope”") }
        moves.append(move)
        acted = acted ?? ProcessInfo.processInfo.systemUptime
        return "sent"
    }
}

actor ScriptedBrain: Brain {
    private var replies: [[Step]]
    /// Replies for questions asked while the user is still talking; with none left, nothing is certain yet.
    private var early: [[Step]]
    private var held: Bool
    private(set) var turns = [Turn]()
    /// When it was first asked about words taken as finished.
    private(set) var asked: Double?
    init(_ replies: [[Step]], early: [[Step]] = [], hold: Bool = false) { self.replies = replies; self.early = early; held = hold }
    func hold() { held = true }
    func release() { held = false }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append(turn)
        if !turn.speaking { asked = asked ?? ProcessInfo.processInfo.systemUptime }
        let reply = turn.speaking ? (early.isEmpty ? [] : early.removeFirst()) : (replies.isEmpty ? [Step(.done(""))] : replies.removeFirst())
        while held && !Task.isCancelled { await Task.yield() }
        try Task.checkCancellation()
        return reply
    }
}

/// Reads first, thinks about what it read until they say more, does that and is done.
actor ReadingBrain: Brain {
    let then: Move
    private(set) var turns = [Turn]()
    init(then: Move) { self.then = then }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        turns.append(turn)
        if turn.done.isEmpty { return [Step(.read(CGPoint(x: 20, y: 30), 1))] }
        if turn.done.count > 1 { return turn.speaking ? [] : [Step(.done("ok"))] }
        if turn.since != nil { return [Step(then)] }
        try await Task.sleep(for: .seconds(20))
        return []
    }
}

/// Writes its first command, then keeps "writing" until released, the way a model's reply streams in.
actor StreamingBrain: Brain {
    private var released = false
    func release() { released = true }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] { [] }
    func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        guard !turn.speaking else { return }
        await each(Step(.openApp("Notes")))
        while !released { await Task.yield(); try Task.checkCancellation() }
        await each(Step(.type("hello")))
        await each(Step(.done("")))
    }
}

@MainActor final class Log {
    var states = [DirectAgent.Status]()
    var ended: Bool { states.contains { if case .finished = $0 { true } else if case .failed = $0 { true } else { $0 == .stopped } } }
}

func said(_ text: String, at start: Double = 0, final: Bool = true) -> Revision {
    Revision(range: start..<(start + 1), words: [], transcript: Fragment(start: start, end: start + 1, text: text, final: final))
}

@MainActor func agent(_ brain: any Brain, _ hands: RecordingHands, _ log: Log) -> DirectAgent {
    DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
}

@MainActor func wait(_ most: Int = 400, _ done: () async -> Bool) async {
    for _ in 0..<most where !(await done()) { try? await Task.sleep(for: .milliseconds(5)) }
}

func lines(_ text: [String]) -> AsyncThrowingStream<String, any Error> {
    AsyncThrowingStream { continuation in
        for line in text { continuation.yield(line) }
        continuation.finish()
    }
}

final class CountingBrain: Brain {
    private let count = Mutex(0)
    private let reply: @Sendable (Int) async throws -> [Step]
    init(_ reply: @escaping @Sendable (Int) async throws -> [Step]) { self.reply = reply }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let number = count.withLock { $0 += 1; return $0 }
        return try await reply(number)
    }
}

extension Move {
    var clickPoint: CGPoint? { if case .click(let point, _, _) = self { return point } else { return nil } }
}

/// Answers from a script and keeps what it was told each time.
final class TurnBrain: Brain {
    let turns = Mutex([Turn]())
    private let reply: @Sendable (Int) -> [Step]
    init(_ reply: @escaping @Sendable (Int) -> [Step]) { self.reply = reply }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let number = turns.withLock { $0.append(turn); return $0.count }
        return reply(number)
    }
}

@MainActor final class FakeSeeker: Seeker {
    var asked = [Int]()
    func seek(_ text: String, at point: CGPoint, scroll: @MainActor (Move) async throws -> String) async throws -> String { "scrolled 1 screens; “\(text)” can now be read on screen" }
    func read(_ screens: Int, at point: CGPoint, scroll: @MainActor (Move) async throws -> String) async throws -> String {
        asked.append(screens)
        return "went down through \(screens) screens. The writing on them, top to bottom:\nfirst post about cats\nsecond post about boats"
    }
}

/// A made-up long page seen through a pane: rows at fixed places, and it stops at its ends as a real one does. A row cut by the pane's edge reads as rubbish.
final class FakePage: Sendable {
    let pane = CGRect(x: 0, y: 100, width: 1000, height: 800)
    let rows: [(String, CGFloat)]
    let height: CGFloat
    let offset: Mutex<CGFloat>
    /// Writing that stays where it is while the page scrolls under it, such as a side list.
    let fixtures: [SeenLine]
    init(_ texts: [String], pitch: CGFloat = 37, at offset: CGFloat = 0, fixtures: [SeenLine] = []) {
        rows = texts.enumerated().map { ($1, CGFloat($0) * pitch) }
        height = CGFloat(texts.count - 1) * pitch + 20
        self.offset = Mutex(offset)
        self.fixtures = fixtures
    }
    func lines() -> [SeenLine] {
        let top = offset.withLock { $0 }
        return fixtures + rows.compactMap { text, y in
            let box = CGRect(x: 40, y: pane.minY + y - top, width: 300, height: 20).intersection(pane)
            return box.isNull || box.height < 4 ? nil : SeenLine(text: box.height < 20 ? String(text.prefix(3)) + "~" : text, box: box)
        }
    }
    func scroll(_ move: Move) {
        if case .glide(_, _, let dy) = move { offset.withLock { $0 = min(max($0 + CGFloat(dy), 0), max(height - pane.height, 0)) } }
    }
    private func picture() -> [UInt8] { withUnsafeBytes(of: offset.withLock { $0 }) { Array($0) } }
    @MainActor func reader() -> LocalSeek {
        let seek = LocalSeek(pane: { [pane] _ in pane }, read: { [self] _ in lines() },
                             look: { [self] _ in picture() }, changed: { [self] before, _ in before != picture() }, rest: { _ in })
        seek.patience = .zero
        return seek
    }
}

final class ManualTime: Sendable {
    private let value = Mutex(Date(timeIntervalSinceReferenceDate: 0))
    private let sleepers = Mutex([UUID: AsyncStream<Void>.Continuation]())
    var sleeping: Bool { sleepers.withLock { !$0.isEmpty } }
    func advance(_ seconds: Double) {
        value.withLock { $0.addTimeInterval(seconds) }
        for waiter in sleepers.withLock({ Array($0.values) }) { waiter.yield() }
    }
    var clock: SessionClock {
        SessionClock(now: { self.value.withLock { $0 } }, sleep: { date in
            let id = UUID(), (stream, signal) = AsyncStream<Void>.makeStream()
            self.sleepers.withLock { $0[id] = signal }
            defer { self.sleepers.withLock { $0[id] = nil } }
            if self.value.withLock({ $0 }) < date {
                for await _ in stream where self.value.withLock({ $0 }) >= date { break }
            }
            try Task.checkCancellation()
        })
    }
}

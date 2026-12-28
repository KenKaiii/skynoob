import AppKit
import Testing
@testable import Agent

@Suite @MainActor struct InputTests {
    let window = Aim(pid: 500, window: 9, bounds: CGRect(x: -100, y: 0, width: 100, height: 100))
    @Test func balancedAndModified() async throws {
        var flags = [CGEventFlags](), points = [CGPoint](), codes = [CGKeyCode]()
        let state = HeldInput(valid: { _ in true }, post: { event, target, mods in
            #expect(target == window)
            flags.append(mods)
            switch event {
            case .mouse(_, let point, _, _): points.append(point)
            case .key(let key, _, _): codes.append(key)
            case .wheel: break
            }
        })
        try state.begin(window)
        try state.key("shift", down: true)
        try state.key("a", down: true)
        try state.down(.zero, right: true, modifiers: KeyCombo.flags("alt+cmd"))
        let path = [CGPoint(x: -30, y: 30), CGPoint(x: -25, y: 10)]
        try await state.path(path)
        state.releaseAll()
        #expect(codes == [56, 0, 0, 56])
        #expect(points.contains(path[0]) && points.suffix(2).allSatisfy { $0 == path[1] })
        #expect(flags[2] == [.maskAlternate, .maskCommand, .maskShift])
        #expect(flags.last?.isEmpty == true && state.status.isEmpty)
    }
    @Test func cancelledDragCannotReleaseNewerHold() async throws {
        var last = CGPoint.zero, ups = [CGPoint]()
        let state = HeldInput(valid: { _ in true }, post: { event, _, _ in
            if case .mouse(let kind, let point, _, _) = event {
                if kind == .leftMouseUp { ups.append(point) } else { last = point }
            }
        })
        try state.begin(window)
        try state.down(.zero, right: false, modifiers: [])
        let token = state.epoch
        let drag = Task { try await state.path([CGPoint(x: 9000, y: 0)]) }
        try await Task.sleep(for: .milliseconds(30))
        let stop = last
        drag.cancel(); state.releaseAll()
        try state.begin(window)
        try state.down(.zero, right: false, modifiers: [])
        _ = await drag.result
        #expect(throws: Agent.Issue.self) { try state.check(token) }
        #expect(ups == [stop] && state.dragging)
        state.releaseAll()
    }
    @Test func timeoutAndTargetLoss() async throws {
        for timeout in [true, false] {
            var valid = true, sent = 0
            let state = HeldInput(valid: { _ in valid }, post: { _, _, _ in sent += 1 })
            if timeout { state.lifetime = .milliseconds(20) }
            try state.begin(window); try state.key("control", down: true)
            valid = timeout
            // The release task and this test share the main actor; both may wake on the same turn.
            for _ in 0..<32 where state.aim != nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(sent == 2 && state.aim == nil && !state.reason.isEmpty)
        }
    }
}

extension InputTests {
    @Test func ownerEventsUseTheirLocationAndIgnoreAgentTagsAndCarriedKeys() throws {
        let point = CGPoint(x: 51, y: 65)
        for type in [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .mouseMoved] {
            let raw = try #require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left))
            let event = try #require(NSEvent(cgEvent: raw))
            #expect(OwnerInput.read(event, owner: { $0 == point ? 123 : 456 }) == (type == .mouseMoved ? .movement(123) : .takeover(123)))
            raw.setIntegerValueField(.eventSourceUserData, value: Reach.eventTag)
            let tagged = try #require(NSEvent(cgEvent: raw))
            #expect(OwnerInput.read(tagged, owner: { _ in 123 }) == nil)
        }
        for code: CGKeyCode in [53, 36] {
            let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
            key.setIntegerValueField(.eventTargetUnixProcessID, value: 123)
            let event = try #require(NSEvent(cgEvent: key))
            #expect(OwnerInput.read(event) == (code == 53 ? .stop : .takeover(123)))
            #expect(OwnerInput.read(event, local: true) == (code == 53 ? .stop : nil))
            key.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            let held = try #require(NSEvent(cgEvent: key))
            #expect(OwnerInput.read(held) == (code == 53 ? .stop : nil))
            key.setIntegerValueField(.eventSourceUserData, value: Reach.eventTag)
            let tagged = try #require(NSEvent(cgEvent: key))
            #expect(OwnerInput.read(tagged) == nil && OwnerInput.read(tagged, local: true) == nil)
        }
    }
}

extension InputTests {
    @Test func repeatedRestBalancesButtonsAndModifiersAndExpiresOldTypingEpoch() throws {
        var events = [String]()
        let state = HeldInput(valid: { _ in true }, post: { event, aim, _ in
            #expect(aim == window)
            switch event {
            case .key(_, let down, _): events.append(down ? "key down" : "key up")
            case .mouse(let kind, _, _, _): events.append(kind == .leftMouseDown ? "down" : "up")
            case .wheel: break
            }
        })
        try state.begin(window)
        let token = state.epoch
        try state.key("shift", down: true)
        try state.down(.zero, right: false, modifiers: [])
        state.releaseAll(); state.releaseAll()
        #expect(throws: Agent.Issue.self) { try state.check(token) }
        #expect(events == ["key down", "down", "up", "key up"] && state.aim == nil && state.status.isEmpty)
    }
}

extension InputTests {
    @Test func middleButtonGoesOnlyToTheAddressedWindow() {
        let target = window
        var events = [CGEventType]()
        Reach.$deliver.withValue({ event, pid in
            events.append(event.type)
            #expect(pid == target.pid)
            #expect(event.getIntegerValueField(.mouseEventButtonNumber) == 2)
            #expect(event.getIntegerValueField(.mouseEventWindowUnderMousePointer) == target.window)
            #expect(event.getIntegerValueField(.eventSourceUserData) == Reach.eventTag)
            return true
        }, operation: {
            for kind in [CGEventType.otherMouseDown, .otherMouseUp] {
                #expect(Reach.mouse(kind, CGPoint(x: -40, y: 50), to: target))
            }
        })
        #expect(events == [.otherMouseDown, .otherMouseUp])
    }
}

@Test func spacesAreNeverTypedAlone() {
    #expect(Hands.pieces("a big cat") == ["a ", "b", "i", "g ", "c", "a", "t"])
    #expect(Hands.pieces("end \nnext\t x ") == ["e", "n", "d ", "\n", "n", "e", "x", "t", "\t", " x "])
    #expect(Hands.pieces(" ") == [" "])
    for text in ["", "two  spaces", "  indented\n\n  again  ", "é 🙂 你好 ok"] {
        #expect(Hands.pieces(text).joined() == text)
        #expect(!Hands.pieces(text).contains(" "))
    }
}

/// macOS holds back the second of two events in a row that begin with a space, and the letters after it overtake it. Both lines are messages that came out wrong.
@Test func noTwoKeysInARowBeginWithASpace() {
    for text in ["Please implement a safeguard so Skynoob never switches", "implement and test a fix, and report the findings", "a b c d e, or a 5 a 6?",
                 " a b", "abcdefg hijklmn opqrstu a b", "end \n a\n b\t c", "two  spaces  a  b"] {
        let letters = Array(text)
        for width in 1...letters.count {
            // As it streams in from a model, cut after every `width` letters.
            var sent = [String](), kept = ""
            for start in stride(from: 0, to: letters.count, by: width) {
                let end = min(start + width, letters.count), part = Hands.ready(kept + String(letters[start..<end]))
                kept = part.later
                sent.append(part.now)
                if end == letters.count { sent.append(kept) }
            }
            for typed in [0, 200] {
                let events = sent.flatMap { Hands.bunches(Hands.pieces($0), typed: typed) }
                #expect(events.joined() == text)
                #expect(!zip(events, events.dropFirst()).contains { $0.hasPrefix(" ") && $1.hasPrefix(" ") })
                if width == letters.count { #expect(!events.contains(" ")) }
            }
        }
    }
    // Only a word of one letter waits; everything else goes in as it comes.
    for (text, now, later) in [(" a", "", " a"), ("one\n a", "one\n", " a"), (" ", "", " "), (" fix", " fix", ""), ("a ", "a ", ""), ("one\n", "one\n", ""), ("", "", "")] {
        #expect(Hands.ready(text) == (now, later))
    }
}

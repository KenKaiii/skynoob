import CoreGraphics
import Testing
@testable import Agent

struct CursorTests {
    private let home = CGPoint(x: 100, y: 100), away = CGPoint(x: 700, y: 100)
    private func frame(_ motion: inout CursorMotion, _ time: Double) throws -> CursorMotion.Frame {
        let frame = motion.frame(at: time)
        return try #require(frame)
    }

    @Test func aGlideTakesTimeByTheSquareRootOfTheWayUpToALimit() {
        #expect(CursorMotion.travel(0) == 0 && abs(CursorMotion.travel(400) - 0.09) < 1e-9)
        #expect(abs(CursorMotion.travel(1600) - CursorMotion.travel(400) * 2) < 1e-9)
        #expect(CursorMotion.travel(9000) == 0.2)
    }

    @Test func dragTimeGrowsEvenlyAndThePathEasesInAndOut() {
        let short = CursorDrag(from: home, to: CGPoint(x: 100, y: -200))
        let diagonal = CursorDrag(from: home, to: CGPoint(x: -260, y: 580))
        #expect(abs(short.duration / .milliseconds(80) - 1) < 1e-9)
        #expect(abs(diagonal.duration / .milliseconds(130) - 1) < 1e-9)
        #expect(diagonal.point(at: 0) == home && diagonal.point(at: 1) == diagonal.to)
        #expect(diagonal.point(at: 0.5) == CGPoint(x: -80, y: 340))
        #expect(diagonal.point(at: 0.25).y == 175 && diagonal.point(at: 0.75).y == 505)
        #expect(Tuning().cursor && !Tuning("cursor=0").cursor && !Tuning.before.cursor)
    }

    @Test @MainActor func evenTinyDragsLandExactlyAndCancellationStopsMovement() async throws {
        var sent = [CGPoint]()
        for delta in [0, 1, 10, 64, 117] {
            let end = CGPoint(x: home.x - Double(delta), y: home.y)
            try await CursorDrag(from: home, to: end).run { sent.append($0) }
            #expect(sent.last == end)
        }
        let task = Task {
            try await CursorDrag(from: home, to: away).run { _ in Testing.Issue.record("Cancelled drag moved") }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func aGlideStretchesTheArrowAndLandsExactly() throws {
        var motion = CursorMotion()
        motion.feed(.move, at: home, time: 10)
        #expect(motion.frame(at: 10.2)?.animating == false)
        motion.feed(.move, at: away, time: 11, duration: 0.115)
        #expect(abs(motion.arrival - 11.115) < 1e-9)
        let early = try frame(&motion, 11.03), late = try frame(&motion, 11.1)
        #expect(early.animating && early.position.x > 100 && early.stretch > 0 && early.heading == 0)
        #expect(late.position.x > early.position.x && late.position.x < 700)
        let landed = try frame(&motion, 11.2)
        #expect(landed.position == away && !landed.animating && landed.stretch == 0 && landed.tail.isEmpty)
    }

    @Test func aNewTargetMidGlideCarriesOnFromWhereTheArrowIs() throws {
        var motion = CursorMotion()
        motion.feed(.move, at: home, time: 10)
        motion.feed(.move, at: away, time: 11, duration: 0.115)
        let before = try frame(&motion, 11.05).position
        motion.feed(.move, at: home, time: 11.05, duration: 0.1)
        #expect(try frame(&motion, 11.05).position == before)
        #expect(try frame(&motion, 11.2).position == home)
    }

    @Test func aClickSentMidGlideShowsItsPressAndRingOnArrival() throws {
        var motion = CursorMotion()
        motion.feed(.move, at: home, time: 10)
        motion.feed(.move, at: away, time: 11, duration: 0.115)
        motion.feed(.down, at: away, time: 11.02)
        motion.feed(.up, at: away, time: 11.05)
        let flying = try frame(&motion, 11.06)
        #expect(flying.press == 0 && flying.ripples.isEmpty && flying.position.x < 700)
        let pressed = try frame(&motion, 11.174)
        #expect(pressed.position == away && pressed.press > 0.99 && pressed.ripples.isEmpty)
        #expect(try frame(&motion, 11.2).ripples.map(\.point) == [away])
        let fading = try frame(&motion, 11.4)
        #expect(fading.press == 0 && fading.ripples.count == 1 && fading.animating)
        let done = try frame(&motion, 11.7)
        #expect(done.ripples.isEmpty && !done.animating)
    }

    @Test func movingBetweenPressAndReleaseIsNotAClick() throws {
        var motion = CursorMotion()
        motion.feed(.move, at: home, time: 10)
        motion.feed(.down, at: home, time: 10.5)
        motion.feed(.move, at: away, time: 10.6)
        motion.feed(.up, at: away, time: 10.7)
        let released = try frame(&motion, 10.8)
        #expect(released.ripples.isEmpty)
    }

    @Test func aDragLeavesATailThatIsGoneAfterTheDrop() throws {
        var motion = CursorMotion()
        motion.feed(.move, at: home, time: 20)
        motion.feed(.down, at: home, time: 20.5)
        var carried: CursorMotion.Frame?
        for step in 1...20 {
            let time = 20.5 + 0.014 * Double(step)
            motion.feed(.drag, at: CGPoint(x: 100 + 15 * Double(step), y: 100), time: time)
            if step == 12 { carried = motion.frame(at: time + 0.007) }
        }
        let mid = try #require(carried)
        #expect(mid.press == 1 && mid.tail.count > 2 && mid.tail.allSatisfy { $0.x <= 0 && $0.y == 0 })
        #expect(mid.position.x > 100 && mid.position.x < 400)
        let reach = try #require(mid.tail.map { -$0.x }.max())
        #expect(reach > 20 && reach <= 64.001)
        motion.feed(.up, at: CGPoint(x: 400, y: 100), time: 20.81)
        let after = try frame(&motion, 21.4)
        #expect(after.position == CGPoint(x: 400, y: 100) && after.tail.isEmpty && after.ripples.isEmpty)
        #expect(after.press == 0 && !after.animating)
    }

    @Test func theArrowEndsExactlyOnThePointItClicks() {
        func along(_ distance: Double) -> CGPoint { CGPoint(x: cos(64 * Double.pi / 180) * distance, y: sin(64 * Double.pi / 180) * distance) }
        let arrow = CursorShape.arrow()
        #expect(arrow.contains(along(0.2)) && !arrow.contains(along(-0.2)))
        #expect(arrow.contains(along(12)) && !arrow.contains(along(18)))
        let pose = CursorShape.pose(press: 1, stretch: 0.1, heading: 1)
        #expect(CGPoint.zero.applying(pose) == .zero)
        let pressed = CursorShape.pose(press: 1, stretch: 0, heading: 0)
        #expect(abs(pressed.a - 0.84) < 1e-9 && abs(pressed.d - 0.84) < 1e-9)
    }
}

import Foundation
import Testing
@testable import Agent

@Suite struct LiveTests {
    @Test func eventsFromASessionAreHandedOverInOrderAndAnAbandonedWaitLosesNone() async {
        let box = LiveMailbox()
        box.push(.text("click 1,2"))
        box.push(.done(input: 5, output: 1))
        guard case .text("click 1,2")? = await box.next(), case .done(5, 1)? = await box.next() else { Issue.record("out of order"); return }
        let waiting = Task { await box.next() }
        try? await Task.sleep(for: .milliseconds(30))
        waiting.cancel()
        if await waiting.value != nil { Issue.record("a cancelled wait took an event") }
        box.push(.ready)
        guard case .ready? = await box.next() else { Issue.record("the event after a cancelled wait was lost"); return }
    }

    @Test func aLiveArmIsNamedForItsModelAndHowItsPicturesGo() {
        let frames = LiveBrain.preset("live-gemini-frames"), inline = LiveBrain.preset("live-gemini")
        #expect(frames?.model == "google/gemini-3.8-live" && frames?.frames == true && frames?.manual == false)
        #expect(inline?.frames == false && inline?.manual == true && inline?.coordinates == .thousand)
        #expect(LiveBrain.preset("live-gpt")?.model == "openai/gpt-realtime-2.1" && LiveBrain.preset("new") == nil)
    }
}

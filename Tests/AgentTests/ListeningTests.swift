import Foundation
import Synchronization
import Testing
@testable import Agent

@Suite @MainActor struct PacingTests {
    @Test func waitsForAnOpenedAppToAppearBeforeTheNextStep() async throws {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.type("hello")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let waits = Mutex<[Bool]>([])
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, calm: { _, step in waits.withLock { $0.append(step == .open) } },
                                quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
        agent.submit("open notes and type hello")
        for _ in 0..<400 where !log.ended { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves == [.openApp("Notes"), .type("hello")])
        #expect(waits.withLock { $0 } == [true])
    }

    @Test func aPauseInSpeechIsAskedAboutAtOnceButOnlyBelievedOnceTheWordsHaveStopped() async throws {
        let brain = ScriptedBrain([[Step(.key("return")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(10), sure: .milliseconds(1500),
                                status: { log.states.append($0) })
        agent.ingest(said("press return", final: false))
        var asked = false
        for _ in 0..<200 where !asked {
            try await Task.sleep(for: .milliseconds(5))
            asked = await brain.turns.contains { !$0.speaking }
        }
        try await Task.sleep(for: .milliseconds(60))
        // The answer is back, but the words have not yet stood still long enough to be sure they are finished.
        #expect(asked && hands.moves.isEmpty)
        for _ in 0..<800 where !log.ended { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves == [.key("return")])
    }
}

@MainActor @Suite struct SpokenStopTests {
    private func heard(_ text: String, _ from: Double, _ to: Double, final: Bool = false) -> Revision {
        Revision(range: from..<to, words: [], transcript: Fragment(start: from, end: to, text: text, final: final))
    }

    /// The order and audio times measured with two recognisers listening: the stop word is reported before the late final for the sentence before it.
    @Test func wordsFromBeforeASpokenStopCannotUndoItOrStartTheWorkAgain() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true)
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(40),
                                status: { log.states.append($0) })
        agent.ingest(heard("Open the calculator and work out 12×4", 260.212, 265.252))
        agent.ingest(heard(" Stop", 265.132, 266.997))
        agent.ingest(heard("Open the calculator and work out 12×4 stop", 260.212, 267.172))
        await wait { log.states.contains(.stopped) }
        #expect(log.states.contains(.stopped))
        agent.ingest(heard(" Stop.", 266.392, 267.952, final: true))
        agent.ingest(heard("Open the calculator and work out 12×4", 261.952, 268.852, final: true))
        await brain.release()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(log.states.last == .stopped)
        #expect(hands.moves.isEmpty)
        #expect(await brain.turns.allSatisfy(\.speaking))

        agent.ingest(heard(" now open the Notes app", 268.852, 269.812, final: true))
        await wait { !hands.moves.isEmpty }
        #expect(!hands.moves.isEmpty)
        #expect(await brain.turns.last?.request.lowercased().contains("notes app") == true)
    }

    @Test func aStopThatGrowsIntoARequestIsStillARequest() async {
        let brain = ScriptedBrain([[Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
        agent.ingest(heard(" Stop", 10, 10.6))
        agent.ingest(heard(" Stop the music", 10, 11.4, final: true))
        await wait { await brain.turns.contains { !$0.speaking } }
        #expect(await brain.turns.last?.request.lowercased() == "stop the music")
        #expect(!log.states.contains(.stopped))
    }
}

/// Feeds the agent's ear the way a microphone would: loud while `speaking`, the room otherwise.
private final class FakeMic: Sendable {
    let hearing = Hearing()
    private let loud = Mutex(false)
    private let task = Mutex<Task<Void, Never>?>(nil)
    init() {
        hearing.begin(at: 0)
        let now = ProcessInfo.processInfo.systemUptime
        hearing.feed(level: 0.0005, audioEnd: now - 0.02, length: 0.01, now: now - 0.02)
        task.withLock { $0 = Task { [weak self] in
            var last = now
            while !Task.isCancelled {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                // As from a real microphone, no time is left out, however late this wakes.
                self.hearing.feed(level: self.loud.withLock { $0 } ? 0.1 : 0.0005, audioEnd: now, length: now - last, now: now)
                last = now
                try? await Task.sleep(for: .milliseconds(5))
            }
        } }
    }
    func speak(_ on: Bool) { loud.withLock { $0 = on } }
    deinit { task.withLock { $0?.cancel() } }
}

@MainActor @Suite struct EndpointTests {
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func heard(_ text: String, from: Double, final: Bool = false) -> Revision {
        let end = ProcessInfo.processInfo.systemUptime
        return Revision(range: from..<end, words: [], transcript: Fragment(start: from, end: end, text: text, final: final))
    }
    private func make(_ brain: any Brain, _ hands: RecordingHands, _ log: Log, lull: Int, pause: Int?) -> DirectAgent {
        DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(lull), sure: .milliseconds(lull),
                    pause: pause.map { .milliseconds($0) }, status: { log.states.append($0) })
    }
    /// Says the words aloud to the fake microphone for a moment, hands over the transcript, and goes quiet.
    private func say(_ text: String, to agent: DirectAgent, mic: FakeMic, from: Double? = nil) async -> Double {
        let began = from ?? now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        agent.ingest(heard(text, from: began))
        mic.speak(false)
        return began
    }

    /// The recogniser times an unfinished "yes" from the end of the request, before the question: it was ignored until it was final, 1.4 s or more later.
    @Test func aSpokenAnswerCountsBeforeTheRecogniserSettlesIt() async throws {
        let brain = ScriptedBrain([[Step(.confirm("Proceed?"))], [Step(.done("ok"))]])
        let log = Log(), mic = FakeMic()
        let agent = make(brain, RecordingHands(), log, lull: 200, pause: 60)
        agent.hearing = mic.hearing
        let request = heard("send the note", from: now - 0.5, final: true)
        agent.ingest(request)
        await wait { agent.questioning }
        try #require(agent.questioning)
        try await Task.sleep(for: .milliseconds(80))
        let asked = now
        mic.speak(true)
        await wait { mic.hearing.heard(after: asked) != nil }
        let partial = SpokenLine("yes", request.range.upperBound, now)
        mic.speak(false)
        try await SpeechInput(hearing: mic.hearing).transcribe(AsyncStream { $0.yield(partial); $0.finish() }, origin: 0) { agent.ingest($0) }
        await wait { !agent.busy }
        #expect(await brain.turns.last?.answer == "yes")
    }

    /// A cough or a key press took a half-written answer off the screen and put it up again.
    @Test func aSoundWithNoWordsLeavesAHalfWrittenAnswerUp() async throws {
        let (stream, writer) = AsyncThrowingStream<String, any Error>.makeStream()
        let chat = try #require(ChatBrain(ModelChoice(name: "Local", address: "http://localhost:11434/v1", model: "m"), key: nil) { _ in (200, stream) })
        let log = Log(), mic = FakeMic(), screen = ScreenLog(), agent = make(chat, RecordingHands(), log, lull: 60, pause: 60)
        agent.hearing = mic.hearing; agent.screen = screen
        defer { agent.cancel() }
        agent.ingest(heard("explain it", from: now - 0.5, final: true))
        writer.yield(#"data: {"choices":[{"delta":{"content":"done It opens at"}}]}"#)
        await wait { !screen.drafts.isEmpty }
        try await Task.sleep(for: .milliseconds(80))
        mic.speak(true)
        try await Task.sleep(for: .milliseconds(100))
        mic.speak(false)
        try await Task.sleep(for: .milliseconds(400))
        #expect(screen.withdrawn == 0 && screen.current == .done("It opens at"))
        writer.yield(#"data: {"choices":[{"delta":{"content":" nine"}}]}"#)
        writer.yield("data: [DONE]")
        writer.finish()
        await wait { log.ended }
        #expect(screen.answers == ["It opens at nine"])
    }

    /// Asked before the recogniser had closed the request, it wrote the answer onto the end of it, “Write to Sam, yes”, and that was thrown away.
    @Test(arguments: [true, false]) func anAnswerWrittenOntoTheEndOfTheRequestStillCounts(keeps: Bool) async throws {
        let brain = ScriptedBrain([[Step(.confirm("Proceed?"))], [Step(.done("ok"))]])
        let agent = make(brain, RecordingHands(), Log(), lull: 60, pause: nil), began = now - 0.5
        agent.keepsWork = keeps
        agent.ingest(heard("write to Sam", from: began))
        await wait { agent.questioning }
        try #require(agent.questioning)
        try await Task.sleep(for: .milliseconds(60))
        let answer = now, both = Fragment(start: began, end: answer + 0.1, text: "write to Sam, yes", final: true)
        let words = [Fragment(start: began, end: began + 0.4, text: "write to Sam", final: true), Fragment(start: answer, end: answer, text: ", ", final: true),
                     Fragment(start: answer, end: answer + 0.1, text: "yes", final: true)]
        agent.ingest(Revision(range: began..<(answer + 0.1), words: words, transcript: both))
        if keeps { await wait { !agent.busy } } else { try await Task.sleep(for: .milliseconds(150)) }
        #expect(await brain.turns.last?.answer == (keeps ? "yes" : nil) && agent.busy == !keeps)
    }

    /// The recogniser can call half an answer final while they are still saying the rest.
    @Test func anAnswerCalledFinalTooSoonWaitsForTheRestOfIt() async throws {
        let brain = ScriptedBrain([[Step(.confirm("Which one?"))], [Step(.type("half")), Step(.done(""))], [Step(.type("whole")), Step(.done(""))]])
        let hands = RecordingHands(), mic = FakeMic(), agent = make(brain, hands, Log(), lull: 200, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true
        agent.ingest(heard("write to them", from: now - 0.5, final: true))
        await wait { agent.questioning }
        try #require(agent.questioning)
        try await Task.sleep(for: .milliseconds(80))
        let from = now
        mic.speak(true)
        try await Task.sleep(for: .milliseconds(80))
        // No model answers before the next few milliseconds of sound.
        await brain.hold()
        agent.ingest(heard("the second one", from: from, final: true))
        let cut = now
        try await Task.sleep(for: .milliseconds(50))
        await brain.release()
        try await Task.sleep(for: .milliseconds(250))
        mic.speak(false)
        try await Task.sleep(for: .milliseconds(400))
        #expect(hands.moves.isEmpty)
        agent.ingest(heard("on the left", from: cut, final: true))
        await wait { !agent.busy }
        #expect(hands.moves == [.type("whole")])
        let answers = await brain.turns.compactMap(\.answer)
        #expect(answers.contains("the second one on the left"), "\(answers)")
    }

    @Test func silenceAtTheMicrophoneAsksBeforeTheLullButTheAnswerWaitsForIt() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        // A long lull, so the two moments stay apart however busy the machine running the tests is.
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing
        _ = await say("open notes", to: agent, mic: mic)
        let quiet = now
        await wait { await brain.turns.contains { !$0.speaking } }
        let asked = now - quiet
        #expect(asked < 1.5, "asked \(Int(asked * 1000)) ms after the sound stopped, lull is 2500 ms")
        // The plan is back at once, but nothing is done on the strength of a silence alone.
        try? await Task.sleep(for: .milliseconds(120))
        #expect(hands.moves.isEmpty)
        for _ in 0..<1_600 where hands.moves.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(now - quiet >= 2.3)
    }

    @Test func carryingOnAfterASilenceDropsThatQuestionAndNothingFromItRuns() async {
        let brain = ScriptedBrain([[Step(.openApp("Too early")), Step(.done(""))], [Step(.openApp("Notes")), Step(.type("hello")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        // As above: with every test running at once the question alone can take over half a second.
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing
        let began = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        // A natural pause, then the rest of the sentence.
        _ = await say("open notes and write hello", to: agent, mic: mic, from: began)
        await wait(1_600) { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(!hands.moves.contains(.openApp("Too early")))
        #expect(await brain.turns.last { !$0.speaking }?.request == "open notes and write hello")
    }

    /// Words that change after a silence restart the question. Nothing has been done yet, so the restart looks at the screen the usual
    /// way; the slower picture taken on its own is for work that had already touched it.
    @Test(arguments: [true, false]) func aRestartBeforeAnythingWasDoneTakesNoSlowerPictureOfItsOwn(quick: Bool) async {
        let brain = ScriptedBrain([[Step(.openApp("Too early")), Step(.done(""))], [Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let slow = Mutex(0)
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing
        agent.recoveryEyes = { slow.withLock { $0 += 1 }; return shot }
        agent.quickRestart = quick
        var record: RunRecord?
        agent.record = { record = $0 }
        let began = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        _ = await say("open notes now", to: agent, mic: mic, from: began)
        await wait(1_600) { log.ended }
        #expect(hands.moves == [.openApp("Notes")])
        #expect((slow.withLock { $0 } == 0) == quick)
        // The log still says the question was asked again.
        #expect(record?.views?.contains { $0.why.contains("restart") && $0.fresh == !quick } == true)
        #expect(Tuning().restart && !Tuning.before.restart && !Tuning("restart=0").restart)
    }

    @Test func soundAfterTheEndpointHoldsTheAnswerUntilItGoesQuietAgain() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true)
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 150, pause: 60)
        agent.hearing = mic.hearing
        _ = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        // Deliver the answer during actual microphone frames, not before a busy test runner starts the mic.
        let resumed = now
        mic.speak(true)
        await wait { mic.hearing.heard(after: resumed) != nil }
        #expect(mic.hearing.heard(after: resumed) != nil)
        await brain.release()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(hands.moves.isEmpty)
        mic.speak(false)
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func aRoomThatNeverGoesQuietDoesNotHoldTheAnswerForEver() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 150, pause: 60)
        agent.hearing = mic.hearing
        _ = await say("open notes", to: agent, mic: mic)
        await wait { await brain.turns.contains { !$0.speaking } }
        mic.speak(true)
        let began = now
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(now - began < 2.5)
    }

    /// The recogniser reports a word some time after it was said. With `caught`, silence ends the request only once it has reported since
    /// the voice stopped, so the question is not asked without the last words and then thrown away.
    @Test func silenceDoesNotEndARequestWhoseLastWordsAreStillOnTheirWay() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 2_500, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true
        // "open" is reported while they are still saying "notes".
        let began = now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        agent.ingest(heard("open", from: began))
        try? await Task.sleep(for: .milliseconds(80))
        mic.speak(false)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(await brain.turns.allSatisfy(\.speaking))
        // The rest arrives after the voice has stopped: nothing more can be on its way, so it is asked at once.
        agent.ingest(heard("open notes", from: began))
        let reported = now
        await wait { await brain.turns.contains { !$0.speaking } }
        #expect(now - reported < 1.0)
        #expect(await brain.turns.first { !$0.speaking }?.request == "open notes")
        #expect(Tuning().caught && !Tuning.before.caught && !Tuning("caught=0").caught)
        #expect(!Tuning().ahead && Tuning.before.ahead && Tuning("ahead=1").ahead)
    }

    /// The recogniser reports the last words some time after they are said, and the wait before a plan is believed starts at that report.
    /// With `silence` the same wait starts where the voice stopped, so the time the report took is not waited for twice.
    @Test(arguments: [true, false], [true, false]) func theWaitBeforeActingCanCountFromTheEndOfTheVoice(fromVoice: Bool, reportedWhileTalking: Bool) async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 1_500, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true; agent.countsFromVoice = fromVoice
        let began = now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        // A short request can be over before the recogniser has reported any of it: its one report is then its first and its last.
        if reportedWhileTalking { agent.ingest(heard("open", from: began)) }
        try? await Task.sleep(for: .milliseconds(60))
        mic.speak(false)
        // The last word is reported a second after the voice stopped.
        try? await Task.sleep(for: .milliseconds(1_000))
        #expect(hands.moves.isEmpty)
        agent.ingest(heard("open notes", from: began))
        let reported = now
        await wait { !hands.moves.isEmpty }
        let acted = now - reported
        #expect(hands.moves.first == .openApp("Notes"))
        if fromVoice { #expect(acted < 1.2, "acted \(Int(acted * 1000)) ms after the last report; 500 ms of the wait were left") }
        else { #expect(acted >= 1.4, "acted \(Int(acted * 1000)) ms after the last report; the whole wait is 1500 ms") }
    }

    /// Counting from the voice never acts while they can still be heard, and never before the recogniser has caught up with them.
    @Test func countingFromTheVoiceStillWaitsForTheWordsAndForQuiet() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log(), mic = FakeMic()
        let agent = make(brain, hands, log, lull: 400, pause: 60)
        agent.hearing = mic.hearing; agent.waitsForWords = true; agent.countsFromVoice = true
        let began = now
        mic.speak(true)
        try? await Task.sleep(for: .milliseconds(60))
        agent.ingest(heard("open notes", from: began))
        // Still talking, long past the wait: the words have stood still, but nothing is done on them.
        try? await Task.sleep(for: .milliseconds(700))
        #expect(hands.moves.isEmpty)
        mic.speak(false)
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
        #expect(Tuning("silence=1").silence && !Tuning("silence=0").silence && !Tuning.before.silence)
    }

    @Test(arguments: [true, false]) func questionsWhileTheWordsAreStillArrivingCanBeSwitchedOff(ahead: Bool) async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 2_500, pause: nil)
        agent.asksAhead = ahead
        agent.ingest(heard("open notes", from: now - 0.5))
        // Before the words have paused: a question about the words so far, or none at all. The early question is asked about 0.3 s after
        // the words, so it is waited for, never looked for at that same instant.
        if ahead { await wait { await !brain.turns.isEmpty } } else { try? await Task.sleep(for: .milliseconds(600)) }
        let early = await brain.turns
        #expect(early.allSatisfy(\.speaking) && early.isEmpty == !ahead)
        await wait(1_600) { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func withNoSoundSignalTheLullDecidesAsBefore() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 250, pause: 40)
        agent.ingest(heard("open notes", from: now - 0.5))
        try? await Task.sleep(for: .milliseconds(120))
        #expect(await brain.turns.allSatisfy(\.speaking))
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func lettingGoOfTheTalkKeyEndsTheRequestAtOnce() async {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 30_000, pause: nil)
        agent.talk(true)
        agent.ingest(heard("open notes", from: now - 0.5))
        try? await Task.sleep(for: .milliseconds(60))
        #expect(hands.moves.isEmpty)
        agent.talk(false)
        await wait { !hands.moves.isEmpty }
        #expect(hands.moves.first == .openApp("Notes"))
    }

    @Test func aReleaseBeforeTheFirstTranscriptEndsOnlyThatUtterance() async throws {
        let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))], [Step(.key("tab")), Step(.done(""))]])
        let hands = RecordingHands(), log = Log()
        let agent = make(brain, hands, log, lull: 30_000, pause: nil)
        defer { agent.cancel() }
        agent.talk(true)
        let first = heard("open notes", from: now - 0.2)
        agent.talk(false)
        agent.ingest(first)
        await wait { log.ended }
        #expect(hands.moves == [.openApp("Notes")])
        let later = now
        // A phrase read off the clock twice in the same instant has no length, and its words then count twice.
        try await Task.sleep(for: .milliseconds(5))
        agent.ingest(heard("press tab", from: later))
        try await Task.sleep(for: .milliseconds(60))
        #expect(hands.moves == [.openApp("Notes")])
        agent.ingest(heard("press tab", from: later, final: true))
        await wait { !agent.busy }
        #expect(hands.moves == [.openApp("Notes"), .key("tab")])
    }

    @Test func steadyNoiseIsTheRoomAndAVoiceStandsClearOfIt() {
        let hearing = Hearing()
        hearing.begin(at: 100)
        var clock = 10.0, audio = 0.0
        func feed(_ level: Float, for seconds: Double) {
            var left = seconds
            while left > 0 { clock += 0.02; audio += 0.02; left -= 0.02; hearing.feed(level: level, audioEnd: audio, length: 0.02, now: clock) }
        }
        feed(0.02, for: 4)
        #expect(hearing.sound(now: clock) == nil, "a steady hum is not a voice")
        feed(0.2, for: 0.5)
        let voice = hearing.sound(now: clock)
        #expect(voice != nil)
        #expect(abs((voice?.end ?? 0) - (100 + audio)) < 0.001, "on the recogniser's clock")
        #expect(abs((voice?.end ?? 0) - (voice?.start ?? 0) - 0.5) < 0.05)
        feed(0.02, for: 0.3)
        #expect(hearing.sound(now: clock)?.at ?? 0 < clock - 0.25, "the voice has stopped")
        #expect(hearing.sound(now: clock + 1) == nil, "a microphone that stopped reporting is not trusted")
    }
}

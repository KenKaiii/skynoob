import Foundation
import Synchronization
import CoreGraphics
import Testing
@testable import Agent

@Suite struct ClefFlashTests {
    private let turn = Turn(request: "Click the second lane", earlier: [], done: [], app: "")
    private let first = CGPoint(x: 322.5, y: 202)
    private let second = CGPoint(x: 782.5, y: 446)
    private var frame: Shot {
        var picture = shot
        picture.controls = [WindowControls(items: [
            .init(kind: "Button", name: "Outside", point: .zero),
            .init(kind: "Button", name: "Lane", point: first),
            .init(kind: "Button", name: "Lane", point: second, selected: true)
        ])]
        return picture
    }

    @Test func selectionPreservesTheDefaultAndExistingPicker() {
        #expect(DecisionModel.selected("gpt", hasKey: true, signedIn: true) == nil)
        // A login that is gone switches nothing on; OpenRouter agreed to does.
        #expect(DecisionModel.selected("gpt", hasKey: true, signedIn: false) == nil)
        #expect(DecisionModel.selected(ModelRoute.paid, hasKey: true, signedIn: false) == .jev)
        #expect(DecisionModel.selected(ModelRoute.paid, hasKey: true, signedIn: true) == nil)
        #expect(DecisionModel.selected("jev", hasKey: true, signedIn: true) == .jev)
        #expect(DecisionModel.selected("clef-flash", hasKey: false, signedIn: true) == nil)
        #expect(DecisionModel.selected("clef-flash", hasKey: true, signedIn: true) == .clefFlash)
        #expect(DecisionModel.selected("clef-flash", hasKey: true, signedIn: false) == .clefFlash)
    }

    @Test func aPickerSwitchedOnRacesWhicheverModelIsSelected() {
        #expect(DecisionModel.selected("model:Haiku", hasKey: true, signedIn: true) == nil)
        #expect(DecisionModel.selected("model:Haiku", hasKey: true, signedIn: false) == nil)
        #expect(DecisionModel.selected("model:Haiku", picker: "clef-flash", hasKey: true, signedIn: false) == .clefFlash)
        #expect(DecisionModel.selected("model:Haiku", picker: "jev", hasKey: true, signedIn: true) == .jev)
        #expect(DecisionModel.selected("model:Haiku", picker: "clef-flash", hasKey: false, signedIn: true) == nil)
        #expect(DecisionModel.selected("gpt", picker: "clef-flash", hasKey: true, signedIn: true) == .clefFlash)
        // The setting wins over an older stored value; anything unreadable is no picker.
        #expect(DecisionModel.selected("jev", picker: "clef-flash", hasKey: true, signedIn: true) == .clefFlash)
        #expect(DecisionModel.selected("gpt", picker: "other", hasKey: true, signedIn: true) == nil)
        #expect(DecisionModel.selected("clef-flash", picker: nil, hasKey: true, signedIn: true) == .clefFlash)
    }

    @Test func picksFromTheActualPictureAndNeverReplaysAStalePoint() async throws {
        let sent = Mutex(Data())
        let writer = [Step(.type("writer"))]
        let picker = DecisionBrain(.clefFlash, send: { body in
            sent.withLock { $0 = body }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":0.98},"source":{"choice":"c1","confidence":0.96},"last":{"noul":0.93}}}"#.utf8)
        }, fallback: ScriptedBrain([writer, writer, writer]), tuning: Tuning("listfirst=0"))
        let marks = Marks()
        let result = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
        #expect(result == [Step(.click(second, right: false, count: 1), note: "Clicking"), Step(.done(""))])
        #expect(marks.detail.contains("using Clef Flash"))
        let object = try #require(JSONSerialization.jsonObject(with: sent.withLock { $0 }) as? [String: Any])
        #expect(object["model"] as? String == "cloudflare/clef-flash")
        let state = try #require(object["state"] as? [Any])
        #expect((state.last as? [String: Any])?["type"] as? String == "image_url")
        let questions = try #require(object["questions"] as? [String: [String: Any]])
        #expect(questions.values.allSatisfy { ["choice", "noul"].contains($0["type"] as? String) })
        let choices = try #require(questions["source"]?["criteria"] as? [String: String])
        #expect(choices.count == 3 && choices["none"] != nil)
        #expect(choices["c1"] == "Lane at 341,198")
        #expect((state.first as? String)?.contains("(selected)") == true)
        var moved = frame
        moved.controls[0].items.swapAt(1, 2)
        var speaking = turn
        speaking.speaking = true
        #expect(try await picker.next(speaking, shot: moved) == [Step(.click(first, right: false, count: 1), note: "Clicking")])
        let fallback = Marks()
        let reply = try await Marks.$current.withValue(fallback) { try await picker.next(turn, shot: shot) }
        #expect(reply == writer && fallback.detail.contains("using GPT"))
    }

    @Test func aPairedModelWritesOnlyWhenThePickerHandsOver() async throws {
        let writer = [Step(.type("from the model")), Step(.done(""))]
        let handed = DecisionBrain(.clefFlash, send: { _ in Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8) },
                                   fallback: ScriptedBrain([writer]), writerName: "Haiku")
        let marks = Marks()
        #expect(try await Marks.$current.withValue(marks) { try await handed.next(turn, shot: frame) } == writer)
        #expect(marks.detail.contains("using Haiku") && !marks.detail.contains("using GPT") && !marks.detail.contains("using Clef Flash"))
        let picked = DecisionBrain(.clefFlash, send: { _ in
            Data(#"{"answers":{"action":{"choice":"click","confidence":0.98},"source":{"choice":"c1","confidence":0.96}}}"#.utf8)
        }, fallback: ScriptedBrain([writer]), writerName: "Haiku")
        let other = Marks()
        let steps = try await Marks.$current.withValue(other) { try await picked.next(turn, shot: frame) }
        // Nothing the model wrote alongside is carried out once the picker has picked.
        #expect(steps == [Step(.click(second, right: false, count: 1), note: "Clicking")])
        #expect(other.detail.contains("using Clef Flash") && !other.detail.contains("using Haiku"))
    }

    @Test func bothDragEndsMustComeFromTheSameList() async throws {
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Data(#"{"answers":{"action":{"choice":"drag","confidence":1},"source":{"choice":"c0","confidence":1},"drop":{"choice":"c1","confidence":1}}}"#.utf8)
        }, fallback: nil)
        #expect(try await picker.next(turn, shot: frame) == [Step(.drag(first, second), note: "Dragging")])
        var reduced = frame
        reduced.controls[0].items.removeLast()
        await #expect(throws: Issue.self) { try await picker.next(turn, shot: reduced) }
    }

    @Test func incompleteOrUncertainPicksLeaveTheWriterInCharge() async throws {
        let writer = [Step(.type("next")), Step(.done(""))]
        for raw in [#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"none","confidence":1}}}"#,
                    #"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c1","confidence":0.2}}}"#,
                    #"{"answers":{"action":{"choice":"scroll_up","confidence":1}}}"#,
                    #"{"answers":{"action":{"choice":"think","confidence":1}}}"#, "invalid"] {
            let picker = DecisionBrain(.clefFlash, send: { _ in Data(raw.utf8) }, fallback: ScriptedBrain([writer]))
            #expect(try await picker.next(turn, shot: frame) == writer)
        }
        var answer = turn
        answer.answer = "yes"
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Testing.Issue.record("A confirmation answer belongs to the writer")
            return Data()
        }, fallback: ScriptedBrain([writer]))
        #expect(try await picker.next(answer, shot: frame) == writer)
    }

    @Test(arguments: [true, false]) func probeLineSaysWhatTheRequestCostAndWhereItWent(adaptive: Bool) async throws {
        let line = Mutex("")
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Data(#"{"answers":{"action":{"choice":"click","confidence":0.98},"source":{"choice":"c1","confidence":0.96}},"usage":{"prompt_tokens":9335}}"#.utf8)
        }, fallback: nil, tuning: adaptive ? Tuning() : Tuning("adaptive=0"))
        var long = turn
        long.done = ["clicked", "typed"]
        long.memory = "remembered"
        _ = try await picker.quick(long, shot: frame) { text in line.withLock { $0 = text } }
        let text = line.withLock { $0 }
        #expect(text.hasPrefix("Clef Flash: click 0.98, target c1 0.96 of 2 · input 9335 tokens · bytes: action "))
        let controls = frame.controlText(in: frame).utf8.count
        #expect(text.contains(", controls \(controls), steps 12, memory \(adaptive ? 0 : 10), tools 0, picture \((frame.jpeg.count + 2) / 3 * 4)"))
        let sizes = Dictionary(uniqueKeysWithValues: text.components(separatedBy: "bytes: ")[1].components(separatedBy: ", ").map { part in
            let pair = part.split(separator: " ")
            return (String(pair[0]), Int(pair[1]) ?? -1)
        })
        #expect((sizes["source"] ?? 0) > 60 && (sizes["drop"] ?? 0) > (sizes["source"] ?? 0) && (sizes["action"] ?? 0) > 500)
        let silent = DecisionBrain(.clefFlash, send: { _ in Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8) }, fallback: nil)
        _ = try await silent.quick(turn, shot: frame) { text in line.withLock { $0 = text } }
        #expect(line.withLock { $0 }.contains("input ? tokens"))
    }

    @Test func handOverReasonReachesTheRunRecordAsALabel() async throws {
        let cases: [(String, ModelAttempt.Handover?)] = [
            (#"{"answers":{"action":{"choice":"think","confidence":1}}}"#, .think),
            (#"{"answers":{"action":{"choice":"click","confidence":0.6},"source":{"choice":"c1","confidence":1}}}"#, .unsure),
            (#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c1","confidence":0.2}}}"#, .unsure),
            (#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"none","confidence":1}}}"#, .notListed),
            (#"{"answers":{"action":{"choice":"scroll_up","confidence":1}}}"#, .noTarget),
            (#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c1","confidence":1}}}"#, nil)]
        var samples = [ModelAttempt.Sample]()
        for (raw, why) in cases {
            let marks = Marks()
            // One scripted answer a look: asked from the list as well, the first of the two would hand the look over and the second never be read.
            let picker = DecisionBrain(.clefFlash, send: { _ in Data(raw.utf8) }, fallback: ScriptedBrain([[Step(.done(""))]]), tuning: Tuning("listfirst=0"))
            _ = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
            let attempt = try #require(marks.attempts.first { $0.route == .clef })
            #expect(attempt.handed == why && (attempt.terminal == .deferred) == (why != nil))
            samples.append(attempt)
        }
        var record = RunRecord(source: "typed", outcome: "finished", talkingMs: 0, endAfterSpeechMs: 1, endMs: 1, looks: 1, dropped: 0, actions: 0, failed: 0)
        record.attempts = [samples]
        let encoded = try JSONEncoder().encode(record)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("lane"))
        let read = try JSONDecoder().decode(RunRecord.self, from: encoded)
        #expect(read.attempts?.first?.compactMap(\.handed) == [.think, .unsure, .unsure, .notListed, .noTarget])
        #expect(RunLog.summary([read]).contains("handed over: 1 no target, 1 not listed, 1 think, 2 unsure"))
    }

    @Test func maskedProbeOnlyIncludesControlsFromTheRequestedWindow() {
        var picture = frame
        let visible = WindowKey(pid: 2, id: 1, bounds: shot.bounds)
        picture.controls[0].window = visible
        picture.controls.append(WindowControls(window: WindowKey(pid: 3, id: 2, bounds: .zero), title: "Other window"))
        let masked = picture.masked(jpeg: Data([1]), keeping: [visible.bounds])
        #expect(masked.jpeg == Data([1]))
        #expect(masked.controls.map(\.window) == [visible])
    }
}

@Suite struct SingleRouteTests {
    private let point = CGPoint(x: 320, y: 210)
    private let turn = Turn(request: "Please click the North button once.", earlier: [], done: [], app: "")
    private var frame: Shot {
        var frame = shot
        frame.controls = [WindowControls(items: [.init(kind: "Button", name: "North", point: point)])]
        return frame
    }
    private let pick = Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},"last":{"noul":1}}}"#.utf8)

    @Test func optInOnlyAndNoSpeculativeWriterOnAPick() async throws {
        #expect(!Tuning().route && !Tuning.before.route && !Tuning("route=1,route=0").route)
        let writer = ScriptedBrain([[Step(.type("unused"))]])
        let picker = DecisionBrain(.clefFlash, send: { [pick] _ in pick }, fallback: writer, appNames: [], tuning: Tuning("route=1,listfirst=0"))
        let marks = Marks()
        let result = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
        #expect(result == [Step(.click(point, right: false, count: 1), note: "Clicking"), Step(.done(""))])
        #expect(await writer.turns.isEmpty)
        #expect(marks.attempts.map(\.route) == [.clef] && marks.attempts.first?.won == true)
        #expect(marks.attempts.first?.prepareMs != nil && marks.detail.contains("using Clef Flash"))
    }

    @Test func handoffStartsOneWriterAfterTheDecisionAndPreservesConfirmation() async throws {
        let confirm = [Step(.confirm("Proceed?"))]
        for raw in [#"{"answers":{"action":{"choice":"think","confidence":1}}}"#,
                    #"{"answers":{"action":{"choice":"click","confidence":0.1}}}"#, "invalid", "offline"] {
            let writer = ScriptedBrain([confirm])
            let picker = DecisionBrain(.clefFlash, send: { _ in
                #expect(await writer.turns.isEmpty)
                if raw == "offline" { throw Issue("offline") }
                return Data(raw.utf8)
            }, fallback: writer, writerName: "Other", appNames: [], tuning: Tuning("route=1,listfirst=0"))
            let marks = Marks()
            let result = try await Marks.$current.withValue(marks) { try await picker.next(turn, shot: frame) }
            #expect(result == confirm)
            #expect(await writer.turns.map(\.request) == [turn.request])
            #expect(marks.attempts.count == 1 && marks.detail.contains("using Other"))
            #expect(marks.attempts.first?.terminal == (raw.hasPrefix("{") ? .deferred : .failed))
        }
    }

    @Test func uncertainOrContextualRequestsGoStraightToWriter() async throws {
        let writer = ScriptedBrain([])
        let picker = DecisionBrain(.clefFlash, send: { _ in
            Testing.Issue.record("Unexpected picker call")
            return Data()
        }, fallback: writer, appNames: [], tuning: Tuning("route=1"))
        var duplicate = frame, disabled = frame, background = frame, outside = frame
        duplicate.controls.append(frame.controls[0]); disabled.controls[0].items[0].enabled = false
        background.controls[0].backgroundApp = "Other"; outside.controls[0].items[0].point = .zero
        for picture in [duplicate, disabled, background, outside, shot] {
            _ = try await picker.next(turn, shot: picture)
        }
        var answer = turn, recovery = turn, receipt = turn, earlier = turn, held = turn, memory = turn, partial = turn
        answer.answer = "yes"; recovery.recovering = true; receipt.done = ["attempted"]
        earlier.earlier = ["prior request"]; held.input = "Held: shift"; memory.memory = "preference"
        partial.request = "click North then type hello"; partial.speaking = true
        let context = [answer, recovery, receipt, earlier, held, memory, partial]
        for request in context { _ = try await picker.next(request, shot: frame) }
        let requests = ["type here", "press return", "press tab twice", "click North and wait", "click the other one"]
        for words in requests {
            var edit = turn; edit.request = words
            _ = try await picker.next(edit, shot: frame)
        }
        let turns = await writer.turns
        #expect(turns.count == 5 + context.count + requests.count)
        #expect(turns[5].answer == "yes" && turns[6].recovering && turns[7].done == receipt.done)
    }

    @Test func cancellationDoesNotStartAFallback() async throws {
        let writer = ScriptedBrain([])
        let picker = DecisionBrain(.clefFlash, send: { _ in throw CancellationError() }, fallback: writer, appNames: [], tuning: Tuning("route=1"))
        await #expect(throws: CancellationError.self) { try await picker.next(turn, shot: frame) }
        #expect(await writer.turns.isEmpty)
    }

    @MainActor @Test func navigationKeepsTheLookAndAFailureGetsAFreshPictureNotAReplay() async throws {
        for fail in [false, true] {
            let writer = ScriptedBrain([[Step(.done("checked"))]]), log = Log(), hands = RecordingHands()
            if fail { hands.failing = .key("left") }
            let captures = Mutex([String]())
            let run = DirectAgent(brain: SingleRoute(writer), hands: hands, eyes: {
                captures.withLock { $0.append("normal") }; return shot
            }, calm: { _, _ in }, status: { log.states.append($0) })
            run.recoveryEyes = { captures.withLock { $0.append("fresh") }; return shot }
            var record: RunRecord?
            run.record = { record = $0 }
            run.submit("Press left arrow.")
            await wait { log.ended }
            let measured = try #require(record)
            #expect(measured.local == 1 && measured.actions == 1 && measured.asks == (fail ? 1 : 0))
            #expect(measured.looks == (fail ? 2 : 1) && measured.failed == (fail ? 1 : 0))
            #expect(captures.withLock { $0 } == (fail ? ["normal", "fresh"] : ["normal"]))
            #expect(hands.moves == (fail ? [] : [.key("left")]))
            #expect(log.states.last == .finished(fail ? "checked" : ""))
            let turns = await writer.turns
            if fail { #expect(turns.count == 1 && turns.first?.recovering == true && turns.first?.done.first?.contains("FAILED:") == true) }
            else { #expect(turns.isEmpty) }
        }
    }

    @MainActor @Test func partialShortcutWaitsForTheFinalWordsAndPicture() async throws {
        let writer = ScriptedBrain([]), log = Log(), hands = RecordingHands()
        let captures = Mutex(0)
        let run = DirectAgent(brain: SingleRoute(writer), hands: hands, eyes: {
            captures.withLock { $0 += 1 }; return shot
        }, quiet: .milliseconds(5), lull: .seconds(30), status: { log.states.append($0) })
        var record: RunRecord?
        run.record = { record = $0 }
        run.ingest(said("press tab", final: false))
        await wait { captures.withLock { $0 } == 1 }
        #expect(captures.withLock { $0 } == 1 && hands.moves.isEmpty)
        run.ingest(said("press right arrow"))
        await wait { log.ended }
        let measured = try #require(record)
        #expect(measured.looks == 2 && measured.asks == 0 && measured.local == 1)
        #expect(await writer.turns.isEmpty)
        #expect(captures.withLock { $0 } == 2 && hands.moves == [.key("right")])
    }
}

@Suite struct PickerFirstTests {
    @Test func bothPickersCanActDuringSpeechThenHandTheNextLookToTheWriter() async throws {
        #expect(!Tuning().pickerFirst && !Tuning.before.pickerFirst && !Tuning("pickerfirst=1,pickerfirst=0").pickerFirst)
        for model in DecisionModel.allCases {
            let writer = ScriptedBrain([[Step(.type("draft")), Step(.done(""))]])
            let calls = Mutex(0)
            let brain = DecisionBrain(model, send: { _ in
                #expect(await writer.turns.isEmpty)
                let count = calls.withLock { $0 += 1; return $0 }
                if count == 1 {
                    return Data(#"{"answers":{"action":{"choice":"open_app","confidence":1},"app":{"choice":"app0"},"last":{"noul":1}}}"#.utf8)
                }
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
            }, fallback: writer, appNames: ["Editor"], tuning: Tuning("pickerfirst=1"))
            var turn = Turn(request: "bring up Editor", speaking: true, earlier: ["previous task"], done: [], app: "")
            let opening = try await brain.next(turn, shot: shot)
            #expect(opening.map(\.move) == [.openApp("Editor")])
            #expect(await writer.turns.isEmpty)
            turn.speaking = false; turn.request += " and write a draft"; turn.done = ["open_app Editor → ATTEMPTED: opened"]
            let result = try await brain.next(turn, shot: shot)
            #expect(result.map(\.move) == [.type("draft"), .done("")])
            #expect(calls.withLock { $0 } == 2)
            let turns = await writer.turns
            #expect(turns.count == 1 && turns.first?.text == turn.text)
        }
    }

    @Test func canceledPicksNeverStartTheWriterAndAnswersGoStraightToIt() async throws {
        let writer = ScriptedBrain([[Step(.done("answered"))]])
        let count = Mutex(0)
        let brain = DecisionBrain(.clefFlash, send: { _ in
            count.withLock { $0 += 1 }
            throw CancellationError()
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1"))
        var turn = Turn(request: "move this", earlier: [], done: [], app: "")
        await #expect(throws: CancellationError.self) { try await brain.next(turn, shot: shot) }
        #expect(await writer.turns.isEmpty)
        turn.answer = "yes"
        #expect(try await brain.next(turn, shot: shot) == [Step(.done("answered"))])
        #expect(count.withLock { $0 } == 1)
        #expect(await writer.turns.first?.answer == "yes")
    }
}

@Suite struct AdaptivePickerTests {
    private let request = Turn(request: "continue", earlier: [], done: [], app: "")
    private let pick = Data(#"{"answers":{"action":{"choice":"escape","confidence":1}}}"#.utf8)

    @Test func fastSelectionSparesTheWriterAndPrivateContinuationsSkipThePicker() async throws {
        #expect(Tuning().adaptive && !Tuning.before.adaptive && !Tuning("adaptive=0").adaptive)
        for model in DecisionModel.allCases {
            let writer = ScriptedBrain([[Step(.done("result"))], [Step(.done("confirmed"))]])
            let count = Mutex(0)
            let brain = DecisionBrain(model, send: { _ in
                count.withLock { $0 += 1 }
                return Data(#"{"answers":{"action":{"choice":"open_app","confidence":1},"app":{"choice":"app0"}}}"#.utf8)
            }, fallback: writer, appNames: ["Editor"])
            let partial = Turn(request: "open Editor", speaking: true, earlier: [], done: [], app: "")
            #expect(try await brain.next(partial, shot: shot).map(\.move) == [.openApp("Editor")])
            #expect(await writer.turns.isEmpty)
            var turn = request
            turn.writerContinuation = true
            turn.done = ["private result"]
            #expect(try await brain.next(turn, shot: shot) == [Step(.done("result"))])
            turn.writerContinuation = false
            turn.answer = "yes"
            #expect(try await brain.next(turn, shot: shot) == [Step(.done("confirmed"))])
            #expect(count.withLock { $0 } == 1)
            let turns = await writer.turns
            #expect(turns.count == 2 && turns.first?.done == turn.done && turns.last?.answer == "yes")
        }
    }

    @Test func newWordsAfterAReadingAreAskedOfBothAndNeverEndedByThePicker() async throws {
        var turn = request
        turn.done = ["private result"]; turn.writerContinuation = true
        #expect(DecisionActions(turn, hasApps: false).operations["done"] != nil)
        turn.since = "open the first one"
        #expect(DecisionActions(turn, hasApps: false).operations["done"] == nil)
        #expect(Tuning().joined && !Tuning.before.joined && !Tuning("joined=0").joined)
        #expect("Read this, now open it".beyond("read this") == "now open it" && "read that".beyond("read this") == "read that" && "Read this.".beyond("read this") == nil)
        turn.speaking = true
        let quiet = Data(#"{"answers":{"action":{"choice":"listen","confidence":1}}}"#.utf8), goes = ScriptedBrain([], early: [[Step(.key("tab"))]])
        #expect(try await DecisionBrain(send: { _ in quiet }, fallback: goes, appNames: [], tuning: Tuning("listfirst=0")).next(turn, shot: shot).map(\.move) == [.key("tab")])
        for joined in [true, false] {
            let count = Mutex(0), writer = ScriptedBrain([], early: [[Step(.done("written"))]], hold: joined), pick = pick
            let brain = DecisionBrain(send: { data in
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]), state = String(describing: body["state"] ?? "")
                #expect(state.contains("open the first one") && state.contains("as part of the same request"))
                count.withLock { $0 += 1 }; return pick
            }, fallback: writer, appNames: [], tuning: Tuning("listfirst=0,joined=\(joined ? 1 : 0)"))
            let steps = try await brain.next(turn, shot: shot).map(\.move)
            #expect(steps == (joined ? [.key("escape")] : [.done("written")]) && count.withLock { $0 } == (joined ? 1 : 0))
        }
    }

    @Test func aStalledPickerCannotHoldOrReplaceAReadyWriter() async throws {
        let commands = [Step(.type("once")), Step(.done(""))]
        let writer = ScriptedBrain([commands]), marks = Marks()
        let brain = DecisionBrain(send: { [pick] _ in
            do { try await Task.sleep(for: .seconds(3)) } catch { return pick }
            return pick
        }, fallback: writer, appNames: [])
        let began = Marks.now
        let result = try await Marks.$current.withValue(marks) { try await brain.next(request, shot: shot) }
        #expect(result == commands && Marks.now - began < 0.5)
        #expect(await writer.turns.count == 1)
        let attempt = try #require(marks.attempts.first)
        #expect(attempt.terminal == .canceled && attempt.won == false && (attempt.blockedMs ?? 999) < 250)
    }

    @Test func cancellingDuringHeadStartDoesNotSendAWriterRequest() async throws {
        let writer = ScriptedBrain([]), entered = AsyncStream<Void>.makeStream()
        let brain = DecisionBrain(send: { [pick] _ in
            entered.continuation.finish()
            try await Task.sleep(for: .seconds(3))
            return pick
        }, fallback: writer, appNames: [])
        let partial = Turn(request: "continue", speaking: true, earlier: [], done: [], app: "")
        let task = Task { try await brain.next(partial, shot: shot) }
        for await _ in entered.stream {}
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await writer.turns.isEmpty)
    }

    @Test func writerFailureDoesNotDiscardAValidPickerResponse() async throws {
        struct Broken: Brain {
            let started: AsyncStream<Void>.Continuation
            func next(_ turn: Turn, shot: Shot) async throws -> [Step] { started.finish(); throw URLError(.badServerResponse) }
        }
        let gate = AsyncStream<Void>.makeStream()
        let brain = DecisionBrain(send: { [pick] _ in
            for await _ in gate.stream {}
            return pick
        }, fallback: Broken(started: gate.continuation), appNames: [])
        #expect(try await brain.next(request, shot: shot) == [Step(.key("escape"))])
    }
}

private actor AlternatingWriter: Brain {
    let writeFirst: Bool
    var asks = [Int]()
    init(writeFirst: Bool) { self.writeFirst = writeFirst }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let index = turn.done.count
        asks.append(index)
        if index.isMultiple(of: 2) != writeFirst { return [Step(.key("loser"))] }
        var steps = [Step.typed("dra", more: true), Step.typed("ft")]
        if index == 2 { steps.append(Step(.done(""))) }
        return steps
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: [true, false])
    func modelsAlternateInOneRequestAndReobserveEachTarget(writeFirst: Bool) async throws {
        let writer = AlternatingWriter(writeFirst: writeFirst), captures = Mutex(0), sent = Mutex(0)
        let pair = DecisionBrain(send: { data in
            let index = sent.withLock { $0 += 1; return $0 - 1 }
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((payload["state"] as? [Any])?.first as? String)
            let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            #expect(fields["userRequest"] as? String == "finish the workflow")
            #expect((fields["stepResults"] as? [String])?.count == index)
            let questions = try #require(payload["questions"] as? [String: [String: Any]])
            #expect(questions["next"] != nil && questions["control"] != nil)
            if index.isMultiple(of: 2) == writeFirst {
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1},"next":{"choice":"screen","confidence":1}}}"#.utf8)
            }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"control":{"choice":"c0","confidence":0.95},"last":{"noul":\#(index == 2 ? 1 : 0)}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0,listfirst=0"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: pair, hands: hands, eyes: {
            let index = captures.withLock { $0 += 1; return $0 - 1 }
            var frame = shot, window = WindowControls()
            window.items = [.init(kind: "Button", name: "Next", point: CGPoint(x: 400 + 100 * index, y: 250))]
            frame.controls = [window]
            return frame
        }, calm: { _, _ in }, rounds: 4, status: { log.states.append($0) })
        run.submit("finish the workflow")
        await wait { log.ended }
        #expect(log.states.last == .finished(""))
        #expect(captures.withLock { $0 } == 3 && sent.withLock { $0 } == 3)
        let expected = (0...2).flatMap { i -> [Move] in
            if i.isMultiple(of: 2) == writeFirst { return [.type("dra"), .type("ft")] }
            return [.click(CGPoint(x: 400 + 100 * i, y: 250), right: false, count: 1)]
        }
        #expect(hands.moves == expected)
        let asks = await writer.asks
        #expect(!asks.contains(writeFirst ? 1 : 2))
        #expect(asks.contains(writeFirst ? 0 : 1))
        if writeFirst { #expect(asks == [0, 2]) }
    }

    @Test func uncertainBoxesCanUseAConfidentControlButNotAGuess() async throws {
        var frame = shot, list = WindowControls()
        let target = CGPoint(x: 720, y: 430)
        list.items = [.init(kind: "Button", name: "Continue", point: target)]
        frame.controls = [list]
        for (id, score, usable) in [("c0", 0.9, true), ("c0", 0.2, false), ("none", 1.0, false), ("c9", 1.0, false)] {
            let picker = DecisionBrain(send: { _ in
                Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"box":{"left":0,"top":0,"right":0.1,"bottom":0.1},"confidence":0.1},"control":{"choice":"\#(id)","confidence":\#(score)}}}"#.utf8)
            }, fallback: nil, appNames: [])
            let moves = try await picker.quick(request, shot: frame)?.map(\.move)
            #expect(moves == (usable ? [.click(target, right: false, count: 1)] : nil))
        }
    }

    @Test func forecastsDoNotCarryThroughRecoveryOrAnUncertainDecision() async throws {
        let writer = ScriptedBrain([[Step(.type("a"))], [Step(.type("b"))]])
        let count = Mutex(0)
        let brain = DecisionBrain(send: { _ in
            let i = count.withLock { $0 += 1; return $0 }
            if i == 2 { try await Task.sleep(for: .seconds(2)) }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":0.15},"next":{"choice":"screen","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [])
        #expect(try await brain.next(request, shot: shot) == [Step(.type("a"))])
        var recovering = request
        recovering.pickerFirstLook = true; recovering.recovering = true; recovering.done = ["FAILED: no effect"]
        let start = Marks.now
        #expect(try await brain.next(recovering, shot: shot) == [Step(.type("b"))])
        #expect(Marks.now - start < 0.5)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: ["back", "cmd+[", "forward"])
    func navigationKeepsTheWriterEvenWithAnonymousClicksAndAScreenForecast(key: String) async throws {
        let first = Move.click(CGPoint(x: 580, y: 650), right: false, count: 1)
        let writer = ScriptedBrain([[Step(first)], [Step(.key(key))], [Step(.wait(0))], [Step(.done("checked"))]])
        let picks = Mutex([[String]]()), captures = Mutex(0)
        let brain = DecisionBrain(send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            let look = picks.withLock { $0.append(fields["viewsBeforeSteps"] as? [String] ?? []); return $0.count }
            if look == 1 || look == 3 {
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1},"next":{"choice":"screen","confidence":1}}}"#.utf8)
            }
            if look == 2 {
                return Data(#"""
                {"answers":{"action":{"choice":"click","confidence":1},"next":{"choice":"screen","confidence":1},
                "source":{"box":{"left":0.7,"top":0.4,"right":0.8,"bottom":0.6},"confidence":1}}}
                """#.utf8)
            }
            // A new race here would reopen the very first target.
            return Data(#"""
            {"answers":{"action":{"choice":"click","confidence":1},"last":{"noul":1},
            "source":{"box":{"left":0.2,"top":0.4,"right":0.3,"bottom":0.6},"confidence":1}}}
            """#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: brain, hands: hands, eyes: {
            captures.withLock { $0 += 1 }; return shot
        }, calm: { _, _ in }, rounds: 6, status: { log.states.append($0) })
        run.submit("check the item and return")
        await wait { log.ended }
        #expect(log.states.last == .finished("checked"))
        #expect(hands.moves == [first, .click(CGPoint(x: 1541, y: 651), right: false, count: 1), .key(key), .wait(0)])
        #expect(captures.withLock { $0 } == 5)
        let views = picks.withLock { $0 }
        let turns = await writer.turns
        #expect(views.map(\.count) == [0, 1, 2])
        #expect(views.last == ["1. click at 25% across, 50% down", "2. click at 75% across, 50% down"])
        #expect(turns.last?.actionViews == views.last)
        #expect(turns.map(\.writerContinuation) == [false, false, true, true])
        #expect(turns.last?.text.contains("key " + key) == true)
    }

    @MainActor @Test func returningByClickUsesTheWriterWithoutBlockingAnIntentionalRepeatOrLeakingToAnotherRequest() async throws {
        let point = CGPoint(x: 500, y: 400)
        let click = Move.click(point, right: false, count: 1)
        let writer = ScriptedBrain([[Step(click), Step(.done("again"))]])
        let picks = Mutex([String]()), captures = Mutex(0)
        let brain = DecisionBrain(send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            let look = picks.withLock { $0.append(state); return $0.count }
            return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"control":{"choice":"c0","confidence":1},"last":{"noul":\#(look >= 3 ? 1 : 0)}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1,listfirst=0"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: brain, hands: hands, eyes: {
            let look = captures.withLock { $0 += 1; return $0 }
            var picture = shot
            let window = WindowKey(pid: 42, id: 9, bounds: picture.bounds)
            picture.windows = [window]
            let title = look == 2 ? "Detail" : look > 3 ? "New view" : "Index"
            let label = look == 2 ? "Close" : look > 3 ? "Current" : "Blue item"
            let item = WindowControls.Item(kind: "Button", name: label, point: point)
            picture.controls = [WindowControls(window: window, receivesKeys: true, title: title, items: [item])]
            return picture
        }, calm: { _, _ in }, rounds: 4, status: { log.states.append($0) })
        run.submit("open it, return and open it again")
        await wait { log.ended }
        #expect(log.states.last == .finished("again"))
        #expect(hands.moves == [click, click, click])
        let turn = try #require(await writer.turns.last)
        #expect(turn.writerContinuation && turn.actionViews.count == 2)
        #expect(turn.actionViews.first?.contains("Blue item") == true && turn.text.contains("Detail"))
        #expect(run.memory.recent.first?.steps.joined().contains("Blue item") == false)
        log.states.removeAll()
        run.submit("click the current control")
        await wait { log.ended }
        #expect(log.states.last == .finished(""))
        let states = picks.withLock { $0 }
        #expect(states.count == 3)
        #expect(states.last?.contains("viewsBeforeSteps") == false && states.last?.contains("Blue item") == false)
    }
}

@Suite struct DecisionActionTests {
    private static let turn = Turn(request: "Open https://example.org/catalog?item=2 in Editor", earlier: [], done: ["first"], app: "")
    private static let frame: Shot = {
        var frame = shot
        let item = WindowControls.Item(kind: "Button", name: "Folder", point: CGPoint(x: 500, y: 450), bounds: CGRect(x: 400, y: 400, width: 200, height: 100))
        frame.controls = [WindowControls(items: [item])]
        return frame
    }()

    private func choose(_ action: String, model: DecisionModel, extra: [String: String] = [:], turn: Turn = Self.turn, tune: String = "",
                        undo: Double? = nil) async throws -> [Step]? {
        let picker = DecisionBrain(model, send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(body["model"] as? String == model.id)
            let questions = try #require(body["questions"] as? [String: [String: Any]])
            let criteria = try #require(questions["action"]?["criteria"] as? [String: String])
            #expect((criteria["listen"] != nil) == (turn.speaking && tune.isEmpty) && (questions["undo"] != nil) == tune.isEmpty)
            if turn.speaking, !tune.isEmpty {
                #expect(Set(criteria.keys) == Set(DecisionActions.early.keys).union(["open_app"]))
                #expect(questions["key"] == nil && questions["modifiers"] == nil && questions["url"] == nil)
            } else { #expect(criteria[action] != nil && (criteria["done"] != nil) == !turn.speaking) }
            var answers: [String: Any] = ["action": ["choice": action, "confidence": action == "listen" ? 0.4 : 1]]
            if let undo { answers["undo"] = ["noul": undo] }
            for (name, value) in extra {
                let options = try #require(questions[name]?["criteria"] as? [String: String])
                let id = try #require(options.first { $0.value == value || $0.key == value }?.key)
                answers[name] = ["choice": id, "confidence": 1]
            }
            if model.supportsBoxes {
                answers["source"] = ["box": ["left": 0.25, "top": 0.25, "right": 0.75, "bottom": 0.75], "confidence": 1]
            } else { answers["source"] = ["choice": "c0", "confidence": 1] }
            return try JSONSerialization.data(withJSONObject: ["answers": answers])
        }, fallback: nil, appNames: ["Editor"], tuning: Tuning(tune))
        return try await picker.quick(turn, shot: Self.frame)
    }

    @Test func compatibleModelIDsUseTheSharedProtocol() throws {
        #expect(DecisionModel(rawValue: "google/gemini-decision-2") == .gemini)
        #expect(DecisionModel.selected("gpt", picker: "gemini-decision-2", hasKey: true, signedIn: true) == .gemini)
        #expect(DecisionModel(rawValue: "https://example.org") == nil)
        #expect(DecisionModel(rawValue: "model:Example/name") == nil)
        let other = try #require(DecisionModel(rawValue: "provider/screen-reader"))
        #expect(other.route == .decision && other.id == "provider/screen-reader")
        #expect(DecisionModel.selected("gpt", picker: other.rawValue, hasKey: false, signedIn: true) == nil)
        #expect(DecisionModel.selected("gpt", picker: other.rawValue, hasKey: true, signedIn: true) == other)
    }

    @Test func namedKeysAndShortcutsResolveToMacBindings() async throws {
        let pairs = ["back": "cmd+[", "forward": "cmd+]", "refresh": "cmd+r", "reopen_tab": "cmd+shift+t", "close_tab": "cmd+w", "next_tab": "ctrl+tab",
                     "minimize": "cmd+m", "fullscreen": "ctrl+cmd+f", "zoom_in": "cmd+=", "zoom_out": "cmd+-", "zoom_reset": "cmd+0",
                     "top": "cmd+up", "bottom": "cmd+down", "play_pause": "space", "seek_back": "left", "seek_forward": "right"]
        for (name, binding) in pairs { #expect(KeyCombo(name) == KeyCombo(binding) && KeyCombo(name) != nil) }
        for name in DecisionActions.shortcuts.keys {
            #expect(KeyCombo(name) != nil)
            var expected = Step(.key(name))
            expected.decisionFollowup = name == "back" || name == "forward"
            #expect(try await choose(name, model: .gemini) == [expected])
        }
    }

    @Test(arguments: DecisionModel.allCases)
    func sharedParametersAndTargeting(model: DecisionModel) async throws {
        let at = model.supportsBoxes ? shot.point(480, 300) : CGPoint(x: 500, y: 450)
        #expect(try await choose("hover", model: model)?.first?.move == .hover(at))
        let scrolls = ["scroll_left": (-9, 0), "scroll_right": (9, 0), "scroll_up": (0, -9), "scroll_down": (0, 9)]
        for (name, ticks) in scrolls {
            let result = try await choose(name, model: model, extra: ["distance": "n9"])
            #expect(result?.first?.move == .scroll(at, dx: ticks.0, dy: ticks.1))
        }
        #expect(try await choose("key", model: model, extra: ["key": "p", "modifiers": "cmd_shift"]) == [Step(.key("cmd+shift+p"))])
        #expect(try await choose("key", model: model) == nil)
        #expect(try await choose("modifier_click", model: model, extra: ["modifiers": "none"]) == nil)
        #expect(try await choose("wait", model: model, extra: ["duration": "ms2000"]) == [Step(.wait(2))])
        let link = try #require(URL(string: "https://example.org/catalog?item=2"))
        #expect(try await choose("open_url", model: model, extra: ["url": "url0"]) == [Step(.openURL(link))])
        #expect(try await choose("open_url", model: model, extra: ["url": "none"]) == nil)
        let operations = ["middle_click": "click", "modifier_click": "click", "long_press": "long", "mouse_down": "down", "right_down": "down",
                          "mouse_up": "up", "right_up": "up", "key_down": "keydown", "key_up": "keyup", "release": "release",
                          "volume_up": "volume", "volume_down": "volume", "mute": "volume", "unmute": "volume"]
        for (action, op) in operations {
            let steps = try await choose(action, model: model, extra: ["duration": "ms1500", "modifiers": "cmd_shift", "key": "shift"])
            guard case .tool(let call) = steps?.first?.move else { Issue.record("Missing input for \(action)"); continue }
            let args = call.arguments
            #expect(call.name == .input && args["op"] as? String == op)
            if ["click", "long", "down"].contains(op) { #expect(try call.point(args["at"]) == at) }
            if action == "modifier_click" { #expect(args["modifiers"] as? String == "cmd+shift") }
            if action == "middle_click" { #expect(args["button"] as? String == "middle") }
            if action == "long_press" { #expect(args["ms"] as? Int == 1500) }
            if op == "volume" { #expect(args["change"] as? String == action) }
            if op == "keydown" || op == "keyup" { #expect(args["key"] as? String == "shift") }
        }
        let region = try await choose("copy_region", model: model)
        guard case .tool(let copy) = region?.first?.move else { Issue.record("Missing screen crop"); return }
        #expect(copy.name == .copyRegion)
        let expected = model.supportsBoxes ? CGRect(x: 580, y: 350, width: 960, height: 600) : CGRect(x: 400, y: 400, width: 200, height: 100)
        #expect(try copy.region() == expected)
        var speaking = Self.turn; speaking.speaking = true
        #expect(try await choose("back", model: model, turn: speaking, tune: "during=0") == nil)
        #expect(try await choose("paste", model: model, turn: speaking, tune: "during=0") == nil)
        // Working while they talk: any listed step may come early, nothing yet is an answer of its own, and what cannot be undone waits.
        let early = try await choose("back", model: model, turn: speaking)
        #expect(early?.map(\.move) == [.key("back")])
        #expect(try await choose("listen", model: model, turn: speaking)?.isEmpty == true)
        #expect(try await choose("hover", model: model, turn: speaking, undo: 0.3)?.isEmpty == true)
        #expect(try await choose("hover", model: model, undo: 0.3) == nil)
        #expect(try await choose("hover", model: model, undo: 0.95)?.count == 1)
    }

    @Test func volumeStepsStayWithinTheOutputRange() {
        #expect(OutputVolume.level(0, raising: false) == 0 && OutputVolume.level(1, raising: true) == 1)
        #expect(OutputVolume.level(0.5, raising: true) == 0.5625 && OutputVolume.level(0.5, raising: false) == 0.4375)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: DecisionModel.allCases)
    func theDecisionModelCanGoBackAndVerifyWithoutTheWriter(model: DecisionModel) async throws {
        let writer = ScriptedBrain([[Step(.key("loser"))]]), sent = Mutex(0), captures = Mutex(0)
        let pair = DecisionBrain(model, send: { data in
            let n = sent.withLock { $0 += 1; return $0 }
            if n == 1 { return Data(#"{"answers":{"action":{"choice":"back","confidence":1},"last":{"noul":1}}}"#.utf8) }
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((body["state"] as? [Any])?.first as? String)
            #expect(state.contains("key back") && state.contains("followUp"))
            return Data(#"{"answers":{"action":{"choice":"done","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1"))
        let hands = RecordingHands(), log = Log()
        let run = DirectAgent(brain: pair, hands: hands, eyes: { captures.withLock { $0 += 1 }; return shot },
                              calm: { _, _ in }, rounds: 3, status: { log.states.append($0) })
        run.submit("go back")
        await wait { log.ended }
        #expect(log.states.last == .finished("") && hands.moves == [.key("back")])
        #expect(captures.withLock { $0 } == 2 && sent.withLock { $0 } == 2)
        #expect(await writer.turns.isEmpty)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: DecisionModel.allCases)
    func spokenBackSupersedesAnActiveVideoTask(model: DecisionModel) async throws {
        let hands = RecordingHands(), log = Log(), writer = ScriptedBrain([])
        let pending = Mutex(false), count = Mutex(0), looks = Mutex(0)
        let brain = DecisionBrain(model, send: { data in
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require((payload["state"] as? [Any])?.first as? String)
            let fields = try #require(JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            let questions = try #require(payload["questions"] as? [String: [String: Any]])
            let actions = try #require(questions["action"]?["criteria"] as? [String: String])
            let n = count.withLock { $0 += 1; return $0 }
            if n == 1 {
                return Data(#"{"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},"control":{"choice":"c0","confidence":1}}}"#.utf8)
            }
            if n == 2 {
                pending.withLock { $0 = true }
                try await Task.sleep(for: .seconds(5))
                throw CancellationError()
            }
            #expect(fields["userRequest"] as? String == "go back")
            #expect((fields["earlierGoalContext"] as? String)?.contains("click the video") == true)
            if n == 3 {
                #expect(actions["done"] == nil && actions["back"] != nil)
                return Data(#"{"answers":{"action":{"choice":"back","confidence":1},"last":{"noul":1}}}"#.utf8)
            }
            #expect(actions["done"] != nil && fields["followUp"] as? String == Turn.verifyNavigation)
            #expect((fields["stepResults"] as? [String])?.last?.contains("key back") == true)
            return Data(#"{"answers":{"action":{"choice":"done","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("pickerfirst=1,listfirst=0"))
        let at = CGPoint(x: 460, y: 330)
        let run = DirectAgent(brain: brain, hands: hands, eyes: {
            var picture = shot
            let n = looks.withLock { $0 += 1; return $0 }
            let window = WindowKey(pid: 1, id: 7, bounds: shot.bounds)
            picture.windows = [window]
            picture.controls = [WindowControls(window: window, receivesKeys: true, title: n == 2 || n == 3 ? "Player" : "List",
                                               items: [.init(kind: "Link", name: "Video", point: at)])]
            return picture
        }, calm: { _, _ in }, rounds: 5, status: { log.states.append($0) })
        run.ingest(said("click the video"))
        await wait { pending.withLock { $0 } }
        run.ingest(said("go back", at: 4))
        await wait { log.ended }
        #expect(log.states.last == .finished("") && looks.withLock { $0 } == 4)
        #expect(hands.moves == [.click(at, right: false, count: 1), .key("back")])
        #expect(await writer.turns.isEmpty)
    }
}

extension AdaptivePickerTests {
    @Test func delayedDecisionAfterAnUpdate() async throws {
        let writer = ScriptedBrain([[Step(.type("new title"))]])
        let pair = DecisionBrain(.gemini, send: { _ in
            try await Task.sleep(for: .milliseconds(1500))
            return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [])
        var turn = Turn(request: "draft\nUser update: change the title", earlier: [], done: ["1. opened"], app: "")
        turn.update = Turn.Update(previous: "draft", latest: "change the title", boundary: 1)
        let start = Marks.now
        let steps = try await pair.next(turn, shot: shot)
        let elapsed = Marks.ms(Marks.now - start)
        #expect(steps == [Step(.type("new title"))])
        #expect(await writer.turns.count == 1)
        #expect(elapsed < 1300)
        print("Local delayed decision: \(elapsed) ms")
    }
}

// The screen advances on delivered input only. Losing and interrupted replies deliberately contain stale commands.
@MainActor private final class BannerBoard: Acting {
    enum Scenario: String, CaseIterable, Sendable { case complete, redirect, stop, replaceDuringBack }
    nonisolated static let request = "Go back, then go to Canva and make me a banner for my X profile"
    nonisolated static let edit = "Use the title North Star instead"
    static let apply = CGPoint(x: 900, y: 420)
    var target: pid_t?
    var moves = [Move]()
    var screen = "Player"
    var views = [String]()
    func preview(_ point: CGPoint?) {}
    func look() -> Shot {
        views.append(screen)
        var frame = shot
        let window = WindowKey(pid: 1, id: 14, bounds: shot.bounds)
        frame.windows = [window]
        var list = WindowControls(window: window, receivesKeys: true, title: screen)
        if screen == "Preview" { list.items = [.init(kind: "Button", name: "Apply", point: Self.apply)] }
        frame.controls = [list]
        return frame
    }
    func perform(_ move: Move) async throws -> String {
        moves.append(move)
        switch (screen, move) {
        case ("Player", .key("back")): screen = "Library"
        case ("Library", .openApp("Canva")): screen = "Blank banner"
        case ("Library", .key("escape")): screen = "Dismissed"
        case ("Blank banner", .type("Bright Horizon")), ("Blank banner", .type("North Star")): screen = "Preview"
        case ("Preview", .click(Self.apply, right: false, count: 1)): screen = "Applied"
        default: Testing.Issue.record("Unexpected \(move) at \(screen)"); throw Agent.Issue("Wrong step")
        }
        return "sent"
    }
}

private actor BannerWriter: Brain {
    let scenario: BannerBoard.Scenario
    var pending = false, staleReturned = false
    var prompts = [String]()
    init(_ scenario: BannerBoard.Scenario) { self.scenario = scenario }
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        guard shot.controls.first?.title == "Blank banner" else {
            try await Task.sleep(for: .seconds(3))
            return [Step(.key("loser"))]
        }
        let prompt = Briefing.request(turn, shot: shot, .pixels)
        prompts.append(prompt)
        if scenario == .redirect || scenario == .stop, prompts.count == 1 {
            pending = true
            do { try await Task.sleep(for: .seconds(5)) } catch { staleReturned = true }
            return [Step(.type("stale")), Step(.done("stale"))]
        }
        if scenario == .redirect {
            #expect(prompt.split(separator: "\n").first?.contains("North Star") == true)
            #expect(prompt.contains("make me a banner") && prompt.contains("open_app Canva"))
        }
        #expect(turn.done.count == 2 && !turn.navigationCheck)
        return [Step(.type(scenario == .redirect ? "North Star" : "Bright Horizon"))]
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: DecisionModel.allCases, BannerBoard.Scenario.allCases)
    fileprivate func compoundTaskWithLateReplies(model: DecisionModel, scenario: BannerBoard.Scenario) async throws {
        let board = BannerBoard(), writer = BannerWriter(scenario), log = Log()
        let checking = Mutex(false), staleReturned = Mutex(false)
        let pair = DecisionBrain(model, send: { data in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let text = try #require((body["state"] as? [Any])?.first as? String)
            let state = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let goal = try #require(state["userRequest"] as? String)
            let view = try #require(state["windowControlsInScreenshotPixels"] as? String)
            let steps = try #require(state["stepResults"] as? [String])
            if view.contains("Player") {
                #expect(steps.isEmpty && goal == BannerBoard.request)
                return Data(#"{"answers":{"action":{"choice":"back","confidence":1},"last":{"noul":1}}}"#.utf8)
            }
            if view.contains("Library") {
                #expect(steps.count == 1 && steps[0].contains("key back"))
                if goal == "press escape instead" {
                    #expect(state["followUp"] == nil)
                    return Data(#"{"answers":{"action":{"choice":"escape","confidence":1},"last":{"noul":1}}}"#.utf8)
                }
                #expect(goal == BannerBoard.request && state["followUp"] as? String == Turn.verifyNavigation)
                #expect(Turn.verifyNavigation.contains("only when the whole request is satisfied"))
                if scenario == .replaceDuringBack {
                    checking.withLock { $0 = true }
                    do { try await Task.sleep(for: .seconds(5)) } catch { staleReturned.withLock { $0 = true } }
                }
                return Data(#"{"answers":{"action":{"choice":"open_app","confidence":1},"app":{"choice":"app0"}}}"#.utf8)
            }
            if view.contains("Blank banner") {
                #expect(steps.count == 2 && goal == (state["earlierGoalContext"] == nil ? BannerBoard.request : BannerBoard.edit))
                return Data(#"{"answers":{"action":{"choice":"think","confidence":1},"next":{"choice":"screen","confidence":1}}}"#.utf8)
            }
            #expect(view.contains("Preview") && steps.count == 3)
            return Data(#"""
            {"answers":{"action":{"choice":"click","confidence":1},"source":{"choice":"c0","confidence":1},
            "control":{"choice":"c0","confidence":1},"last":{"noul":1}}}
            """#.utf8)
        }, fallback: writer, appNames: ["Canva"], tuning: Tuning("listfirst=0"))
        let run = DirectAgent(brain: pair, hands: board, eyes: { await board.look() }, calm: { _, _ in }, quiet: .milliseconds(5),
                              rounds: 7, status: { log.states.append($0) })
        defer { run.cancel() }
        run.ingest(said(BannerBoard.request))
        if scenario == .replaceDuringBack {
            await wait { checking.withLock { $0 } }
            run.ingest(said("press escape instead", at: 4))
        } else if scenario != .complete {
            await wait { await writer.pending }
            run.ingest(said(scenario == .stop ? "stop" : BannerBoard.edit, at: 4))
        }
        await wait { log.ended }
        #expect(!run.busy)
        if scenario == .replaceDuringBack {
            #expect(staleReturned.withLock { $0 } && board.moves == [.key("back"), .key("escape")])
            #expect(board.views == ["Player", "Library", "Library"] && log.states.last == .finished(""))
            return
        }
        if scenario != .complete { #expect(await writer.staleReturned) }
        let start: [Move] = [.key("back"), .openApp("Canva")]
        if scenario == .stop {
            #expect(log.states.last == .stopped && board.moves == start && board.screen == "Blank banner")
            return
        }
        let title = scenario == .redirect ? "North Star" : "Bright Horizon"
        #expect(board.moves == start + [.type(title), .click(BannerBoard.apply, right: false, count: 1)])
        #expect(log.states.last == .finished("") && board.screen == "Applied")
        #expect(board.views == ["Player", "Library", "Blank banner"] + (scenario == .redirect ? ["Blank banner"] : []) + ["Preview"])
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: ["back", "cmd+[", "forward", "cmd+]"], [true, false])
    func navigationInvalidatesTheRestOfAWriterStream(key: String, quick: Bool) async throws {
        let writer = ScriptedBrain([[Step(.key(key)), Step(.openApp("Early")), Step(.done("premature"))],
                                    [Step(.openApp("Next")), Step(.done("verified"))]])
        let log = Log(), hands = RecordingHands(), events = Mutex([String]())
        let run = DirectAgent(brain: writer, hands: hands, eyes: {
            events.withLock { $0.append("stream") }
            return shot
        }, calm: { _, step in events.withLock { $0.append("settled \(step)") } }, rounds: 2, status: { log.states.append($0) })
        run.quickHistory = quick
        run.recoveryEyes = {
            events.withLock { $0.append("fresh") }
            var destination = shot
            destination.controls = [WindowControls(title: "Destination")]
            return destination
        }
        run.submit("navigate then open the next app")
        await wait { log.ended }
        #expect(log.states.last == .finished("verified"))
        #expect(hands.moves == [.key(key), .openApp("Next")])
        // The page is given its own time to change, then the stream's newest frame shows it; off, the slower picture is taken as before.
        #expect(events.withLock { $0 } == (quick ? ["stream", "settled turn", "stream"] : ["stream", "settled step", "fresh"]))
        let turns = await writer.turns
        #expect(turns.count == 2)
        let followup = try #require(turns.last)
        #expect(followup.navigationCheck && followup.writerContinuation)
        #expect(followup.done.count == 1 && followup.text.contains(Turn.verifyNavigation))
    }

    @Test(arguments: DecisionModel.allCases)
    func fastVisibleDecisionSparesWriterAndHandoffStillWrites(model: DecisionModel) async throws {
        let writer = ScriptedBrain([[Step(.type("draft"))]])
        let count = Mutex(0)
        let pair = DecisionBrain(model, send: { [pick] _ in
            try await Task.sleep(for: .milliseconds(25))
            if count.withLock({ $0 += 1; return $0 }) == 1 { return pick }
            return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0,listfirst=0"))
        var frame = shot
        frame.controls = [WindowControls(items: [.init(kind: "Button", name: "", point: CGPoint(x: 220, y: 120))])]
        #expect(try await pair.next(request, shot: frame) == [Step(.key("escape"))])
        #expect(await writer.turns.isEmpty)
        let start = Marks.now
        #expect(try await pair.next(request, shot: frame) == [Step(.type("draft"))])
        #expect(Marks.now - start < 0.3)
        #expect(await writer.turns.count == 1)
    }

    @Test(arguments: ["focused", "recovery", "screenlead=0", "stalled"])
    func screenLeadDoesNotBlockEditingRecoveryOrFallback(mode: String) async throws {
        let writer = ScriptedBrain([[Step(.type("draft"))]])
        let pair = DecisionBrain(.gemini, send: { [pick] _ in
            try await Task.sleep(for: .seconds(2))
            return pick
        }, fallback: writer, appNames: [], tuning: Tuning("together=0,carry=0" + (mode == "screenlead=0" ? "," + mode : "")))
        var turn = request, frame = shot
        turn.recovering = mode == "recovery"
        frame.controls = [WindowControls(receivesKeys: true, items: [
            .init(kind: "Button", name: "", point: CGPoint(x: 150, y: 200)),
            .init(kind: "TextField", name: "", point: CGPoint(x: 200, y: 100), focused: mode == "focused")
        ])]
        let began = Marks.now
        #expect(try await pair.next(turn, shot: frame) == [Step(.type("draft"))])
        let elapsed = Marks.now - began
        if mode == "stalled" { #expect(elapsed >= 0.35 && elapsed < 1) }
        else { #expect(elapsed < 0.3) }
        #expect(await writer.turns.count == 1)
    }
}

extension AdaptivePickerTests {
    @MainActor @Test(arguments: [true, false])
    func checkClickBeforeLeavingTheCurrentView(address: Bool) async throws {
        let url = try #require(URL(string: "https://example.org"))
        let open: Move = address ? .openURL(url) : .openApp("Editor")
        let click = Move.click(CGPoint(x: 610, y: 150), right: false, count: 1)
        let writer = ScriptedBrain([[Step(click), Step(open), Step(.done("premature"))], [Step(.done("already there"))]])
        let log = Log(), hands = RecordingHands(), fresh = Mutex(0)
        let run = DirectAgent(brain: writer, hands: hands, eyes: { shot }, calm: { _, _ in }, rounds: 2, status: { log.states.append($0) })
        run.recoveryEyes = { fresh.withLock { $0 += 1 }; return shot }
        run.submit("go back and switch to the other view")
        await wait { log.ended }
        #expect(log.states.last == .finished("already there"))
        #expect(fresh.withLock { $0 } == 1 && hands.moves == [click])
        #expect(await writer.turns.last?.done.count == 1)
    }

    @Test func weakClickBoxOutsideAConfidentControlUsesTheControl() async throws {
        let left = CGRect(x: 440, y: 590, width: 260, height: 130)
        let right = CGRect(x: 1410, y: 590, width: 260, height: 130)
        let selected = CGPoint(x: right.midX, y: right.midY)
        var frame = shot
        frame.controls = [WindowControls(items: [
            .init(kind: "Button", name: "A", point: CGPoint(x: left.midX, y: left.midY), bounds: left),
            .init(kind: "Button", name: "B", point: selected, bounds: right)
        ])]
        let wrong = frame.point(240, 300), inside = frame.point(720, 300)
        for (x, box, control, expected) in [(0.25, 0.35, 1.0, selected), (0.25, 0.35, 0.4, wrong),
                                           (0.25, 0.95, 1.0, wrong), (0.75, 0.45, 1.0, inside)] {
            let pair = DecisionBrain(send: { _ in
                Data(#"""
                {"answers":{"action":{"choice":"click","confidence":0.9},"control":{"choice":"c1","confidence":\#(control)},
                "source":{"box":{"left":\#(x - 0.05),"top":0.45,"right":\#(x + 0.05),"bottom":0.55},"confidence":\#(box)}}}
                """#.utf8)
            }, fallback: nil, appNames: [])
            #expect(try await pair.quick(request, shot: frame)?.first?.move == .click(expected, right: false, count: 1))
        }
    }
}

import AppKit

/// Plans: asking the model, and choosing which answer still fits the words and the screen.
extension DirectAgent {
    /// A plan made for `heard` still stands if the user only kept talking. While they talk the last word may still change, so it is not compared.
    private func stands(_ thought: Thought) -> Bool {
        thought.doneCount == done.count && fits(thought)
    }

    func fits(_ thought: Thought) -> Bool {
        guard runner == thought.runner else { return false }
        let then = thought.heard.tokens, now = words.tokens
        // Asked after they finished: good only for exactly those words. Asked early: good while they have only kept talking.
        // Working while they talk, a pause was no end either: its first steps are still what they said (`whole` guards the rest).
        return thought.answer == answer && (thought.final && !during ? now == then : now.starts(with: then.dropLast()))
    }

    /// They have finished, and these are exactly the words the thought was asked about.
    func whole(_ thought: Thought) -> Bool { thought.final && settled && words.tokens == thought.heard.tokens }
    private func think(app: String, number: Int, carrying: Bool = false) -> Thought {
        let thought = Thought(runner: runner, heard: words, final: settled, doneCount: done.count, answer: answer, started: clock, number: number)
        var turn = Turn(request: words, speaking: !settled, answer: answer, earlier: [], done: done, app: app)
        turn.source = MemorySource(task: current, recent: memory.recent, shared: memory.shared, temporary: memory.temporary, steps: done, deeds: knowsDeeds, standing: standing)
        let now = work.clock.now(), started = current.started ?? current.updated
        turn.timing = "Now: \(SessionClock.timestamp(now)); task started: \(SessionClock.timestamp(started)); elapsed: \(max(0, Int(now.timeIntervalSince(started)))) seconds."
        turn.timing += String(format: " Monotonic reference: %.3f seconds.", work.clock.reference())
        turn.recovering = recovering
        turn.awaitsCarry = carrying
        turn.update = update; turn.navigationCheck = navigationCheck
        let writerCheck = nextLook == .writer && !decisionContinuation && !turn.newGoal
        var why = [settled ? "whole request" : "words so far"]
        if answer != nil { why.append("their answer") }
        if !done.isEmpty { why.append("after step \(done.count)") }
        if recovering { why.append("failed step") }
        if navigationCheck { why.append("navigation check") }
        if writerCheck { why.append("writer check") } else if writerContinuation { why.append("writer continues") }
        if decisionContinuation { why.append("decision follow-up") }
        if nextLook == .screen { why.append("screen forecast") }
        if fresh || restarted { why.append("restart") }
        if let news { why.append(news) }
        news = nil
        turn.writerContinuation = writerContinuation || writerCheck
        if turn.writerContinuation, !navigationCheck, !recovering { turn.since = words.beyond(plannedFor) }
        if turn.since != nil { why.append("more said") }
        turn.decisionContinuation = decisionContinuation
        turn.pickerFirstLook = nextLook == .screen
        nextLook = nil
        turn.liveTyping = thought.final
        turn.liveLabels = thought.final && screen != nil
        turn.annotations = screen?.inventory ?? ""
        if thought.final { turn.playing = playing?() ?? "" }
        turn.tools = catalog()
        turn.input = hands.heldState
        turn.recentPlaces = recentPlaces
        turn.lastClick = lastClick
        turn.preview = { [weak thought] point in
            guard let thought, thought.task?.isCancelled != true else { return }
            thought.preview = point
        }
        let forced = recovering || fresh || (navigationCheck && !quickHistory) || (freshChecks && writerCheck)
        let capture = forced ? recoveryEyes ?? eyes : eyes
        thought.note.record = LookRecord(n: number, atMs: Marks.ms(thought.started - (firstWord ?? stats?.began ?? thought.started)),
                                         why: why.joined(separator: ", "), talking: !settled, fresh: forced && recoveryEyes != nil)
        if thought.final { fresh = false; restarted = false }
        thought.task = Task { [weak self, brain, sizing, turn, trail] in
            do {
                try Task.checkCancellation()
                let began = Marks.now
                let shot = try await Marks.$current.withValue(thought.seen) { try await capture() }
                guard self?.runner == thought.runner else { return }
                let looked = Marks.now
                thought.source = shot
                thought.display = shot.bounds
                thought.windows = shot.windows
                thought.controls = shot.controls
                thought.shotMs = Marks.ms(looked - began)
                thought.note.record.shotMs = thought.shotMs
                thought.seen.measure(.capture, since: began, until: looked)
                try Task.checkCancellation()
                var context = turn
                trail.apply(to: &context, shot: shot)
                if let self, self.recallsPages, thought.final, let take = self.takesPage, let read = self.readsPage {
                    trail.glances.look(shot, step: thought.doneCount, take: take, read: read) { [weak self] in
                        self?.runner == thought.runner && self?.done.count == thought.doneCount
                    }
                    context.glances = trail.glances.pages
                }
                let turn = sizing.fit(context, shot: shot)
                thought.budget = turn.budget
                thought.estimatedInput = turn.estimatedInput
                try await Marks.$current.withValue(thought.thought) {
                    try await brain.stream(turn, shot: shot) { step in
                        await MainActor.run {
                            guard !Task.isCancelled, thought.task?.isCancelled != true else { return }
                            // Only this thought's accepted stream can paint. Coalesce drafts without making them actions.
                            thought.draft = step.isDraft ? step.move : nil
                            if step.isDraft { return }
                            if thought.steps.isEmpty {
                                let ready = Marks.now
                                thought.readyAt = ready
                                thought.firstMs = Marks.ms(ready - looked)
                                thought.note.record.firstMs = thought.firstMs
                                thought.thought.measure(.commandReady, since: looked, until: ready)
                            }
                            thought.preview = nil
                            thought.steps.append(step)
                            thought.note.record.commands = (thought.note.record.commands ?? []) + [step.kind]
                            thought.tick?.cancel()
                        }
                    }
                }
                thought.modelMs = Marks.ms(Marks.now - looked)
                thought.note.record.modelMs = thought.modelMs
            } catch { thought.failure = error }
            thought.finished = true
            thought.tick?.cancel()
        }
        return thought
    }

    func dropStale(in run: RunState) {
        // A question whose words or screen have moved on can never be used: stop it at once so it does not slow the ones that can.
        run.thoughts.removeAll { thought in
            // A kept plan that added nothing, or that another look overtook, goes quietly: its own step was used.
            if thought.parked, !stands(thought) || (thought.finished && thought.consumed == thought.steps.count) {
                thought.task?.cancel()
                return true
            }
            guard !stands(thought) else { return false }
            drop(thought, "stale, the words or the screen had moved on", in: run)
            return true
        }
    }

    /// Asks about the words as they are now, if that has not been asked yet. False when the run is out of looks.
    func askModel(in run: RunState) -> Bool {
        if onward {
            for thought in run.thoughts where !thought.parked && !fits(thought) { drop(thought, "the words changed", in: run) }
            run.thoughts.removeAll { !$0.parked && !fits($0) }
        }
        // Ask the model whenever the words, the answer or what has been done changed. While they talk, several questions overlap.
        let key = "\(words.tokens.joined(separator: " "))|\(settled)|\(done.count)|\(current.idleCount ?? 0)|\(answer ?? "")"
        // While they talk only one early question is in flight at a time: more than that queue up at the model service and slow every answer.
        if !held, !words.isEmpty, key != run.put, !run.thoughts.contains(where: { $0.parked && $0.consumed < $0.steps.count }),
           settled || (room(in: run) && clock - run.lastPut >= 0.3) {
            if let rounds, run.stats.looks >= rounds { end(.failed(Issue("Stopped after \(rounds) looks")), outcome: "gave up", in: run); return false }
            // Room for the finished request: the newest early guess goes, never the oldest, which is the closest to answering.
            if settled, run.thoughts.count >= 4 {
                let index = run.thoughts.lastIndex { !$0.final } ?? run.thoughts.count - 1
                run.thoughts.remove(at: index).task?.cancel(); run.stats.dropped += 1
            }
            run.stats.looks += 1; run.put = key; run.lastPut = clock
            run.thoughts.append(think(app: NSWorkspace.shared.frontmostApplication?.localizedName ?? "", number: run.stats.looks,
                                      carrying: run.thoughts.contains { $0.parked && !$0.finished }))
            let latest = run.thoughts[run.thoughts.count - 1]
            run.stats.questions.append((latest.seen, latest.thought, latest.task, latest.note))
            run.stats.trim()
        }
        return true
    }

    func readyPlan(ripe: Bool, in run: RunState) -> Int? {
        // The first plan with something to show is taken up, as soon as its first command is written. A plan kept from the look before
        // is heard first, though: a writer answering a newer picture no longer sees what the request pointed at, and has acted again
        // where that plan would have said done. A decision model's answer is still taken at once, and the wait is short.
        let earlier = run.thoughts.first { $0.parked && !$0.finished && $0.consumed == $0.steps.count }
        let now = clock
        return run.thoughts.firstIndex { thought in
            guard thought.consumed < thought.steps.count || thought.finished else { return false }
            guard !thought.final || ripe || (during && (!whole(thought) || (thought.consumed < thought.steps.count && thought.steps[thought.consumed].early)))
            else { return false }
            guard let earlier, !thought.parked, thought.number > earlier.number, thought.steps.first?.quick != true else { return true }
            let since = thought.heldAt ?? now
            thought.heldAt = since
            return now - since >= 1.5
        }
    }

    /// Nothing to carry out yet: shows what is being written, and asks again if the screen has turned into something else.
    func awaitPlan(ripe: Bool, in run: RunState) async throws {
        if let turning = turned, settled, !held, run.renewed != done.count, clock - run.lastAct < 3, clock - run.peeked >= 0.05,
           let source = run.thoughts.last(where: { !$0.parked && stands($0) })?.source {
            let steps = done.count
            run.peeked = clock
            if await turning(source) {
                if let calm { await calm(run.lastAct, .turn) }
                try Task.checkCancellation()
                guard done.count == steps else { return }
                for thought in run.thoughts where !thought.parked && thought.source != nil { drop(thought, "the screen turned into something else", in: run) }
                run.thoughts.removeAll { !$0.parked && $0.source != nil }
                run.renewed = steps; correct(); run.put = ""; news = "screen turned"
                return
            }
            try Task.checkCancellation()
        }
        let current = run.thoughts.first { $0.final == settled && (!$0.final || ripe) }
        pace(held || !settled ? nil : current, in: run)
        preview(held ? nil : current?.preview, in: run)
        try await idle(run.thoughts.count == 1 ? current : nil, for: ripe ? 0.008 : untilRipe())
    }

    /// Takes up a plan that is ready, unless the words, the screen or a failure have overtaken it.
    func takePlan(_ thought: Thought, ripe: Bool, in run: RunState) async throws -> Flow {
        if thought.parked, thought.consumed == thought.steps.count { thought.task?.cancel(); return .again }
        if let revision = thought.source?.layout, revision != layout() {
            vision?.resetView(); hands.releaseInputs(); run.put = ""
            drop(thought, "display layout changed", in: run); return .again
        }
        run.display = thought.display
        let complete = whole(thought)
        // Once they have finished and the whole request is already being answered, an early plan would only cancel that answer and cost a round trip.
        // A mere pause does not count: until the words have really stopped, an early plan's safe steps are worth more than waiting.
        if !whole(thought), settled, ripe, run.thoughts.contains(where: { whole($0) && stands($0) }) {
            drop(thought, "set aside, the finished request is already being answered", in: run)
            return .again
        }
        if let error = thought.failure {
            // Only a failure on the finished request ends it; an early guess that failed is simply remade.
            if complete, stands(thought), let overflow = error as? ContextOverflow, let budget = thought.budget,
               sizing.profile.rejected(overflow, attempted: budget.window, estimated: thought.estimatedInput), budget.memory.bytes > 768 {
                run.put = ""
                drop(thought, "context full, compacting before a fresh look", in: run)
                return .again
            }
            if complete, stands(thought), error is ContextOverflow {
                throw Issue("That request is too long", advice: "Make it shorter or pick another model.", fix: .models)
            }
            if complete, stands(thought) { try await reconnect(error, from: thought, in: run); return .again }
            drop(thought, "failed, asked again", in: run)
            return .again
        }
        guard stands(thought) else { drop(thought, "stale, the words or the screen had moved on", in: run); return .again }
        thought.note.record.fate = "used"
        trouble = nil
        if thought.steps.isEmpty {
            if complete, recovering { throw Issue("The model stopped answering", advice: "Try again.") }
            if complete, doubtful("", alone: true, from: thought, in: run) { try await check("", near: nil, from: thought, in: run); return .again }
            if complete { end(.finished(""), outcome: "finished", in: run); return .over }
            drop(thought, "nothing certain yet", in: run)
            return .again
        }
        if !thought.parked, let ready = thought.readyAt { run.stats.loop.measure(.dispatch, since: ready) }
        plannedFor = thought.heard
        run.plan = thought; run.acts = []; run.slow = false; run.turned = false; run.opening = false; run.actStart = 0
        return .again
    }

    func write(_ thought: Thought?, in run: RunState) {
        var draft = thought?.draft
        if case .done(let words, nil) = draft { draft = .done(words, near: run.lastTarget) }
        // Words that may be only a progress report are not shown until they are known to be the answer.
        if case .done(let words, _) = draft, let thought, holds(words, alone: thought.steps.isEmpty, from: thought, in: run) { draft = nil }
        if case .done = draft, run.worded, unchanged(in: run) { draft = nil }
        // The same answer again, written after a second look: it is up already and is not written over itself.
        if case .done(let words, _) = draft, let last = run.closing, last.shown, unchanged(in: run), last.reply.hasPrefix(words) { draft = nil }
        guard draft != run.shownDraft else { return }
        run.shownDraft = draft
        // Drawn over, so the answer has to be put up again at the end.
        if case .done = draft { run.closing?.shown = false }
        screen?.draft(draft, on: thought?.display ?? run.display, over: thought?.windows ?? [], from: thought?.source)
    }

    /// A sound with no words for it yet leaves a draft as it is: hidden, it would only come back when it was nothing.
    func pace(_ thought: Thought?, in run: RunState) { if held || !cutIn || run.shownDraft == nil { write(thought, in: run) } }

    func preview(_ point: CGPoint?, in run: RunState) {
        guard run.shown != point else { return }
        run.shown = point
        hands.preview(point)
    }

    func described(_ thought: Thought, in run: RunState) -> String {
        "look \(thought.number)\(thought.final ? "" : " (while talking)"), asked \(Marks.ms(thought.started - (firstWord ?? run.stats.began))) ms in"
    }

    private func drop(_ thought: Thought, _ why: String, in run: RunState) {
        run.stats.dropped += 1
        thought.task?.cancel()
        thought.note.record.fate = "dropped: " + why
        run.stats.lines.append("  – \(described(thought, in: run)), dropped after \(Marks.ms(clock - thought.started)) ms: \(why)")
    }

    func reconnect(_ error: any Error, from thought: Thought, in run: RunState) async throws {
        try Task.checkCancellation()
        guard whole(thought), fits(thought) else { return }
        guard Link.transient(error) else { throw error }
        for other in run.thoughts { other.task?.cancel() }
        run.thoughts.removeAll()
        write(nil, in: run); preview(nil, in: run); hands.rest()
        expireAnswer(); run.answered = false
        run.disconnects += 1
        // One quick drop is put right before it could be read. After a timeout they have waited long enough already.
        if run.disconnects > 1 || (error as? URLError)?.code == .timedOut { trouble = Link.trouble(error) }
        let delay = Link.backoff(run.disconnects), deadline = work.clock.now().addingTimeInterval(delay)
        current.state = .reconnecting
        if run.disconnects == 1 {
            receipt("FAILED: connection interrupted. Discarded the unfinished reply. Check prior receipts and partial effects; do not replay input or tools. Earlier approvals expired.")
        }
        fresh = true; run.put = ""
        report(.working("Reconnecting in \(Int(delay))s…"))
        while work.clock.now() < deadline && words == thought.heard && !held {
            try await work.suspend(until: deadline)
        }
        try Task.checkCancellation()
        current.state = .running
        report(.working("Checking…"))
    }

    // The whole request is asked about as soon as the words pause, but its plan is only believed once they have really stopped:
    // a shorter silence can still be the middle of a sentence. Letting go of the talk key is the end without waiting.
    func ripened() -> Bool {
        let waited = sure.map { clock - (wordsAt ?? 0) >= $0 || silent(for: $0) } ?? true
        return !cutIn && (waited || released != nil || fragments.allSatisfy(\.final))
    }

    // The usual check, or sooner when the words will have stood still long enough before it.
    func untilRipe() -> Double {
        guard beat.exact, let sure, let wordsAt else { return 0.008 }
        let left = sure - (clock - wordsAt)
        return left > 0 ? min(0.008, left) : 0.008
    }

    // Whether the words so far may be asked about. An answer that is slow in coming does not hold up the words said since.
    private func room(in run: RunState) -> Bool {
        guard during else { return asksAhead && !run.thoughts.contains { !$0.final } }
        return run.thoughts.count { !$0.parked && !whole($0) } < 3
    }
}

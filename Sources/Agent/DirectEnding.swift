import AppKit

/// Whether a request is really finished, and what is said when it ends.
extension DirectAgent {
    /// Writes what they answered beside the question. The answer itself goes once it has been acted on, and the same thing was then asked again.
    func keepAnswer() {
        guard saysWhy, let answer, !answer.isEmpty, let line = done.lastIndex(where: { $0.contains(". asked the user “") }), !done[line].contains(Self.replied) else { return }
        let kept = Self.replied + "“\(answer.clipped(400))”. It covers only what was asked."
        done[line] += kept
        if current.steps.indices.contains(line) { current.steps[line] += kept }
    }

    private static let replied = " → they answered "
    /// How a job ends that it could not finish. Unlike a finished one it stays open, to be taken up again.
    static let stuck = "stuck"

    func expireAnswer() {
        guard let asked else { return }
        keepAnswer()
        if let end = fragments.last(where: { $0.start >= asked.at })?.end { speechThrough = max(speechThrough, end) }
        fragments.removeAll { $0.start >= asked.at }
        self.asked = nil; answer = nil
    }

    /// The model wrote `done` or `stuck`: ends the job, or looks once more when that may be too early.
    func finishJob(_ step: Step, reply: String, near point: CGPoint?, from thought: Thought, in run: RunState) async throws -> Flow {
        var reply = reply, point = point
        // While they are still talking a "done" is not believed.
        guard whole(thought), !held, fits(thought) else { try await close(thought, in: run); return .again }
        // Written before the click could be seen to do anything, and nothing came of it: one more look, once a job.
        if !run.doubted {
            let landed = await landed(in: run)
            try Task.checkCancellation()
            guard landed, !held, whole(thought), fits(thought) else { run.doubted = !landed; try await close(thought, in: run); return .again }
        }
        var stuck = step.stuck && saysWhy
        if stuck, reply.isEmpty {
            if run.urged { reply = "I got stuck and couldn’t finish this." } else {
                run.urged = true
                try await close(thought, in: run)
                guard !held, whole(thought) else { return .again }
                receipt("FAILED: stuck needs a few words: what is left and why. Or ask with confirm what you need to know", for: step)
                return .again
            }
        }
        if doubtful(reply, alone: thought.consumed == 1, from: thought, in: run) { try await check(reply, near: point, stuck: stuck, from: thought, in: run); return .again }
        // Words about a click that seemed to do nothing, when something has come of it since, may no longer be true.
        if !reply.isEmpty, done.last?.hasSuffix(Self.unmoved) == true, let missed, await !missed() {
            try Task.checkCancellation()
            correct(); run.put = ""; news = "screen changed"
            try await close(thought, in: run); return .again
        }
        // The words checked are the answer when the second reply adds none of its own.
        let same = run.closing.map { $0.actions == run.stats.actions && !$0.reply.isEmpty && ((run.worded && unchanged(in: run)) || reply.isEmpty || reply == $0.reply) } ?? false
        if same, let last = run.closing { reply = last.reply; point = last.near; stuck = stuck || run.closingStuck }
        let visible = same && unchanged(in: run) && run.closing?.shown == true
        if !run.acts.isEmpty { run.actStart = run.actStart == 0 ? clock : run.actStart }
        thought.task?.cancel(); run.plan = nil
        if !run.acts.isEmpty {
            run.stats.lines.append("L\(described(thought, in: run).dropFirst()) · screenshot \(thought.shotMs) ms\(thought.seen.detail) · first command \(thought.firstMs ?? 0) ms after the picture · whole reply \(thought.modelMs ?? Marks.ms(clock - thought.started) - thought.shotMs) ms\(thought.thought.detail) · actions \(Marks.ms(clock - run.actStart)) ms (\(run.acts.joined(separator: ", ")))")
        }
        end(.finished(reply), outcome: stuck ? Self.stuck : "finished", near: point, shown: visible, in: run)
        return .over
    }

    /// Nothing was done or said since a `done` was checked: new words take what it showed off the screen.
    func unchanged(in run: RunState) -> Bool { run.closing.map { $0.actions == run.stats.actions && run.closingWords == wordsAt } ?? false }

    /// Perhaps words about an earlier job, with nothing but looking things up done yet: an apology for stopping is not going on with it.
    private func aboutEarlier(_ reply: String, in run: RunState) -> Bool {
        guard !reply.isEmpty, run.stats.actions == 0, !run.stats.steps.contains(where: { $0.kind == "resume" }),
              let job = memory.earlier("", than: current.id), !job.steps.isEmpty else { return false }
        // One or two steps leave little undone, and an answer before this one was asked about already. Looking the job up says it is meant.
        return !answersStand || run.recalled || job.deeds.count > 2
    }

    /// The job that ended with words, such as what it could not do, just before they spoke again. Asked only when next to nothing was done since:
    /// after more than that the job was carried on by hand, and taking it up again would do it twice.
    private func leftOff(in run: RunState) -> MemoryTask? {
        guard (1...2).contains(run.stats.actions), let start = current.started, let job = memory.earlier("", than: current.id),
              !job.reply.isEmpty, !job.steps.isEmpty, start.timeIntervalSince(job.updated) < 60 else { return nil }
        return job
    }

    /// Whether a `done` may be only a progress report. A first reply that acts and finishes, and an answer with no job before it, end at once.
    /// Further into a job, words after an action were written before its result could be seen: “I couldn’t open it” has to look first.
    /// After reading or taking notes every `done` is checked: a decision model is shown neither and cannot know what is left.
    func doubtful(_ reply: String, alone: Bool, from thought: Thought, in run: RunState) -> Bool {
        guard seesThrough, run.closing?.actions != run.stats.actions else { return false }
        let gathered = update != nil || !current.notes.isEmpty || run.stats.steps.contains { $0.kind == "read" || $0.kind == "resume" }
        if gathered || !owed.isEmpty || wordless(reply) { return true }
        return (!reply.isEmpty && (alone ? !done.isEmpty : thought.doneCount > 0)) || (alone && (aboutEarlier(reply, in: run) || leftOff(in: run) != nil))
    }

    /// Ending without a word after a step that failed, or with nothing done at all: to them it just stopped.
    private func wordless(_ reply: String) -> Bool { saysWhy && reply.isEmpty && (recovering || done.isEmpty) }

    /// Words written before anything was done since the user last spoke answer what they said, so they are shown at once.
    private func answers(_ reply: String, alone: Bool, in run: RunState) -> Bool { aboutEarlier(reply, in: run) || replies(reply) || readOut(reply, alone: alone, in: run) }

    /// A step that failed since they spoke did nothing, and writing on the screen only told them something.
    private func replies(_ reply: String) -> Bool {
        guard !reply.isEmpty, let update else { return false }
        return update.boundary == done.count || (keepsWork && update.answered == nil && !update.acted)
    }

    /// So do words in a reply of their own right after a reading: they say what was read. They are still checked, behind the answer.
    private func readOut(_ reply: String, alone: Bool, in run: RunState) -> Bool { answersStand && alone && !reply.isEmpty && !recovering && run.stats.steps.last?.kind == "read" }

    /// Any other words after work are held back while they are checked.
    func holds(_ reply: String, alone: Bool, from thought: Thought, in run: RunState) -> Bool {
        doubtful(reply, alone: alone, from: thought, in: run) && !answers(reply, alone: alone, in: run)
    }

    /// Asks once whether the whole job is finished.
    func check(_ reply: String, near point: CGPoint?, stuck: Bool = false, from thought: Thought, in run: RunState) async throws {
        // Words right after theirs answer what they said. Written as stuck, to keep the job open, they are no reason to end it.
        let replied = keepsWork && replies(reply), stuck = stuck && !replied
        let alone = thought.consumed == 1, read = !stuck && readOut(reply, alone: alone, in: run)
        let earlier = aboutEarlier(reply, in: run), told = answers(reply, alone: alone && !stuck, in: run), idle = wordless(reply) && done.isEmpty
        if replied { update?.answered = reply }
        if told { run.shownDraft = nil; screen?.answer(reply, on: run.display, near: point ?? run.lastTarget, asking: false) }
        try await close(thought, in: run)
        guard !held, whole(thought) else { return }
        run.closing = (reply, point, run.stats.actions, told); run.closingStuck = stuck; run.closingWords = wordsAt; run.worded = (earlier || read) && answersStand
        if earlier {
            receipt("You wrote done and the user was shown “\(reply.clipped(800))”. Is an earlier request of theirs still unfinished, and are these words about it, "
                    + "such as asking why it stopped? Then an explanation is not enough: write resume with its number now. Otherwise write bare done.")
        } else if idle {
            receipt("You wrote done, but nothing was done or said since they spoke: to them you just stopped. If they called it off or need nothing, write bare done. "
                    + "Otherwise do it now, or if you are unsure what they want, ask with confirm in one short sentence, or write stuck and say what stops you.")
        } else if stuck {
            receipt("You wrote stuck with “\(reply.clipped(800))”, which the user has \(told ? "" : "not ")been shown. Look at the new picture and the step results first: if there is another way to do what is left, "
                    + "write its next command now. If something only they know or decide would settle it, ask with confirm. Otherwise write stuck again and say what is left and why. "
                    + "Write done only if all of it is handled after all.")
        } else if !owed.isEmpty {
            receipt("You wrote done" + (reply.isEmpty ? "" : " with “\(reply.clipped(800))”, which the user has \(told ? "" : "not ")been shown") + ". But before they spoke again you had planned to \(Self.outline(owed)), "
                    + "and that was never begun. If it is still wanted, do it now from the new picture. If their words called it off, or it is there already, write done: with the answer if they asked for one, else bare.")
            owed = []
        } else if update == nil, let job = leftOff(in: run) {
            receipt("You wrote done" + (reply.isEmpty ? "" : " with “\(reply.clipped(800))”, which the user has not been shown") + ". They said this right after #\(job.id) ended with “\(job.reply.clipped(400))”. "
                    + "If that job is still unfinished and these words are about it, write resume with its number now. If a part of this request is missing, write its next command. "
                    + "Otherwise write done: with the answer if they asked for one, else bare.")
        } else {
            receipt("You wrote done" + (reply.isEmpty ? "" : " with “\(reply.clipped(800))”, which the user has \(told ? "" : "not ")been shown") + ". done ends the whole job. Go through the step results: "
                    + "has every part and every single item of the request been handled, also those now out of view\(update == nil ? "" : ", and the earlier goal if it still stands")? If one is missing, write its next command now, "
                    + "without apology or explanation. " + (saysWhy ? "If you cannot, or are unsure how, never just stop: ask with confirm what you need, or write stuck and say what is left and why. Only if none is missing"
                        : "Only if none is, or nothing more can be done,") + " write done: with the answer if they asked for one, else bare."
                    + (keepsWork ? " An answer claims only what the step results show: how many of how many, and what was skipped or could not be confirmed." : ""))
        }
        writerContinuation = true
    }
}

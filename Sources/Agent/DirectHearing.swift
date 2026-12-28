import AppKit

/// Words as they are spoken: what belongs to the request, and when it is finished.
extension DirectAgent {
    /// The request is taken as finished. On silence alone that is provisional: a question goes to the model, and its answer waits for the lull.
    func conclude(by reason: String, provisional early: Bool = false) {
        if !settled { settledAt = clock; endedBy = reason; endpointMs = lastWord.map { Marks.ms(clock - $0) } }
        settled = true; provisional = early
        work.wake()
        if job != nil, words != current.request, !early { checkpoint() }
    }

    private func reopen() {
        if provisional { withdrawn += 1 }
        settled = false; provisional = false; settledAt = nil
    }

    // The action still waits for the usual lull even if the final question starts earlier.
    private func hushed() -> Bool {
        guard let pause, let hearing, !words.isEmpty || asked != nil, let firstWord, let wordsAt else { return false }
        let now = clock
        guard let sound = hearing.sound(now: now) else { return false }
        guard sound.end >= firstWord, now - sound.at >= pause else { return false }
        // The recogniser reports a word some time after it was said: until it has reported since the voice stopped, the last words may
        // still be on their way, and a question without them is thrown away. The lull still ends the request if nothing more comes.
        if waitsForWords { return (reportedAt ?? wordsAt) > sound.at }
        return now - wordsAt >= steady
    }

    /// The microphone has been silent this long since the voice stopped, and the recogniser has reported since then: the words it has are
    /// the words that were said. The wait is the same as the one counted from the last change in the words; only where it starts differs.
    func silent(for time: Double) -> Bool {
        // A request's first report starts it afresh, so that report's time is the time of its words.
        guard countsFromVoice, pause != nil, let hearing, let firstWord, let caught = reportedAt ?? wordsAt else { return false }
        let now = clock
        guard let sound = hearing.sound(now: now), sound.end >= firstWord else { return false }
        return now - sound.at >= time && caught > sound.at
    }

    /// They can be heard talking right now. Sound that outlasts the words by long is the room, not a voice.
    private var sounding: Bool {
        guard pause != nil, let hearing, let wordsAt else { return false }
        let now = clock
        guard let sound = hearing.sound(now: now) else { return false }
        return now - sound.at < 0.15 && now - wordsAt < 1.5
    }

    /// Sound at the microphone since the request was taken as finished, with no words for it yet: they may be carrying on, or cutting in.
    /// Nothing new is believed or begun until the words catch up or it goes quiet again. Sound that goes on with no words is the room, and is let go.
    var cutIn: Bool {
        guard let pause, let hearing, let settledAt, let later = hearing.heard(after: settledAt) else { return false }
        let now = clock
        guard now - later.first < 1.5 else { return false }
        // One loud moment is enough to wait: by the time there is more of it, the first step could already have run.
        if now - later.last < max(pause, 0.25) { return true }
        // The recogniser can call the words final in the middle of a sentence. Sound as long as a word that it has not reported on since is
        // the rest of it, still on its way.
        return keepsWork && waitsForWords && later.seconds >= 0.15 && (reportedAt ?? 0) < later.last
    }

    /// The optional talk key. Letting go ends the request there and then; when it is never pressed, listening works as it always does.
    package func talk(_ down: Bool) {
        guard active else { return }
        guard !down else { released = nil; return }
        released = clock
        guard !words.isEmpty, !held, !settled else { return }
        settle?.cancel(); settle = nil
        conclude(by: "the talk key was let go")
    }

    func sealSpeech() {
        speechThrough = max(speechThrough, fragments.map(\.end).max() ?? -.infinity)
        fragments.removeAll()
        instructions = words
    }

    func updated(_ text: String) -> String {
        if text.isEmpty { return instructions }
        guard !instructions.isEmpty else { return text }
        let continuing = update?.previous == instructions
        let boundary = continuing ? update?.boundary ?? done.count : done.count
        let answered = continuing && update?.latest.tokens == text.tokens ? update?.answered : nil
        update = Turn.Update(previous: instructions, latest: text, boundary: boundary, stands: seesThrough, answered: answered, acted: continuing && update?.acted == true)
        // A late final or an extension of the same utterance is not a second interruption.
        if !continuing {
            if navigationCheck { writerContinuation = false; navigationCheck = false }
            decisionContinuation = false; nextLook = nil
        }
        return instructions + "\nUser update: " + text
    }

    /// Words as they are spoken. A job starts on the first words and keeps reading `words` as they grow.
    package func ingest(_ revision: Revision, source: Source = .voice) {
        guard active else { return }
        let revision = keepsWork ? answerPart(of: revision) : revision
        let input = revision.transcript.map { [$0] } ?? revision.words, language = revision.language
        guard revision.range.lowerBound >= speechThrough else { return }
        tongue = language
        if let cut, revision.range.lowerBound < cut, Interruption(Self.text(input), in: language) == nil { return }
        reportedAt = clock
        let gap = revision.range.lowerBound - (fragments.last?.end ?? -.infinity)
        // With nothing running, speech after a pause is a new request. While work is running, more speech adds to the same request.
        if job == nil, fragments.isEmpty || (gap > 0.5 && fragments.allSatisfy(\.final)) || (gap >= 0 && settled) {
            // The first transcript can arrive after key-up, but later speech must not inherit that release.
            let pending = released.flatMap { revision.range.lowerBound <= $0 ? $0 : nil }
            reset(); self.source = source; released = pending
        }
        if let asked, revision.range.lowerBound < asked.at, Interruption(Self.text(input), in: language) == nil { return }
        // Said after the request was over and work on it had begun: it may change what is under way, which stops for it.
        // Going straight on with an answer nothing has been done about yet is still that answer.
        let answering = keepsWork && asked != nil && done.last?.contains(". asked the user “") == true
        let anew = busy && settled && !held && !questioning && gap >= 0 && (gap > 0.5 || (asked != nil && !answering))
        if anew {
            sealSpeech()
            expireAnswer()
        }
        var parts = fragments.filter { $0.end <= revision.range.lowerBound || $0.start >= revision.range.upperBound }
        parts += input
        parts.sort { $0.start < $1.start }
        fragments = parts
        // The last stretch of speech on its own: a lone "stop" there halts work instead of joining the request.
        var tail = [Fragment]()
        for part in parts.reversed() {
            if let next = tail.first, next.start - part.end > 0.5 { break }
            tail.insert(part, at: 0)
        }
        let signal = Interruption(Self.text(tail), in: language) != nil
        if signal { cut = max(cut ?? -.infinity, tail.first?.start ?? revision.range.lowerBound) } else if held { cut = nil }
        let spoken = signal ? Array(parts.dropLast(tail.count)) : parts
        let mark = asked?.at ?? .infinity
        let replying = questioning || (asked != nil && (gap < 0 || (answering && !anew)) && revision.range.lowerBound >= mark)
        let text = replying ? Self.text(spoken.filter { $0.start >= mark }) : Self.text(spoken)
        let request = replying ? words : updated(text)
        let interrupted = held
        held = signal
        if signal, !interrupted, busy {
            invalidateRun()
            screen?.resetReply()
        }
        if !signal, replying ? text.tokens != (answer ?? "").tokens : request.tokens != words.tokens {
            screen?.resetReply()
            let grown = !replying && request.tokens.starts(with: words.tokens.dropLast())
            // Carrying on after a pause takes nothing back: what is under way for the words before it goes on.
            let goes = during && asked == nil && current.state == .running && work.checks[current.id] == nil
            let keeps = goes && (onward || (grown && !anew))
            let superseded = busy && (interrupted || (settled && !keeps) || (!replying && !grown && !(goes && onward)))
            if busy, !replying, anew || !grown { news = grown ? "spoke again" : "words changed" }
            if replying { answer = text } else { words = request }
            reopen()
            wordsAt = clock
            if firstWord == nil { firstWord = spoken.first?.start ?? clock }
            lastWord = spoken.map(\.end).max() ?? lastWord
            if superseded { steer(keepingAnswer: replying) }
            if !text.isEmpty { report(.heard(text)) }
            anticipate?()
        }
        if interrupted, !signal, job?.isCancelled == true { steer(keepingAnswer: replying) }
        let final = parts.allSatisfy(\.final)
        if final, finalHeard == nil || !settled { finalHeard = clock }
        settle?.cancel(); settle = nil
        // A final transcript is put to the model at once: its answer takes longer than any pause, and it is dropped if they talk on.
        if final, !signal { conclude(by: "the recogniser called it final") }
        else if released != nil, !signal { conclude(by: "the talk key was let go") }
        else {
            // A lone "stop" waits a moment to be sure nothing follows it. Words that stop changing are treated as finished without
            // waiting for the recogniser to say so: the model's answer takes longer than the lull, and it is dropped if they talk on.
            let listens = pause != nil && hearing != nil && !signal
            settle = Task { [weak self, quiet, lull, beat] in
                let until = ContinuousClock.now + (final ? quiet : lull)
                // Real silence at the microphone ends the request sooner than waiting for the words to stop changing.
                // And while they can be heard talking the lull does not end it either: the recogniser can go that long between two updates.
                while listens {
                    guard !Task.isCancelled, let self else { return }
                    if ContinuousClock.now >= until, !self.sounding { break }
                    if !self.settled, self.hushed() { self.conclude(by: "silence at the microphone", provisional: true) }
                    try? await beat(beat.exact ? 0.006 : 0.012)
                }
                if !listens { try? await Task.sleep(for: final ? quiet : lull) }
                guard !Task.isCancelled, let self else { return }
                finish(signal: signal ? Interruption(Self.text(tail), in: language) : nil)
            }
        }
        if job == nil, !ran, !words.isEmpty, !signal { begin() }
    }

    /// An answer the recogniser wrote onto the end of the request, in one phrase that began before the question: only what was said since counts.
    private func answerPart(of revision: Revision) -> Revision {
        guard let asked, revision.range.lowerBound < asked.at, revision.range.upperBound > asked.at else { return revision }
        let said = revision.words.filter { $0.start >= asked.at }
        guard let first = said.first, said.count < revision.words.count else { return revision }
        let text = Self.text(said).drop { !$0.isLetter && !$0.isNumber }
        guard !text.isEmpty else { return revision }
        let whole = Fragment(start: first.start, end: max(first.start, revision.range.upperBound), text: String(text), final: said.allSatisfy(\.final))
        return Revision(range: whole.start..<whole.end, words: said, transcript: whole, language: revision.language)
    }

    private func finish(signal: Interruption?) {
        settle = nil
        if let signal {
            sealSpeech()
            screen?.clear()
            halt(outcome: "stopped by the user")
            reset()
            report(signal == .wait ? .listening : .stopped)
            return
        }
        conclude(by: "the words stopped changing")
    }

    /// Simulated speech for checks: one stretch of words with its audio times.
    package func hear(_ text: String, from start: Double, to end: Double, final: Bool) {
        let whole = Fragment(start: start, end: end, text: text, final: final)
        ingest(Revision(range: start..<end, words: [whole], transcript: whole), source: .simulated)
    }
}

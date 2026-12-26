import Foundation

// Text for the app and draft text for the overlay travel separately.
struct CommandReader {
    private let frame: Shot
    private let sent: Double
    private let each: @Sendable (Step) async -> Void
    private let preview: CursorPreview?
    private let liveTyping: Bool, credit: Bool, liveLabels: Bool
    private var typing = false
    private var text = "", pending = "", count = 0, previewed = false
    /// The words of a `done` line, held until the reply ends so an answer that runs over several lines is kept whole.
    private var ending: String?
    private var answerPoint: CGPoint?, endsStuck = false
    private var blank = 0
    /// A model can drift into blank space and never end its reply; this much of it in a row and the reply is over.
    static let void = 600
    var adrift: Bool { blank >= Self.void }
    init(frame: Shot, sent: Double, preview: CursorPreview? = nil, liveTyping: Bool = false, credit: Bool = false, liveLabels: Bool = false,
         each: @escaping @Sendable (Step) async -> Void) {
        self.frame = frame; self.sent = sent; self.preview = preview; self.each = each
        self.liveTyping = liveTyping; self.credit = credit; self.liveLabels = liveLabels
    }

    // An older-style JSON reply is read whole at the end instead.
    private var json: Bool { text.drop(while: \.isWhitespace).hasPrefix("{") }
    private mutating func emit(_ step: Step) async {
        if count == 0 {
            Marks.attempt?.mark(\.stepMs)
            if !Marks.buffered { Marks.attempt?.update { $0.won = true } }
            Marks.note("first command", since: sent)
        }
        count += 1
        if credit, count == 1, !step.scheduledWait, case .wait(let seconds) = step.move {
            let covered = min(seconds, max(0, Marks.now - sent))
            Marks.remark("wait covered by request/reply \(Marks.ms(covered)) ms")
            var wait = Step(.wait(seconds - covered), note: step.note)
            if covered < seconds { wait.waitUntil = sent + seconds; wait.asked = seconds }
            await each(wait)
        } else { await each(step) }
    }
    private mutating func flushText() async {
        guard let body = typing ? pending[...] : Reply.typingBody(pending), !body.isEmpty else { return }
        // Keep a possible combining character, unfinished escape and trailing spaces until the next delta.
        var prefix = body.dropLast()
        while let last = prefix.last, last.isWhitespace || last == "\\" { prefix = prefix.dropLast() }
        guard !prefix.isEmpty else { return }
        pending = String(body[prefix.endIndex...])
        let part = Step.typed(prefix, more: true)
        if typing { await each(part) }
        else { typing = true; await emit(part) }
    }
    private mutating func hand(_ line: String) async {
        if typing {
            var tail = line[...]
            while tail.last?.isWhitespace == true { tail = tail.dropLast() }
            typing = false
            await each(Step.typed(tail))
            return
        }
        // A command right after a bare done: the job was not over.
        if ending?.isEmpty == true, let step = Reply.slip(line, shot: frame) { ending = nil; endsStuck = false; await emit(step); return }
        if let said = ending {
            // A stray closing tag after the answer is a slip of the model's, not words for the user.
            let more = line.trimmingCharacters(in: .whitespaces)
            if more.hasPrefix("</") && more.hasSuffix(">") { return }
            if !said.isEmpty || !more.isEmpty { ending = said.isEmpty ? line : said + "\n" + line }
            return
        }
        guard let step = Reply.line(line, shot: frame) else { return }
        if case .done(let words, let point) = step.move { ending = words; answerPoint = point; endsStuck = step.stuck; return }
        await emit(step)
    }
    mutating func add(_ delta: String) async {
        guard !delta.isEmpty else { return }
        if text.isEmpty {
            Marks.attempt?.mark(\.textMs)
            Marks.note("first word", since: sent)
        }
        text += delta; pending += delta
        let idle = delta.reversed().prefix(while: Reply.filler).count
        blank = idle == delta.count ? blank + idle : idle
        guard !json else { return }
        while let end = pending.firstIndex(where: { $0 == "\n" || $0 == "\r\n" }) {
            let ready = String(pending[..<end])
            pending = String(pending[pending.index(after: end)...])
            await hand(ready)
            if previewed { await preview?(nil); previewed = false }
        }
        guard !Task.isCancelled else { return }
        if liveLabels, !typing {
            let move: Move?
            if let ending {
                let words = pending.isEmpty || pending.hasPrefix("</") ? ending : (ending.isEmpty ? pending : ending + "\n" + pending)
                move = endsStuck || words.isEmpty || Reply.slip(words, shot: frame) != nil ? nil : .done(words, near: answerPoint)
            } else { move = Reply.draft(pending, shot: frame) }
            if let move {
                var step = Step(move)
                step.isDraft = true
                await each(step)
            }
        }
        guard ending == nil else { return }
        if liveTyping { await flushText() }
        if let preview, !typing, !previewed, let point = Reply.preview(pending, shot: frame) {
            previewed = true
            await preview(point)
        }
    }
    /// Ends a reply that drifted off. What it had done stands and the line it broke off in is dropped. False when it had done nothing: ask again.
    mutating func stop() async throws -> Bool {
        guard count > 0 || ending != nil else { return false }
        if !typing { pending = "" }
        try await finish()
        return true
    }
    mutating func finish() async throws {
        if json { for step in try Reply.steps(text, shot: frame) { await emit(step) } }
        else { await hand(pending) }
        if previewed { await preview?(nil) }
        Marks.note("whole reply", since: sent)
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // No command anywhere in it: the model answered in its own words, and that is the answer.
        if count == 0, ending == nil, !json, !said.isEmpty, !said.lowercased().hasPrefix("nothing") { ending = said }
        if let ending {
            var last = Step(.done(ending.trimmingCharacters(in: .newlines), near: answerPoint))
            last.stuck = endsStuck
            await emit(last)
        }
    }
}

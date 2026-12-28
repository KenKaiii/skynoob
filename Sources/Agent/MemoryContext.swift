import Foundation

extension String {
    func clipped(_ bytes: Int) -> String {
        guard utf8.count > bytes else { return self }
        guard bytes >= 3 else { return "" }
        var prefix = utf8.prefix(bytes - 3)
        while String(validating: prefix, as: UTF8.self) == nil, !prefix.isEmpty { prefix = prefix.dropLast() }
        return String(decoding: prefix, as: UTF8.self) + "…"
    }
}

// A projection, never a rewrite of the archive. Rebuilding it on every look also covers switches to a smaller model.
struct MemoryContext: Sendable {
    let bytes: Int
    var pageSize: Int { min(6_000, bytes / 3) }
    /// Looking back at a long job a small page at a time costs a whole reply for each.
    var historySize: Int { min(16_000, bytes / 3) }

    func apply(to turn: inout Turn, task: MemoryTask, recent: [MemoryTask], shared: [String], temporary: Bool, deeds: Bool = true, standing: String = "") {
        var header = "Current task #\(task.id)" + (temporary ? " (temporary session)" : "")
        if let pending = task.pending { header += "\nNo receipt; may already have run: " + pending.clipped(min(120, bytes / 10)) }
        if !standing.isEmpty { header += "\nThe user's custom instructions, for every request unless this one says otherwise:\n" + standing.clipped(min(2_500, bytes / 5)) }
        if !shared.isEmpty {
            let facts = shared.joined(separator: "\n")
            header += "\nShared preferences:\n" + facts.clipped(min(1_600, bytes / 5))
        }
        let room = bytes - header.utf8.count - 260
        let history = recent.filter { $0.id != task.id }
        let reserve = history.isEmpty ? 0 : min(room / 4, 6_000)
        let full = turn.done.reduce(0) { $0 + $1.utf8.count + 1 }
        if full > room - reserve {
            turn.done = compact(turn.done, notes: task.notes, limit: room - reserve)
            header += "\nSteps compacted; recall #\(task.id) for original results."
        }
        let left = room - turn.done.reduce(0) { $0 + $1.utf8.count + 1 }
        turn.earlier = earlier(history, limit: left, record: deeds ? min(24_000, left / 3) : 0)
        if history.count > turn.earlier.count || history.count >= 31 { header += "\nOlder tasks searchable with recall." }
        turn.memory = header
    }

    private func compact(_ steps: [String], notes: [Int], limit: Int) -> [String] {
        guard let last = steps.indices.last else { return [] }
        var kept = [Int: String](), room = limit
        func keep(_ index: Int, upTo bytes: Int) {
            guard kept[index] == nil, room > 40, steps.indices.contains(index) else { return }
            let line = steps[index].clipped(min(room - 1, bytes))
            kept[index] = line
            room -= line.utf8.count + 1
        }
        keep(last, upTo: max(80, limit / 2))
        if let note = notes.last { keep(note, upTo: max(80, limit / 6)) }
        if let action = steps.indices.last(where: { steps[$0].contains(" → ATTEMPTED:") || steps[$0].contains("do not replay") }) {
            keep(action, upTo: max(80, limit / 5))
        }
        if let finding = steps.indices.last(where: { !steps[$0].contains(". wait ") && !steps[$0].contains("idle checks") }) {
            keep(finding, upTo: max(80, limit / 4))
        }
        for index in notes.reversed() { keep(index, upTo: max(100, limit / 6)) }
        for index in steps.indices.reversed() where steps[index].contains("FAILED:") { keep(index, upTo: 220) }
        keep(0, upTo: 180)
        for index in steps.indices.reversed() { keep(index, upTo: last - index < 3 ? limit / 4 : 160) }
        // A short last receipt leaves room for the reading immediately before it.
        for index in kept.keys.sorted(by: >) where room > 3 {
            guard let previous = kept[index], previous.utf8.count < steps[index].utf8.count else { continue }
            let expanded = steps[index].clipped(previous.utf8.count + room)
            room -= expanded.utf8.count - previous.utf8.count
            kept[index] = expanded
        }
        return kept.keys.sorted().compactMap { kept[$0] }
    }

    /// `record` is the room for everything the last few longer jobs did. Shown only its last steps, the model counts what it sees and calls it all.
    private func earlier(_ tasks: [MemoryTask], limit: Int, record: Int) -> [String] {
        var result = [String](), room = limit, record = record
        for (index, task) in tasks.enumerated() {
            guard room > 90 else { break }
            let cap = min(room - 1, index == 0 ? max(300, limit / 2) : index < 5 ? 1_600 : 360)
            // Only the model said it was finished, and it may have stopped short.
            let ending = task.outcome == "finished" ? "ended by you" : task.outcome
            var line = "#\(task.id) \(ending) · “\(task.request.clipped(max(60, cap / 4)))”"
            if let pending = task.pending { line += " · may have run without a receipt: " + pending.clipped(120) }
            if !task.reply.isEmpty { line += "\nAssistant: " + task.reply.clipped(max(80, cap * 2 / 3)) }
            if index < 6, task.steps.count > 5, record > 600 {
                line = line.clipped(cap)
                let entry = line + deeds(of: task, limit: min(record, room - line.utf8.count - 1))
                record -= entry.utf8.count - line.utf8.count
                result.append(entry)
                room -= entry.utf8.count + 1
                continue
            }
            let notes = task.notes.compactMap { task.steps.indices.contains($0) ? task.steps[$0].clipped(300) : nil }
            if !notes.isEmpty { line += "\n" + notes.suffix(3).joined(separator: " ").clipped(600) }
            if !task.steps.isEmpty, index < 6 || task.resumable {
                let actions = task.steps.indices.filter { !task.notes.contains($0) }
                let last = actions.suffix(4).map { task.steps[$0].clipped(240) }
                let first = actions.count > 4 ? [task.steps[actions[0]].clipped(180), "…"] : []
                if !last.isEmpty { line += " after: " + (first + last).joined(separator: " ") }
            }
            let entry = line.clipped(cap)
            result.append(entry)
            room -= entry.utf8.count + 1
        }
        return result.reversed()
    }

    private func deeds(of task: MemoryTask, limit: Int) -> String {
        let all = task.deeds
        var shown = [String](), room = limit - 160
        for line in all.reversed() {
            guard room > line.utf8.count else { break }
            shown.append(line)
            room -= line.utf8.count + 1
        }
        let missing = all.count - shown.count
        let head = missing == 0 ? "\nEverything it did:" : "\nWhat it did last; the first \(missing) steps are not here, so recall #\(task.id) before answering about all of it:"
        return ([head] + shown.reversed()).joined(separator: "\n")
    }
}

// Snapshot the words and archive together, but wait for the actual picture before fitting the prompt.
struct MemorySource: Sendable {
    let task: MemoryTask
    let recent: [MemoryTask]
    let shared: [String]
    let temporary: Bool
    let steps: [String]
    /// Off: an earlier job is shown by its first and last steps alone, as it was before.
    var deeds = true
    var standing = ""
}

extension Turn {
    // The picker refits from source, so clearing the writer's rendered text alone would bring the session back.
    var forDecision: Turn {
        // The archive has tool receipts instead of raw replies. A reading's first line describes the scroll, the rest is OCR.
        var steps = source?.steps ?? done
        if let task = source?.task, !task.steps.isEmpty { steps = task.steps }
        for index in source?.task.notes ?? [] where steps.indices.contains(index) { steps[index] = "\(index + 1). note saved" }
        for index in steps.indices {
            if let end = steps[index].firstIndex(where: \.isNewline) { steps[index] = String(steps[index][..<end]) + " …" }
        }
        var view = Turn(request: request, speaking: speaking, answer: answer, earlier: [], done: steps, app: app)
        view.input = input
        view.actionViews = actionViews
        view.update = update; view.navigationCheck = navigationCheck
        view.decisionContinuation = decisionContinuation
        view.recovering = recovering
        view.lastClick = lastClick
        view.playing = playing
        if let source { view.source = MemorySource(task: source.task, recent: [], shared: [], temporary: source.temporary, steps: steps, standing: source.standing) }
        return view
    }
}

package struct ContextPlan: Sendable {
    package let profile: ModelContext
    let instructions: Int
    let output: Int

    init(_ profile: ModelContext, instructions: Int = GPTBrain.instructions.utf8.count, output: Int = 0) {
        self.profile = profile
        self.instructions = instructions
        self.output = output
    }
    func fit(_ whole: Turn, shot: Shot) -> Turn {
        guard let source = whole.source else { return whole }
        var original = whole
        // A small model keeps the newest of what was played.
        if profile.window < 32_000, original.playing.count > 1_500 { original.playing = "…" + original.playing.suffix(1_500) }
        // The newest pages count most; a small model gets less of them.
        var room = profile.window < 32_000 ? 1_200 : 4_800
        original.glances = original.glances.reversed().prefix { room -= $0.utf8.count; return room >= 0 }.reversed()
        let budget = profile.budget(original, shot: shot, instructions: instructions, output: output)
        var turn = original
        turn.tools = original.tools.clipped(budget.tools)
        turn.done = source.steps
        budget.memory.apply(to: &turn, task: source.task, recent: source.recent, shared: source.shared, temporary: source.temporary, deeds: source.deeds, standing: source.standing)
        turn.budget = budget
        return turn
    }
}

import Foundation
import Synchronization

// Select before inference. A picker handoff is the only case that consults both models for a look.
package struct SingleRoute: Brain {
    private let writer: any Brain
    private let picker: DecisionBrain?
    package init(_ writer: any Brain, picker: DecisionBrain? = nil) {
        self.writer = writer
        self.picker = picker
    }
    package var contextPlan: ContextPlan? { writer.contextPlan }
    package func warm() async { await writer.warm() }
    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let steps = Mutex([Step]())
        try await stream(turn, shot: shot) { step in steps.withLock { $0.append(step) } }
        return steps.withLock { $0 }
    }

    enum Path: Equatable { case waitForWords, key(String), pick, write }

    static func path(_ turn: Turn, shot: Shot) -> Path {
        guard turn.answer == nil, !turn.recovering, turn.done.isEmpty, turn.earlier.isEmpty, turn.input.isEmpty,
              turn.annotations.isEmpty, turn.playing.isEmpty, turn.recentPlaces.isEmpty, turn.source?.task.pending == nil else { return .write }
        // Fitting can compact away receipts; the task ID alone is not past context.
        if let source = turn.source {
            guard source.steps.isEmpty, source.shared.isEmpty, !source.recent.contains(where: { $0.id != source.task.id }) else { return .write }
        } else if !turn.memory.isEmpty { return .write }
        var words = turn.request.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if words.last == "." { words.removeLast() }
        if words.hasPrefix("please ") { words.removeFirst(7) }
        if words.hasSuffix(" please") { words.removeLast(7) }
        if turn.speaking, ["click", "press", "scroll", "page", "please"].contains(words) || ScrollWords.parse(words) != nil {
            return .waitForWords
        }
        if words.hasPrefix("press ") {
            let key = String(words.dropFirst(6))
            switch key {
            case "tab": return turn.speaking ? .waitForWords : .key(key)
            case "left arrow", "right arrow", "up arrow", "down arrow": return turn.speaking ? .waitForWords : .key(String(key.dropLast(6)))
            default: return .write
            }
        }
        guard words.hasPrefix("click ") else { return .write }
        let target = words.dropFirst(6)
        var matched = false
        for window in shot.controls {
            for item in window.items where shot.bounds.contains(item.point) {
                let label = item.name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard !label.isEmpty, !label.contains("…") else { continue }
                let names = [label, label + " " + item.kind.lowercased()]
                guard names.contains(where: { name in
                    target == name || target == "the " + name || target == name + " once" || target == "the " + name + " once"
                }) else { continue }
                guard !matched, item.enabled, window.backgroundApp == nil else { return .write }
                matched = true
            }
        }
        guard matched else { return .write }
        return turn.speaking ? .waitForWords : .pick
    }

    package func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        try Task.checkCancellation()
        switch Self.path(turn, shot: shot) {
        case .waitForWords:
            Marks.current?.skippedModel.withLock { $0 = true }
            Marks.remark("waiting for final shortcut words")
            return
        case .key(let key):
            Marks.current?.skippedModel.withLock { $0 = true }
            Marks.remark("local navigation key")
            await each(Step(.key(key)))
            try Task.checkCancellation()
            await each(Step(.done("")))
            return
        case .pick: return try await pickFirst(turn, shot: shot, each: each)
        case .write: try await write(turn, shot: shot, each: each)
        }
    }

    func pickFirst(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        try Task.checkCancellation()
        if let picker, turn.answer == nil {
            let began = Marks.now
            let attempt = Marks.current?.begin(picker.route, at: began)
            let result = try await picker.select(turn, shot: shot, attempt: attempt)
            Marks.current?.measure(.pickerReady, since: began)
            if let steps = result.steps {
                Marks.remark("using " + picker.model.label)
                for step in steps { try Task.checkCancellation(); await each(step) }
                return
            }
            Marks.remark("picker handed over")
            if result.nextLook == .writer {
                return try await write(turn, shot: shot) { step in
                    var step = step
                    if !step.isDraft { step.nextLook = .writer }
                    await each(step)
                }
            }
        }
        try await write(turn, shot: shot, each: each)
    }

    private func write(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        try Task.checkCancellation()
        if let picker { Marks.remark("using " + picker.writerName) }
        try await writer.stream(turn, shot: shot, each: each)
    }
}

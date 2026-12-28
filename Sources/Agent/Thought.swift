import AppKit

@MainActor final class LookNote {
    var record = LookRecord()
}

// Unlike recentPlaces, this belongs to just one request and is never archived.
@MainActor struct ActionTrail {
    let glances = Glances()
    private struct View {
        let window: CGWindowID?
        let place: String?
        let click: Bool
        let text: String
    }
    private var views = [View]()

    mutating func record(_ move: Move, step: Int, in controls: WindowControls?, display: CGRect) {
        if case .wait = move { return }
        let place = controls?.place
        var details = [String]()
        if let place { details.append(place) }
        var click = false
        if case .click(let point, _, _) = move, display.contains(point) {
            click = true
            let x = Int(100 * (point.x - display.minX) / display.width), y = Int(100 * (point.y - display.minY) / display.height)
            let label = controls?.label(at: point).map { " on " + $0.debugDescription } ?? ""
            details.append("click\(label) at \(x)% across, \(y)% down")
        }
        guard !details.isEmpty else { return }
        let text = "\(step). " + details.joined(separator: "; ")
        views.append(View(window: controls?.window?.id, place: place, click: click, text: text))
        if views.count > 6 { views.removeFirst() }
    }

    func apply(to turn: inout Turn, shot: Shot) {
        turn.actionViews = views.map(\.text)
        // Returning via a screen control need not produce a keyboard shortcut.
        guard let last = views.last, let window = last.window, let from = last.place,
              let now = shot.controls.first(where: { $0.window?.id == window })?.place, now != from,
              views.dropLast().contains(where: { $0.click && $0.window == window && $0.place == now }) else { return }
        if !turn.decisionContinuation && !turn.newGoal { turn.writerContinuation = true }
    }
}

/// One question put to the model: the words heard at that moment and a fresh look at the screen. Its steps arrive one at a time as the model writes them.
@MainActor final class Thought {
    let runner: Int
    let heard: String
    let final: Bool
    var doneCount: Int
    /// Taken out of the way after its first step, with its writer still adding to it.
    var parked = false
    /// When its reply was first kept waiting for an earlier plan.
    var heldAt: Double?
    let answer: String?
    let started: Double
    let number: Int
    let seen = Marks(), thought = Marks()
    let note = LookNote()
    var budget: ModelContext.Budget?
    var estimatedInput = 0
    var shotMs = 0, firstMs: Int?, modelMs: Int?
    var readyAt: Double?
    var tick: Task<Void, any Error>?
    var steps = [Step](), consumed = 0
    var switchingAfterClick: Bool {
        guard consumed >= 2, case .click = steps[consumed - 2].move else { return false }
        switch steps[consumed - 1].move {
        case .openApp, .openURL: return true
        default: return false
        }
    }
    var preview: CGPoint?
    var draft: Move?
    var source: Shot?
    var display = CGRect.zero
    var windows = [WindowKey]()
    var controls = [WindowControls]()
    func view(at point: CGPoint?) -> WindowControls? {
        guard let point else { return controls.first(where: \.receivesKeys) }
        return controls.first { $0.window?.owns(point, in: windows) == true }
    }
    var finished = false
    var failure: (any Error)?
    var task: Task<Void, Never>?
    init(runner: Int, heard: String, final: Bool, doneCount: Int, answer: String?, started: Double, number: Int) {
        self.runner = runner
        self.heard = heard; self.final = final; self.doneCount = doneCount; self.answer = answer; self.started = started; self.number = number
    }
}

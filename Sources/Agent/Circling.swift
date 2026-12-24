import CoreGraphics

/// Notices a job that is getting nowhere: back and forth between the same two places, such as two tabs, or the same place over and over.
/// The model is told so and decides; no click is refused.
struct Circling {
    static let between = "You went back and forth between the same two places and changed nothing at either. Going there again shows the same. "
        + "Decide from what you have seen: take a step that changes something, or try another way. If a later step needs something you read at one of them, write note with it there before you leave."
    // A stepper or a “Next” button is pressed again for good reason, so this one leaves it open.
    static let again = "That is the third click in a row on this same place, each after a new look. If the picture did not change, clicking there does nothing: "
        + "check what is really under that point and whether it still needs doing, then try another way or go on with the rest."

    private var clicks = [(point: CGPoint, looked: Bool)]()

    /// What to tell the model after this move, if anything. `looked`: the click was the first thing done after a new look, not one of several planned together.
    /// Waiting and looking closer do not break the row.
    mutating func noticed(_ move: Move, looked: Bool = true) -> String? {
        switch move {
        case .wait, .tool: return nil
        case .click(let point, right: false, count: 1): clicks.append((point, looked))
        default: clicks.removeAll(); return nil
        }
        clicks = clicks.suffix(5)
        func near(_ a: Int, _ b: Int) -> Bool { hypot(clicks[a].point.x - clicks[b].point.x, clicks[a].point.y - clicks[b].point.y) < 12 }
        let last = clicks.count - 1
        if last >= 2, near(last, last - 1), near(last, last - 2), clicks.suffix(3).allSatisfy(\.looked) { clicks.removeAll(); return Self.again }
        guard last == 4, !near(0, 1), (2..<5).allSatisfy({ near($0, $0 - 2) }) else { return nil }
        clicks.removeAll()
        return Self.between
    }
}

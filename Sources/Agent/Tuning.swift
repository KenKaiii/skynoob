import Foundation

/// The speed choices, each switchable on its own so it can be measured against the same tasks.
package struct Tuning: Sendable, Equatable {
    /// Keep the screen streaming and take the newest frame, instead of one capture per look.
    package var live = true
    package var prewarm = true
    package var typing = true
    package var credit = true
    package var deadline = true
    package var wake = true
    /// Longest side of the picture sent to the model, in pixels.
    package var side = 1176
    /// After acting, look again once the screen stops changing, instead of after a fixed pause.
    package var settle = true
    /// Ask a second time when an answer is late, and use whichever comes first.
    package var hedge = true
    /// Open the connection to the model before it is needed and keep it open.
    package var warm = true
    /// Reasoning effort after they finish talking, and while they are still talking.
    package var effort = "none", early = "none"
    /// Ask the service for its faster tier where it has one. Off by default: it was quicker in a calm hour and no better, with the worst outlier, in a busy one.
    package var priority = false
    /// Listen with the Mac's dictation engine (a word update about every 300 ms) instead of the newer transcriber (about once a second).
    package var speech = true
    package var accurate = true
    /// Milliseconds the words must pause before the whole request is put to the model: longer than the 200 to 500 ms between the dictation engine's word updates, so it does not fire mid-sentence.
    package var lull = 500
    /// Milliseconds of real silence at the microphone after which the request is put to the model as finished, without waiting out the lull. 0 turns it off.
    /// The answer is still only believed once the lull has passed with no more speech, so a pause in mid-sentence costs a question, never an action.
    package var endpoint = 220
    /// Milliseconds the words must also have stood still by then. The recogniser revises its last words for a few hundred ms after the voice stops:
    /// shorter asks sooner and more often about words that then change, longer asks later and less often.
    package var steady = 250
    // Experiments: ask sooner on caught-up speech; cache the instructions separately from the picture.
    package var overlap = false
    package var prefix = false
    // Independent model experiments; none changes the default request.
    package var developer = false, requestFirst = false, latency = false
    /// Send the picture before the words, so a service that remembers the start of a request can reuse the picture from the question asked a moment earlier.
    package var first = true
    /// Try once more on a new connection when a kept-open one turns out to have died under a request.
    package var redial = true
    /// A plain "scroll down" said on its own is carried out on this Mac when only one pane can be meant; anything else goes to the model.
    package var scroll = true
    /// Experiment, off unless asked for: do that in web pages too. A browser does not report a pane inside a page, so which part would scroll cannot be known beforehand.
    package var pages = false
    /// Experiment, off unless asked for: after opening an address, look only once the browser says the page has loaded and the screen is still.
    package var loaded = false
    /// The model can ask this Mac to scroll through several screens and hand back the writing on them, and can keep notes between screenshots.
    package var read = true
    /// The model is told that a scroll needs no wait after it and that open and app wait for what they open, so it does not add its own.
    package var nowait = true
    /// The settle before the next look goes by the plan's last step: the slow one only when that step opened something. An app or page
    /// opened earlier in the plan was already waited for before the step after it ran.
    package var tail = true
    /// Experiment, off unless asked for: the model may hand over "scroll until these words show" to this Mac, which reads the screen itself between scrolls.
    package var seek = false
    /// Glide as the model writes the label, and time a drag by its distance.
    package var cursor = true
    /// Experiment, off unless asked for: a click that lands on nothing moves onto the one control right beside it, and says so.
    package var snap = false
    /// Optional: hold the right Option key while talking and let go to end the request at once. Hands-free listening is unchanged.
    package var talk = false

    package init() {}
    /// How the app worked before any of these existed.
    package static var before: Tuning {
        var tuning = Tuning()
        tuning.live = false; tuning.settle = false; tuning.hedge = false; tuning.warm = false
        tuning.priority = false; tuning.speech = false; tuning.accurate = false; tuning.lull = 450
        tuning.endpoint = 0; tuning.first = false; tuning.redial = false; tuning.scroll = false; tuning.read = false; tuning.nowait = false; tuning.tail = false
        tuning.cursor = false
        tuning.prewarm = false; tuning.typing = false; tuning.credit = false; tuning.deadline = false; tuning.wake = false
        tuning.effort = "low"; tuning.early = "low"; tuning.side = 1568
        return tuning
    }
    /// `before`, or a list such as `live=0,side=784,effort=none`; anything not named keeps its default.
    package init(_ text: String) {
        self.init()
        for part in text.split(separator: ",") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair == ["before"] { self = .before; continue }
            guard pair.count == 2 else { continue }
            let on = ["1", "on", "true", "yes"].contains(pair[1].lowercased())
            switch pair[0] {
            case "live": live = on
            case "prewarm": prewarm = on
            case "typing": typing = on
            case "credit": credit = on
            case "deadline": deadline = on
            case "wake": wake = on
            case "settle": settle = on
            case "hedge": hedge = on
            case "warm": warm = on
            case "priority": priority = on
            case "speech": speech = on
            case "accurate": accurate = on
            case "lull": lull = min(max(Int(pair[1]) ?? lull, 50), 2000)
            case "endpoint": endpoint = (Int(pair[1]) ?? endpoint) <= 0 ? 0 : min(max(Int(pair[1]) ?? endpoint, 80), 1000)
            case "steady": steady = min(max(Int(pair[1]) ?? steady, 0), 1000)
            case "overlap": overlap = on
            case "prefix": prefix = on
            case "developer": developer = on
            case "requestfirst": requestFirst = on
            case "latency": latency = on
            case "first": first = on
            case "redial": redial = on
            case "scroll": scroll = on
            case "pages": pages = on
            case "loaded": loaded = on
            case "seek": seek = on
            case "read": read = on
            case "nowait": nowait = on
            case "tail": tail = on
            case "cursor": cursor = on
            case "snap": snap = on
            case "talk": talk = on
            case "side": side = min(max(Int(pair[1]) ?? side, 320), 3200)
            case "effort": effort = pair[1]
            case "early": early = pair[1]
            default: break
            }
        }
    }
    package var summary: String {
        "screen \(live ? "stream" : "one-off")\(live && prewarm ? " + warm frame" : "") · \(typing ? "streamed" : "whole-line") typing · wait credit \(credit ? (deadline ? "through dispatch" : "through parsing") : "off") · \(wake ? "wake on command" : "poll for commands") · picture \(side) px · \(settle ? "settled look" : "fixed pause") · hedge \(hedge ? "on" : "off") · \(warm ? "warm" : "cold") connection · effort \(effort)/\(early) while talking\(priority ? " · priority tier" : "") · \(speech ? (accurate ? "dictation" : "original dictation") : "transcriber") speech engine · endpoint \(endpoint == 0 ? "by lull only" : "\(endpoint) ms of silence, words steady \(steady) ms\(overlap ? " (up to 60 ms if caught up)" : "")") · \(first ? "picture first" : "words first")\(first && prefix ? " + reusable instructions" : "")\(developer ? " · developer instructions" : "")\(requestFirst ? " · request first" : "")\(latency ? " · latency sort" : "") · redial \(redial ? "on" : "off") · local scroll \(scroll ? "on" : "off")\(pages ? " · web pages too" : "")\(loaded ? " · waits for pages to load" : "")\(seek ? " · scroll-to-words ON (experiment)" : "")\(cursor ? "" : " · fixed drag, no preview")\(snap ? " · click snap ON (experiment)" : "")\(talk ? " · talk key" : "")"
    }
}

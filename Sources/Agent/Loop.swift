import Foundation

package struct Fragment: Sendable {
    let start: Double
    let end: Double
    let text: String
    let final: Bool
}

package struct Revision: Sendable {
    let range: Range<Double>
    let words: [Fragment]
    var transcript: Fragment?
}

enum Interruption: String {
    case wait, stop, cancel
    init?(_ text: String) {
        self.init(rawValue: text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)))
    }
}

protocol Planning: Sendable {
    func choose(_ speech: String, goal: TaskState.Goal?, screen: Screen, completed: [String], earlier: String?, final: Bool) async throws -> [Action]
    func next(_ speech: String, screen: Screen, completed: [String], earlier: String?, final: Bool) async throws -> [Action]
}
extension Planning {
    func choose(_ speech: String, goal: TaskState.Goal?, screen: Screen, completed: [String], earlier: String?, final: Bool) async throws -> [Action] {
        try await next(speech, screen: screen, completed: completed, earlier: earlier, final: final)
    }
}
extension Planner: Planning {}

protocol Driving: Sendable {
    func refresh(_ frame: Screen) async throws
    func observe() async throws -> Screen
    func perform(_ action: Action, on screen: Screen) async throws
    var inputTime: Double? { get async }
    func verify(after screen: Screen) async throws -> String
    func assess(after screen: Screen, action: Action) async throws -> Assessment
}
extension Driving {
    func refresh(_ frame: Screen) async throws { try await Task.sleep(for: .milliseconds(100)) }
    var inputTime: Double? { nil }
    func assess(after screen: Screen, action: Action) async throws -> Assessment {
        let note = try await verify(after: screen)
        if case .interact(let step) = action, !step.finishes { return .progress(note) }
        return .achieved(note)
    }
}
extension Desktop: Driving {}

extension Action {
    var id: Int? {
        switch self {
        case .search(let id, _, _), .visual(let id), .open(let id), .focus(let id), .press(let id), .type(let id, _), .scroll(let id, _): id
        default: nil
        }
    }
    func target(on screen: Screen) -> Control? {
        if case .launch(let name) = self { return Control(0, "application", name) }
        if case .interact(let step) = self { return Control(0, "visual", step.label) }
        if case .visit(let url, _) = self { return Control(0, "site", url.absoluteString) }
        if case .visual(let id) = self, let block = screen.pixels[id] { return Control(id, "visual", block.text) }
        return screen.controls.first {
            if case .shortcut(let name) = self { return $0.role == "shortcut" && $0.label == name }
            return $0.id == id
        }
    }
    func summary(_ label: String) -> String {
        switch self {
        case .launch(let name): "Launch \(name)"
        case .interact(let step): step.summary
        case .search(_, let page, let query): "Search \(page.host ?? "") for “\(query)”"
        case .visit: "Visit \(label)"
        case .visual: "Click visible “\(label)”"
        case .open: "Open \(label)"
        case .press: "Press \(label)"
        case .focus: "Focus \(label)"
        case .type(_, let text): "Type “\(text)” in \(label)"
        case .scroll(_, let direction): "Scroll \(label) \(direction)"
        case .shortcut: "Shortcut: \(label)"
        default: ""
        }
    }
}

extension String {
    var tokens: [String] { lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    func mentions(_ name: String) -> Bool {
        let target = name.tokens
        return !target.isEmpty && tokens.indices.contains { tokens[$0...].starts(with: target) }
    }
}

@MainActor package final class Loop {
    package enum Status: Equatable {
        case listening, thinking, verified, clarify, confirm(String), paused(String)
    }
    private let driver: any Driving
    private let planner: any Planning
    private let report: (Status) -> Void
    private let stability: Duration
    private let clarificationDelay: Double
    private let continuous: Bool
    private var active = true
    private var available = true
    private var monitor: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var latest: Screen?
    private var work = TaskState()
    private var memory = AgentMemory()
    private var fragments = [Fragment]()
    private var interruptedThrough = -Double.infinity
    private var awaitingReply = false
    private var dispatching = false
    private var reader = Reader()
    private var readRequest: ReadRequest?
    private var verifiedActions = [String]()
    private var lastWindow: WindowKey?
    private var reply: (any Replying)?
    private(set) var answer: Reader.Answer?
    private(set) var sources = [Reader.Source]()
    private(set) var metrics: TurnMetrics?
    private(set) var samples = [TurnMetrics]()
    private(set) var stepTimes = [Double]()
    package private(set) var progress: String?
    package var response: String? { answer?.text }
    package private(set) var speaking = false
    package var mute: ((Bool) -> Void)?
    package func useVoice(_ voice: VoiceReply) { reply = voice }
    func setReply(_ value: any Replying) { reply = value }
    private var clock: Double { ProcessInfo.processInfo.systemUptime }
    package var timings: String { stageTimings ?? "No words detected" }
    var effectDuringSpeech: Bool { (metrics?.verified ?? .infinity) < (fragments.last?.end ?? 0) }
    var lastEffectDuringSpeech: Bool { effectDuringSpeech }
    package var frontWindowID: UInt32? { (latest?.sight?.frontWindow ?? latest?.key)?.id }
    package var stageTimings: String? { metrics?.summary }
    package convenience init(desktop: VisualDesktop, model: Planner, status: @escaping (Status) -> Void) {
        self.init(driver: desktop, planner: model, stability: .milliseconds(500), allowsReview: false, continuous: true, status: status)
    }
    package convenience init(desktop: Desktop, model: Planner, status: @escaping (Status) -> Void) {
        self.init(driver: desktop, planner: model, stability: .milliseconds(500), status: status)
    }
    init(driver: any Driving, planner: any Planning, stability: Duration, clarificationDelay: Double = 2.5,
         allowsReview: Bool = true, continuous: Bool = false, status: @escaping (Status) -> Void) {
        self.driver = driver
        self.planner = planner
        self.stability = stability
        self.clarificationDelay = clarificationDelay
        self.continuous = continuous
        self.report = status
    }
    package func start() {
        guard active, monitor == nil else { return }
        monitor = Task { [weak self, driver] in
            while !Task.isCancelled {
                do {
                    let frame = try await driver.observe()
                    try Task.checkCancellation()
                    guard let self, active else { return }
                    update(frame)
                } catch {
                    guard !Task.isCancelled, let self, active else { return }
                    if available {
                        available = false; latest = nil
                        halt("Screen unavailable · repeat when ready")
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    private func update(_ screen: Screen) {
        if !available { available = true; progress = nil; report(.listening) }
        latest = screen
    }
    package func ingest(_ revision: Revision) {
        guard active else { return }
        let input = revision.transcript.map { [$0] } ?? revision.words
        let incoming = input.map(\.text).joined(separator: " ")
        let gapFromLast = revision.range.lowerBound - (fragments.last?.end ?? -.infinity)
        let continuation = (0...0.5).contains(gapFromLast) && metrics?.stage == .transcription && work.nextGoal != nil
        if let signal = Interruption(incoming), !continuation {
            if metrics == nil { metrics = TurnMetrics(start: revision.range.lowerBound) }
            metrics?.interruptionDelay = max(0, clock - revision.range.upperBound)
            interruptedThrough = max(interruptedThrough, revision.range.upperBound)
            halt(nil)
            if signal != .wait { cancel(); report(.paused("Stopped.")) }
            return
        }
        guard available else { interruptedThrough = max(interruptedThrough, revision.range.upperBound); return }
        guard revision.range.lowerBound >= interruptedThrough else { return }
        if dispatching {
            interruptedThrough = max(interruptedThrough, revision.range.upperBound)
            halt("Input interrupted · check result before repeating")
            return
        }
        let previous = fragments.last?.end ?? -.infinity
        let gap = revision.range.lowerBound - previous
        let separate = gap >= 0 && (awaitingReply || work.nextGoal == nil || (gap > 0.5 && fragments.allSatisfy(\.final)))
        if separate {
            if let request = work.nextGoal?.request { memory.turns = Array(memory.turns.suffix(4)) + [request] }
            fragments.removeAll(); memory.failed.removeAll(); memory.failures.removeAll(); reader = Reader(); metrics = nil
            memory.clarification = awaitingReply ? work.nextGoal?.request : nil
            readRequest = nil; verifiedActions.removeAll(); lastWindow = nil
        }
        var parts = fragments.filter { $0.end <= revision.range.lowerBound || $0.start >= revision.range.upperBound }
        parts += input
        parts.sort { $0.start < $1.start }
        let text = parts.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let final = !parts.isEmpty && parts.allSatisfy(\.final)
        guard text != work.nextGoal?.request || fragments.allSatisfy(\.final) != final else { return }
        job?.cancel(); interrupt(); job = nil
        fragments = parts; progress = nil; awaitingReply = false; answer = nil; sources = []
        work.revise(text, newTurn: separate)
        memory.revision = work.version; memory.inspections = 0
        if metrics == nil { metrics = TurnMetrics(start: parts.first?.start ?? clock) }
        metrics?.stage = .transcription
        guard final, let goal = work.nextGoal else { report(.listening); return }
        job = Task { [weak self] in
            guard let self else { return }
            defer { if work.version == goal.id { job = nil } }
            do {
                try await Task.sleep(for: stability)
                try Task.checkCancellation()
                try await advance(version: goal.id)
            } catch {
                guard !Task.isCancelled, work.version == goal.id else { return }
                fail(error)
            }
        }
    }
    private func advance(version: Int) async throws {
        let started = clock
        var retries = 0
        var previous: Screen?
        var lastVisit: URL?
        while active, version == work.version, let goal = work.nextGoal {
            try Task.checkCancellation()
            guard clock - started < 300, goal.steps.count <= 200 else { throw AgentFailure.limit }
            report(.thinking)
            metrics?.stage = .perception
            var frame = try await driver.observe()
            if let previous {
                guard previous.key == frame.key, previous.sight?.frontWindow == frame.sight?.frontWindow,
                      frame != previous || (frame.frameTime ?? 0) > (previous.frameTime ?? 0) else { throw InputNotSent() }
            }
            previous = nil
            if let lastVisit, let view = frame.sight {
                guard view.showsAddress(lastVisit), view.sameNavigationContext(as: view) else { throw AgentFailure.verification }
                frame.verifiedVisit = lastVisit
            }
            if let lastWindow, lastWindow != frame.sight?.frontWindow { throw Authorization.Reason.window }
            try Task.checkCancellation()
            update(frame)
            frame.observation = UUID()
            memory.focus = frame.memory.focus
            frame.memory = memory
            let trace = TurnTrace(version: version, observation: frame.observation, start: metrics?.start ?? started)
            trace.emit(.observe)
            metrics?.stage = .planning
            metrics?.attempts += 1
            metrics?.ocr += frame.sight?.analysisTime ?? 0
            metrics?.frameAge = max(0, clock - (frame.frameTime ?? clock))
            let begin = clock
            let actions: [Action]
            do {
                defer { if !Task.isCancelled { metrics?.inference += clock - begin } }
                actions = try await TurnTrace.$current.withValue(trace) {
                    try await planner.choose(goal.request, goal: goal, screen: frame, completed: goal.steps, earlier: memory.turns.last, final: true)
                }
            }
            try Task.checkCancellation()
            guard actions.count == 1, let action = actions.first else { throw PlanningFailure.grounding }
            if metrics?.intent == nil { metrics?.intent = clock }
            switch action {
            case .unsupported: throw PlanningFailure.unsafe
            case .inspect:
                guard retries < 2 else { throw AgentFailure.limit }
                previous = frame; retries += 1; memory.inspections += 1; trace.emit(.replan)
                try await driver.refresh(frame)
            case .clarify:
                awaitingReply = true
                progress = "Target unclear · please clarify"
                report(.clarify)
                if reply != nil {
                    try await Task.sleep(for: .seconds(clarificationDelay))
                    try Task.checkCancellation()
                    await speak("Which target did you mean?")
                }
                return
            case .done:
                let finalFrame = try await driver.observe()
                try Task.checkCancellation()
                if let lastVisit, let before = frame.sight {
                    guard let live = finalFrame.sight, live.sameNavigationContext(as: before),
                          before.showsAddress(lastVisit), live.showsAddress(lastVisit) else { throw AgentFailure.verification }
                } else {
                    guard finalFrame == frame, finalFrame.sight?.frontWindow == frame.sight?.frontWindow,
                          finalFrame.sight?.title == frame.sight?.title,
                          frame.sight.map({ finalFrame.sight?.sameContext(as: $0) == true }) ?? true else { throw AgentFailure.verification }
                }
                guard readRequest.map({ reader.items.count == $0.count }) ?? true,
                      work.commit(goal, outcome: "verified") else { throw AgentFailure.verification }
                metrics?.stage = .complete; metrics?.finished = clock
                if let metrics { samples.append(metrics) }
                interruptedThrough = max(interruptedThrough, fragments.last?.end ?? -.infinity)
                trace.emit(.finish); progress = nil; report(.verified)
                if let answer { await speak(answer.spoken) }
                return
            default:
                do {
                    try await execute(action, frame, goal, trace)
                    if case .visit(let url, false) = action { lastVisit = url } else { lastVisit = nil }
                    retries = 0; memory.inspections = 0
                } catch let failure as InputNotSent where !failure.moved && retries < 2 {
                    try Task.checkCancellation()
                    previous = frame; retries += 1
                    memory.failures = ["Stale evidence; no input sent. Recheck before acting."]
                    metrics?.stage = .recovery
                    trace.emit(.replan, stale: failure.cause)
                    try await driver.refresh(frame)
                    continue
                } catch {
                    trace.emit(.failure, error as? Authorization.Reason, stale: (error as? InputNotSent)?.cause)
                    throw error
                }
                trace.emit(.replan)
            }
        }
    }
    private func execute(_ action: Action, _ frame: Screen, _ goal: TaskState.Goal, _ trace: TurnTrace) async throws {
        try Task.checkCancellation()
        guard goal.steps.count < 200 else { throw AgentFailure.limit }
        let current = try await driver.observe()
        try Task.checkCancellation()
        guard current.key == frame.key, current.sight?.frontWindow == frame.sight?.frontWindow else { throw Authorization.Reason.window }
        guard current.sight?.obstructed != true else { throw InputNotSent(cause: .obstruction) }
        guard current.sight?.title == frame.sight?.title else { throw InputNotSent(cause: .title) }
        if case .visit(_, false) = action, let old = frame.sight {
            // A browser open targets a validated URL, not pixels or OCR on the previous page.
            guard let live = current.sight, live.sameNavigationContext(as: old) else { throw InputNotSent(cause: .navigation) }
        } else if current != frame { throw InputNotSent(cause: .observation) }
        if case .interact(let step) = action, let binding = step.direct {
            guard let old = frame.sight, let live = current.sight, binding.frame.matches(live), live.sameContext(as: old) else { throw InputNotSent(cause: .binding) }
        }
        do { try Authorization.require(action, on: frame, request: goal.request) }
        catch {
            trace.emit(.policy, error as? Authorization.Reason)
            throw error
        }
        trace.emit(.policy)
        var frame = frame
        frame.authorized = action
        let step: VisualStep? = if case .interact(let step) = action { step } else { nil }
        var summary = action.summary(action.target(on: frame)?.label ?? "")
        if let desired = step?.desired { summary += desired ? " on" : " off" }
        let repeatable: Bool = switch (action, step?.input) {
        case (.scroll, _), (.read, _), (_, .scroll): true
        default: false
        }
        guard repeatable || (!verifiedActions.contains(summary) && verifiedActions.count < 24) else { throw AgentFailure.limit }
        let start = clock
        let evidence: String
        if case .read(let count, let filter, let summarize, let index) = action {
            let request = ReadRequest(count: count, filter: filter, summarize: summarize)
            guard readRequest == nil || readRequest == request else { throw AgentFailure.verification }
            readRequest = request
            let before = reader.items.count
            let blocks = current.sight?.blocks ?? current.blocks
            var selected: Block?
            if index >= 0 {
                guard blocks.indices.contains(index), current.blocks.contains(blocks[index]) else { throw InputNotSent() }
                selected = blocks[index]
            }
            var readable = current
            readable.blocks = current.blocks.filter { block in
                guard let view = current.sight else { return true }
                return view.frontWindow?.exposed(block.bounds, in: view.windows) == true
            }
            reader.collect(readable, request: request, selected: selected)
            guard reader.items.count > before else { throw AgentFailure.verification }
            sources = reader.items; answer = reader.summarize(request)
            summary = "Read \(sources.count) of \(count)"
            guard let last = sources.last else { throw AgentFailure.verification }
            evidence = String(last.text.prefix(120))
        } else {
            metrics?.stage = .dispatch
            dispatching = true
            defer { dispatching = false }
            let outcome = try await TurnTrace.$current.withValue(trace) {
                try Task.checkCancellation()
                if !(driver is VisualDesktop) { trace.emit(.dispatch) }
                try await driver.perform(action, on: frame)
                let sent = await driver.inputTime ?? start
                if !Task.isCancelled {
                    if metrics?.dispatched == nil { metrics?.dispatched = sent }
                    metrics?.stage = .verification
                }
                let verifying = clock
                let result = try await driver.assess(after: frame, action: action)
                try Task.checkCancellation()
                metrics?.verification += clock - verifying
                return result
            }
            try Task.checkCancellation()
            switch outcome {
            case .achieved(let note), .progress(let note): evidence = note
            case .noEffect, .uncertain: throw AgentFailure.verification
            }
        }
        guard !evidence.isEmpty, work.verifyStep(goal, summary: summary + " → " + String(evidence.prefix(160)), repeatable: repeatable) else { throw AgentFailure.verification }
        if !repeatable { verifiedActions.append(summary) }
        switch action {
        case .visit(let url, _):
            lastWindow = nil
            if let host = url.host, Navigation.sites(in: goal.request, verified: [], catalog: []).contains(host) {
                memory.verifiedSites.insert(host.lowercased())
            }
        case .launch, .open: lastWindow = nil
        default:
            if step?.expected == .menu || step?.referenceHit?.target.role == "AXMenuItem" {
                let next = try await driver.observe()
                try Task.checkCancellation()
                guard next.key?.pid == frame.key?.pid else { throw Authorization.Reason.window }
                lastWindow = next.sight?.frontWindow
            } else { lastWindow = frame.sight?.frontWindow }
        }
        memory.record(goal.request, step: step, view: frame.sight, result: summary + " → " + evidence)
        trace.emit(.evidence)
        stepTimes.append((clock - start) * 1000)
        metrics?.verified = clock
    }
    private func fail(_ error: Error) {
        let stage = metrics?.stage
        metrics?.stage = .unverified
        switch error {
        case let reason as Authorization.Reason: progress = reason.message
        case let error as JevFailure: progress = stage == .planning ? error.message : "Could not verify · not retrying"
        case PlanningFailure.unavailable where stage == .planning: progress = "Local model unavailable"
        case _ where stage == .perception: progress = "Screen unavailable · repeat when ready"
        case PlanningFailure.unsafe: progress = "Unsupported request"
        case PlanningFailure.grounding: progress = "Model returned an invalid or missing target"
        case is InputNotSent: progress = "Target changed · no action sent"
        case AgentFailure.verification: progress = "Result unclear · not retrying"
        case AgentFailure.limit: progress = "Stopped at task limit"
        default: progress = stage == .planning ? "Model failed · no action sent" : "Result unclear · not retrying"
        }
        let failure: AgentFailure = stage == .planning ? .planning : stage == .dispatch ? .dispatch : stage == .perception ? .observation : .verification
        failure.record(error)
        interruptedThrough = max(interruptedThrough, fragments.last?.end ?? -.infinity)
        work.revise("", newTurn: true); fragments.removeAll(); job = nil
        report(continuous ? .listening : .paused(progress ?? "Stopped"))
    }
    private func speak(_ line: String) async {
        guard let reply, !Task.isCancelled else { return }
        speaking = true; mute?(true)
        _ = await reply.speak(line)
        if !Task.isCancelled { mute?(false); speaking = false }
    }
    package func interrupt() {
        guard speaking else { return }
        reply?.interrupt(); speaking = false; mute?(false)
    }
    private func halt(_ message: String?) {
        interruptedThrough = max(interruptedThrough, fragments.last?.end ?? -.infinity)
        job?.cancel(); job = nil; interrupt(); metrics?.stage = .interrupted
        work.revise("", newTurn: true); fragments.removeAll(); awaitingReply = false
        answer = nil; sources = []; reader = Reader(); progress = message
        if active { report(.listening) }
    }
    package func manualInput() { if active { halt(nil) } }
    package func cancel() {
        active = false; monitor?.cancel(); halt(nil); latest = nil; memory = AgentMemory()
    }
    func idle() async { while let job { await job.value } }
}

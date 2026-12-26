import Agent
import AppKit
import AVFoundation

extension App {
    /// The checking switches: each shows or prints one thing and nothing else. True when this launch was for one of them.
    func runCheck() -> Bool {
        if diagnostics {
            if let replay = CommandLine.value("--do") {
                let run = DirectAgent(brain: ReplayBrain(replay), hands: NoHands(), eyes: { Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero) },
                                      status: { [weak self] in self?.receive($0) })
                run.memory = memory; agent = run
                run.replace(CommandLine.value("--say") ?? "replay")
                for request in followUps { run.enqueue(request) }
            }
            // `--notice NAME` (repeatable) shows what a failure looks like without causing it; the name alone lists them.
            let samples = CommandLine.values("--notice")
            if !samples.isEmpty {
                if CommandLine.words.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
                let known = Issue.samples
                for name in samples {
                    if let issue = known.first(where: { $0.name == name })?.issue { mic?.notice(issue) }
                    else { print("--notice: " + known.map(\.name).joined(separator: ", ")) }
                }
                // Once when they have settled, and again after the longest one should have gone.
                Task {
                    for wait in [0.6, 21] { try? await Task.sleep(for: .seconds(wait)); print(mic?.noticeFrames ?? ""); fflush(stdout) }
                }
            } else if CommandLine.words.contains("--sessions-menu") {
                Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.sessions) }
            } else if CommandLine.words.contains("--models-menu") {
                Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.models) }
            } else if CommandLine.words.contains("--tools-menu") {
                Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.tools) }
            } else if CommandLine.words.contains("--settings-menu") {
                Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(.settings) }
            }
            print("Input posting: \(Permissions.canPost()), mic: \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), screen: \(CGPreflightScreenCaptureAccess()), key: \(mic?.isKeyWindow == true)")
            fflush(stdout)
            return true
        }
        if CommandLine.words.contains("--hear") {
            // Prints what the recogniser hears and nothing else: no model, no actions. For checking the microphone path, with `--raw-mic` to compare.
            let hearing = Hearing()
            let source = speechSource(hearing)
            speech = source
            func stamp() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
            // Alongside the words: when sound starts, and when the silence that would end a request early is noticed.
            let pause = Double(max(tuning.endpoint, 80)) / 1000
            Task {
                var began = 0.0, hushed = true
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                    let now = ProcessInfo.processInfo.systemUptime
                    guard let sound = hearing.sound(now: now) else { continue }
                    if sound.start != began { began = sound.start; hushed = false; print("hear [\(stamp() - Int((now - sound.at) * 1000))]: sound"); fflush(stdout) }
                    if !hushed, now - sound.at >= pause { hushed = true; print("hear [\(stamp())]: hush · \(Int((now - sound.at) * 1000)) ms after the sound was last heard"); fflush(stdout) }
                }
            }
            // `--asks` adds the agent's own listening rules with a stand-in for the model that answers "nothing" after about a model's wait and never acts:
            // it prints the moment each question would be put, and whether as a finished request, so endpoints can be timed with no model and no actions.
            var listener: DirectAgent?
            if CommandLine.words.contains("--asks") {
                let agent = DirectAgent(brain: AskLog(), hands: NoHands(), eyes: { Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero) },
                                        lull: .milliseconds(tuning.lull), sure: tuning.endpoint > 0 ? .milliseconds(tuning.lull) : nil,
                                        pause: tuning.endpoint > 0 ? .milliseconds(tuning.endpoint) : nil, steady: .milliseconds(tuning.steady),
                                        status: { _ in })
                agent.hearing = hearing
                agent.record = { run in
                    print("request [\(stamp())]: \(run.outcome) · taken as finished \(run.endpointMs.map(String.init) ?? "?") ms after the last word (\(run.endedBy ?? "?")) · carried on after a silence \(run.withdrawn ?? 0) time(s) · \(run.looks) questions, \(run.dropped) dropped")
                    fflush(stdout)
                }
                listener = agent
                self.agent = agent
            }
            session = Task {
                do {
                    var preview = TranscriptPreview()
                    let raw = CommandLine.words.contains("--words")
                    if tuning.hints { _ = await readHints(); print("hear: \(vocabulary.words.count) names from the screen"); fflush(stdout) }
                    try await source.start(hints: vocabulary.words, notice: { print("hear: \($0)"); fflush(stdout) }, ready: {
                        print("hear [\(stamp())]: listening, echo cancel \(source.cancelsEcho.withLock { $0 } ? "ON" : "OFF")"); fflush(stdout)
                        if self.tuning.hints { self.keepHints(for: source) }
                    }, receive: { revision in
                        listener?.ingest(revision)
                        guard let text = raw ? revision.heard : preview.update(revision) else { return }
                        print("hear [\(stamp())]: \(revision.settled ? "final" : "partial") “\(text)”\(raw ? " · " + revision.timing : "")"); fflush(stdout)
                    })
                } catch { print("hear: could not start · \((error as? Issue)?.errorDescription ?? "speech unavailable")"); fflush(stdout) }
            }
            return true
        }
        if CommandLine.words.contains("--stats") {
            // Median and tail speed of recorded runs; live speech is listed apart from typed and simulated.
            print("This build: \(BuildID.text)\n" + RunLog.summary() + "\n" + Trust.shared.summary()); fflush(stdout)
            NSApp.terminate(nil); return true
        }
        // Measuring modes: they look and ask, and never click or type.
        if let mode = CommandLine.value("--probe") {
            Task {
                switch mode {
                case "eyes": print(await Probe.eyes(prewarm: tuning.prewarm))
                case "first": print(await Probe.first())
                case "stopping": print(await Probe.stopping())
                case "cache": print(await Probe.cache())
                case "context":
                    if DecisionModel(rawValue: picker ?? pick) != nil || !ChatGPTLogin.loggedIn { openRouterKey = OpenRouterKey.load() }
                    if let (brain, _, _) = makeBrain(), let profile = brain.contextPlan?.profile {
                        await brain.warm()
                        func describe(_ profile: ModelContext) -> String { "\(profile.window) tokens · \(profile.advertised ? "advertised" : "estimate")" }
                        if let decision = brain as? DecisionBrain, decision.picker.profile !== profile { print("Picker: " + describe(decision.picker.profile)) }
                        print("Context: " + describe(profile))
                    } else { print("No model available") }
                case "race":
                    // Real models and the real loop on screens drawn for the purpose: nothing is captured, clicked or typed.
                    openRouterKey = OpenRouterKey.load()
                    if let key = openRouterKey, let model = decisionModel(signedIn: true), let ledger = CommandLine.value("--ledger") {
                        await Race.run(model, key: key, arms: CommandLine.value("--arms") ?? Race.arms, tasks: CommandLine.value("--tasks") ?? Race.tasks,
                                       rounds: Int(CommandLine.value("--rounds") ?? "") ?? 1, ledger: ledger)
                    } else { print("The race needs a decision model, its key and --ledger FILE") }
                case "list":
                    // Real apps, each window photographed by itself: asks the decision model and never clicks or types.
                    openRouterKey = OpenRouterKey.load()
                    if let key = openRouterKey, let model = decisionModel(signedIn: true), let ledger = CommandLine.value("--ledger") {
                        print(await Probe.list(model, key: key, ledger: ledger))
                    } else { print("The list probe needs a decision model, its key and --ledger FILE") }
                case "top": print(await Probe.top())
                case "aim": print(await Probe.aim())
                case "names": print(Probe.names())
                case "panes": print(Probe.panes(pages: tuning.pages))
                case "snap": print(Probe.snap())
                case "words": print(await Probe.words())
                case "sound": print(await Probe.sound())
                default: print(await Probe.point())
                }
                fflush(stdout); NSApp.terminate(nil)
            }
            return true
        }
        if let spec = CommandLine.value("--add-model") {
            Task { print(await Probe.add(spec)); fflush(stdout); NSApp.terminate(nil) }
            return true
        }
        return false
    }
}

/// For `--hear --asks`: stands in for the model. It prints each question the agent would put and answers "nothing" about as late as a model would.
private struct AskLog: Brain {
    func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        print("ask [\(Int(Date().timeIntervalSince1970 * 1000))]: \(turn.speaking ? "talking" : "FINISHED") “\(turn.request)”"); fflush(stdout)
        try await Task.sleep(for: .milliseconds(900))
        return []
    }
}
@MainActor private final class NoHands: Acting {
    func perform(_ move: Move) async throws -> String { "nothing was done" }
}

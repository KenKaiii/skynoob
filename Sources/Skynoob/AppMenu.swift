import Agent
import AppKit
import ServiceManagement

/// What each page of the dropdown offers.
extension App {
    private func taskRows(_ shown: [SessionMemory.WorkItem], of tasks: [SessionMemory.WorkItem]) -> [MicItem] {
        var items = [MicItem](), groups = Set<String>()
        for task in shown {
            let time = task.nextCheck.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            if task.state == .paused {
                if groups.insert(task.group).inserted, tasks.count(where: { $0.group == task.group && $0.state == .paused }) > 1 {
                    items.append(MicItem("Resume queue", .check(false), icon: "play", detail: task.title) { $0.resumeTask(task.id, group: true) })
                }
                items.append(MicItem("Resume task" + time, .check(false), icon: "play", detail: task.title) { $0.resumeTask(task.id) })
            } else if task.id != agent?.currentID && task.state == .queued {
                items.append(MicItem("Prioritize", .check(false), icon: "arrow.up", detail: task.title) { $0.agent?.prioritize(task.id) })
            } else {
                items.append(MicItem(task.state.rawValue.capitalized + time, .check(false), detail: task.title, enabled: false))
            }
        }
        return items
    }
    private func sessionRows(_ entries: [SessionMemory.Entry]) -> [MicItem] {
        let current = memory.selected
        return entries.map { entry in
            MicItem(entry.title, .check(entry.id == current), detail: entry.updated.formatted(date: .abbreviated, time: .shortened), stay: true) { owner in
                if entry.id != current { owner.chooseSession(entry.id) }
            }
        }
    }
    func options(_ page: MicPage) -> [MicItem] {
        switch page {
        case .main: mainPage()
        case .help: helpPage()
        case .tools: toolsPage()
        case .files: filesPage()
        case .addServer, .importSkills, .token: []
        case .skills: skillsPage()
        case .servers: serversPage()
        case .models: modelsPage()
        case .sessions: sessionsPage()
        case .tasks: tasksPage()
        case .allSessions: allSessionsPage()
        case .voice: voicePage()
        case .shortcut: shortcutPage()
        case .settings: settingsPage()
        case .drawings: drawingsPage()
        case .timings: timingsPage()
        }
    }

    private func mainPage() -> [MicItem] {
        var items = [MicItem]()
        let action = speech != nil ? "Stop listening" : agent?.busy == true ? "Stop" : "Start listening"
        items.append(MicItem(action) { $0.toggleListening() })
        items.append(MicItem(typeLabel) { $0.typeRequest() })
        if agent?.busy == true {
            items.append(MicItem("Replace task", icon: "arrow.triangle.2.circlepath") { $0.typeRequest(.replace) })
        }
        if ink.hasReply {
            items.append(.divider)
            if ink.previous { items.append(MicItem("Previous page of reply") { $0.ink.page(-1) }) }
            if ink.next { items.append(MicItem("Next page of reply") { $0.ink.page(1) }) }
            items.append(MicItem("Dismiss reply") { $0.ink.dismissReply() })
        }
        if !ink.drawings.isEmpty { items.append(MicItem("Erase drawings", .link(.drawings))) }
        let signedIn = ChatGPTLogin.loggedIn
        let racing = decisionModel(signedIn: signedIn)
        let writer = chosen?.name ?? (route(signedIn: signedIn).works ? "GPT-6.1 Terra" : nil)
        let model = writer.map { name in racing.map { $0.label + " + " + name } ?? name } ?? "Choose…"
        items.append(.divider)
        items.append(MicItem("Model", .link(.models), detail: model))
        items.append(MicItem("Voice", .link(.voice), detail: talkKey ? "Hold Option" : "Hands-free"))
        let privateMode = temporary != nil || isolated || defaults.bool(forKey: "temporarySession")
        items.append(MicItem("Sessions", .link(.sessions), detail: privateMode ? "Temporary" : nil))
        items.append(MicItem("Tools", .link(.tools)))
        items.append(MicItem("Settings", .link(.settings)))
        if (agent?.timings ?? lastTiming) != nil { items.append(MicItem("Last request", .link(.timings))) }
        items.append(.divider)
        items.append(MicItem("Help & feedback", .link(.help)))
        if let version = updater.ready {
            items.append(MicItem("Restart to update", .check(false), detail: "Skynoob \(version) is ready") { $0.updater.install() })
        } else {
            items.append(MicItem("Check for Updates…", .check(false), detail: updater.summary, enabled: updater.standing == .ready) { $0.updater.check(manual: true) })
        }
        items.append(MicItem("Quit Skynoob") { _ in NSApp.terminate(nil) })
        return items
    }

    private func helpPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("How to use Skynoob", icon: "book") { $0.openPage(Doors.guide) })
        items.append(MicItem("Report a problem", icon: "exclamationmark.bubble") { $0.reportProblem() })
        items.append(MicItem("Reports are public on GitHub.", .text))
        items.append(MicItem("Privacy", icon: "hand.raised") { $0.showPrivacy() })
        return items
    }

    private func toolsPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("Session files", .link(.files), icon: "doc.text", detail: memory.temporary ? "Temporary" : nil))
        items.append(MicItem("Skills", .link(.skills), icon: "book.closed"))
        items.append(MicItem("MCP servers", .link(.servers), icon: "network"))
        return items
    }

    private func filesPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("New file…", icon: "plus") { $0.editFile(nil) })
        if memory.files.isEmpty { items.append(MicItem("No text files in this session yet.", .text)) }
        for file in memory.files {
            items.append(.divider)
            if !file.trashed { items.append(MicItem(file.name, icon: "doc.text") { $0.editFile(file) }) }
            items.append(MicItem((file.trashed ? "Restore " : "Trash ") + file.name, icon: file.trashed ? "arrow.uturn.backward" : "trash") { owner in
                owner.manage(.files) { try owner.memory.editFile(["op": file.trashed ? "restore" : "trash", "name": file.name, "revision": file.revision]) }
            })
        }
        return items
    }

    private func skillsPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("Save last workflow", icon: "sparkles", enabled: agent?.busy != true && memory.lastCompletedID != nil) { $0.saveWorkflow() })
        items.append(MicItem("Import skills", .link(.importSkills), icon: "square.and.arrow.down"))
        if tools.temporary { items.append(MicItem("Changes last only for this session.", .text)) }
        if tools.skills.isEmpty { items.append(MicItem("After a task, say “Save that workflow as a skill.”", .text)) }
        for skill in tools.skills {
            items.append(.divider)
            items.append(MicItem(skill.name, .toggle(skill.enabled)) { owner in owner.manage(.skills) { try owner.tools.setSkill(skill.id, enabled: !skill.enabled) } })
            items.append(MicItem(skill.detail, .text))
        }
        return items
    }

    private func serversPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("Add server", .link(.addServer), icon: "plus"))
        if tools.servers.isEmpty { items.append(MicItem("Say “Add this MCP server” followed by its URL or local path.", .text)) }
        if tools.temporary { items.append(MicItem("Changes last only for this session.", .text)) }
        items.append(MicItem("Tool arguments go to the server. Results can reach your model.", .text))
        for server in tools.servers {
            items.append(.divider)
            items.append(MicItem(server.name, .toggle(server.enabled)) { owner in owner.manage(.servers) { try owner.tools.setServer(server.id, enabled: !server.enabled) } })
            items.append(MicItem(server.endpoint, .text))
            if server.local, !server.arguments.isEmpty {
                items.append(MicItem("Arguments: " + server.arguments.map(\.debugDescription).joined(separator: " "), .text))
            }
            if !server.local && !tools.temporary {
                items.append(MicItem("Set token", .link(.token), icon: "key") { $0.tokenServer = server })
            }
            items.append(MicItem("Test connection", icon: "bolt", enabled: testingServer == nil) { $0.test(server) })
        }
        return items
    }

    private func modelsPage() -> [MicItem] {
        var items = [MicItem]()
        let custom = chosen, signedIn = ChatGPTLogin.loggedIn
        let picker = decisionModel(signedIn: signedIn)
        // The models are one choice. Without a login the same model can be had through OpenRouter, as a row of its own that asks before it charges.
        let route = route(signedIn: signedIn), logIn = loggingIn ? "Finish in your browser" : "Log in with ChatGPT"
        items.append(MicItem("GPT-6.1 Terra", .check(route == .login), detail: signedIn ? "ChatGPT login" : logIn, stay: signedIn) { owner in
            if signedIn { owner.useGPT() } else { owner.logInToUse() }
        })
        if !signedIn, openRouterKey != nil {
            items.append(MicItem("GPT-6.1 Terra", .check(route == .openRouter), detail: "Paid through OpenRouter") { owner in
                if route != .openRouter { owner.useOpenRouter() }
            })
        }
        for choice in ModelStore.load() {
            items.append(MicItem(choice.name, .check(choice == custom), detail: choice.local ? "On this Mac" : choice.host, stay: true) { $0.useModel(choice.name) })
        }
        items.append(.divider)
        // A picker is on or off beside whichever model is chosen. The one that stays on with nothing chosen cannot be switched off.
        let kept = custom == nil ? DecisionModel.selected(route == .openRouter ? ModelRoute.paid : "gpt", hasKey: openRouterKey != nil, signedIn: signedIn) : nil
        var options = DecisionModel.allCases
        if let picker, !options.contains(picker) { options.append(picker) }
        for model in options {
            let detail = "Decision model · Mac controls"
            items.append(MicItem(model.title, .check(model == picker),
                                 detail: openRouterKey == nil ? "Requires an OpenRouter key" : detail,
                                 enabled: openRouterKey != nil && !(model == picker && model == kept), stay: true) { $0.usePicker(model) })
        }
        items.append(MicItem("Other decision model…", icon: "plus", enabled: openRouterKey != nil) { $0.otherDecisionModel() })
        items.append(.divider)
        items.append(MicItem("Add a model…", icon: "plus") { $0.addModel() })
        if let custom { items.append(MicItem("Remove " + custom.name) { $0.removeModel() }) }
        items.append(MicItem(openRouterKey == nil ? "Set OpenRouter key…" : "Change OpenRouter key…") { $0.setKey() })
        if signedIn {
            items.append(MicItem("Manage ChatGPT usage") { $0.openPage(Doors.chatGPTUsage) })
            items.append(MicItem("Log out of ChatGPT") { $0.logOut() })
        }
        return items
    }

    private func sessionsPage() -> [MicItem] {
        var items = [MicItem]()
        let session = memory
        items.append(MicItem("New session", icon: "plus") { $0.chooseSession() })
        items.append(MicItem("Queue a request", icon: "text.badge.plus") { $0.typeRequest(.queue) })
        // Unfinished tasks and saved sessions both grow with use: the first few here, all of them on a page of their own.
        let tasks = session.workItems, work = HaloLayout.first(tasks)
        if agent?.busy == true { items.append(MicItem("Pause queue", icon: "pause") { $0.agent?.pauseQueue() }) }
        items += taskRows(work.shown, of: tasks)
        if work.more { items.append(MicItem("Unfinished tasks", .link(.tasks), detail: "\(tasks.count)")) }
        items.append(MicItem("Temporary session", .toggle(session.temporary), enabled: !isolated) { $0.chooseSession(temporaryMode: !session.temporary) })
        let detail = session.temporary ? "Not saved on this Mac" : "Shared with your selected model"
        items.append(MicItem(detail, .text))
        do {
            let saved = try session.sessions(), recent = HaloLayout.first(saved)
            items += sessionRows(recent.shown)
            if recent.more { items.append(MicItem("All sessions", .link(.allSessions), detail: "\(saved.count)")) }
        } catch { items.append(MicItem("Couldn’t read saved sessions.", .text)) }
        if session.unreadable > 0 { items.append(MicItem("\(session.unreadable) damaged \(session.unreadable == 1 ? "item" : "items") left out of this session.", .text)) }
        if !session.shared.isEmpty {
            items.append(.divider)
            items.append(MicItem(session.temporary ? "Temporary preferences" : "Shared preferences", .text))
            for fact in session.shared { items.append(MicItem(fact, .text)) }
        }
        return items
    }

    private func tasksPage() -> [MicItem] {
        var items = [MicItem]()
        let tasks = memory.workItems
        items += taskRows(tasks, of: tasks)
        return items
    }

    private func allSessionsPage() -> [MicItem] {
        var items = [MicItem]()
        do { items += sessionRows(try memory.sessions()) } catch { items.append(MicItem("Couldn’t read saved sessions.", .text)) }
        return items
    }

    private func voicePage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("Hands-free", .check(!talkKey), enabled: !tuning.talk, stay: true) { if $0.talkKey { $0.toggleTalkKey() } })
        items.append(MicItem("Hold right Option", .check(talkKey), stay: true) { if !$0.talkKey { $0.toggleTalkKey() } })
        items.append(.divider)
        items.append(MicItem("Dictation…") { $0.editDictation() })
        items.append(MicItem("Microphone mode…") { $0.micMode() })
        items.append(MicItem("Share mic with recorder", .toggle(shareMic), enabled: speech == nil) { $0.toggleMicSharing() })
        if speech != nil { items.append(MicItem("Stop listening to change mic sharing.", .text)) }
        return items
    }

    private func shortcutPage() -> [MicItem] {
        var items = [MicItem]()
        for shortcut in StartShortcut.allCases {
            items.append(MicItem(shortcut.title, .check(shortcut == .chosen(defaults)), stay: true) { owner in
                owner.defaults.set(shortcut.rawValue, forKey: "startShortcut"); owner.holdShortcut()
            })
        }
        return items
    }

    private func settingsPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("Start shortcut", .link(.shortcut), detail: StartShortcut.chosen(defaults).keys))
        items.append(MicItem("Open at login", .toggle(SMAppService.mainApp.status == .enabled)) { $0.toggleLogin() })
        items.append(MicItem("Sound effects", .toggle(HaloSound.enabled)) { _ in HaloSound.enabled.toggle() })
        let updates = updater.standing == .ready
        items.append(MicItem("Automatic updates", .toggle(updates && updater.automatic), enabled: updates) { $0.updater.automatic.toggle() })
        items.append(.divider)
        items.append(MicItem("Custom instructions…") { $0.editInstructions() })
        if chosen == nil, ChatGPTLogin.loggedIn { items.append(MicItem("Fast ChatGPT replies", .toggle(fast)) { $0.toggleFast() }) }
        items.append(MicItem("Hear what this Mac plays", .toggle(defaults.bool(forKey: "hearMac"))) { $0.toggleSound() })
        items.append(MicItem("Save task recordings", .toggle(defaults.bool(forKey: "recordTasks"))) { owner in
            let on = !owner.defaults.bool(forKey: "recordTasks")
            owner.defaults.set(on, forKey: "recordTasks")
            if on { owner.mic?.notice("Recordings go to Movies/Skynoob.", warning: false) }
        })
        if agent == nil {
            items.append(.divider)
            if showControlSettings && !diagnostics { items.append(MicItem("Device Control Settings…") { $0.openControlSettings() }) }
            let on = visionEnabled, why = on ? nil : "Lets Skynoob see your screen"
            items.append(MicItem(on ? "Disable screen capture" : "Allow Screen Recording…", detail: why) { $0.toggleScreen() })
        }
        return items
    }

    private func drawingsPage() -> [MicItem] {
        var items = [MicItem]()
        for drawing in ink.drawings { items.append(MicItem(drawing.name) { $0.ink.erase(drawing.id) }) }
        items.append(.divider)
        items.append(MicItem("Erase drawings in this window") { $0.ink.erase("window") })
        items.append(MicItem("Erase all drawings") { $0.ink.erase("all") })
        return items
    }

    private func timingsPage() -> [MicItem] {
        var items = [MicItem]()
        for line in (agent?.timings ?? lastTiming ?? "").components(separatedBy: "\n") where !line.hasPrefix("  –") {
            for part in line.components(separatedBy: " · ") { items.append(MicItem(part, .text)) }
        }
        return items
    }
}

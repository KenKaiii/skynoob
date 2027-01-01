import Agent
import AppKit
import ServiceManagement

/// What each tab and its menus offer.
extension App {
    // Diagnostics runs outside the signed app and must not prompt for Keychain access.
    var menuSignedIn: Bool { !diagnostics && PlanLogin.loggedIn }

    private func taskRows(_ shown: [SessionMemory.WorkItem], of tasks: [SessionMemory.WorkItem]) -> [MicItem] {
        var items = [MicItem](), groups = Set<String>()
        for task in shown {
            let time = task.nextCheck.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            if task.state == .paused {
                if groups.insert(task.group).inserted, tasks.count(where: { $0.group == task.group && $0.state == .paused }) > 1 {
                    items.append(MicItem("Resume queue", icon: "play", detail: task.title) { $0.resumeTask(task.id, group: true) })
                }
                items.append(MicItem("Resume task" + time, icon: "play", detail: task.title) { $0.resumeTask(task.id) })
            } else if task.id != agent?.currentID && task.state == .queued {
                items.append(MicItem("Prioritize", icon: "arrow.up", detail: task.title) { $0.agent?.prioritize(task.id) })
            } else {
                items.append(MicItem(task.state.rawValue.capitalized + time, detail: task.title, enabled: false))
            }
        }
        return items
    }
    private func sessionRows(_ entries: [SessionMemory.Entry]) -> [MicItem] {
        let current = memory.selected, calendar = Calendar.current
        let lastYear = calendar.date(byAdding: .year, value: -1, to: .now) ?? .distantPast
        return entries.map { entry in
            let date = entry.updated
            let stamp = if calendar.isDateInToday(date) { date.formatted(date: .omitted, time: .shortened) }
            else if date > lastYear { date.formatted(.dateTime.month(.abbreviated).day()) }
            else { date.formatted(date: .numeric, time: .omitted) }
            let row = MicItem.Kind.session(id: entry.id, stamp: stamp, current: entry.id == current)
            return MicItem(entry.title, row, detail: date.formatted(date: .abbreviated, time: .shortened), stay: true) { owner in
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
        case .account: accountPage()
        case .sessions: sessionsPage()
        case .tasks: tasksPage()
        case .allSessions: allSessionsPage()
        case .voice: voicePage()
        case .shortcut: shortcutPage()
        case .settings: settingsPage()
        case .requests: requestsPage()
        case .updates: updatesPage()
        case .drawings: drawingsPage()
        case .timings: timingsPage()
        }
    }

    func quickActions() -> [MicItem] {
        let active = speech != nil || agent?.busy == true
        let action = speech != nil ? "Stop listening" : active ? "Stop task" : "Start listening"
        return [MicItem(action, icon: active ? "stop.fill" : "mic.fill") { $0.toggleListening() },
                MicItem(typeLabel, icon: "keyboard") { $0.typeRequest() }]
    }

    private func mainPage() -> [MicItem] {
        var items = [MicItem]()
        let signedIn = menuSignedIn
        let racing = decisionModel(signedIn: signedIn)
        let writer = chosen?.name ?? (route(signedIn: signedIn).works ? "GPT-6.1 Terra" : nil)
        let model = writer.map { name in racing.map { name + " + " + modelMenu.title($0) } ?? name } ?? "Choose a model"
        items.append(MicItem("Model", .link(.models), icon: "cpu", detail: model))
        items.append(MicItem("Voice", .link(.voice), icon: "waveform", detail: talkKey ? "Hold right Option" : "Hands-free"))
        items.append(MicItem("Start shortcut", .link(.shortcut), icon: "command", detail: StartShortcut.chosen(defaults).title))
        if agent?.busy == true {
            items.append(MicItem("Replace task", icon: "arrow.triangle.2.circlepath") { $0.typeRequest(.replace) })
        }
        if ink.hasReply {
            if ink.previous { items.append(MicItem("Previous reply page", icon: "arrow.left") { $0.ink.page(-1) }) }
            if ink.next { items.append(MicItem("Next reply page", icon: "arrow.right") { $0.ink.page(1) }) }
            items.append(MicItem("Dismiss reply", icon: "xmark") { $0.ink.dismissReply() })
        }
        if !ink.drawings.isEmpty { items.append(MicItem("Erase drawings", .link(.drawings), icon: "eraser")) }
        let recent = (agent?.timings ?? lastTiming) != nil
        if recent || (agent?.busy != true && !ink.hasReply && ink.drawings.isEmpty) {
            items.append(MicItem("Last request", .link(.timings), icon: "timer", detail: recent ? "View timings" : "No requests yet", enabled: recent))
        }
        if updater.ready != nil { items.append(.divider); items.append(updateAction()) }
        return items
    }

    private func updateAction() -> MicItem {
        if let version = updater.ready {
            return MicItem("Restart to update", icon: "arrow.clockwise", detail: "Skynoob \(version) is ready") { $0.updater.install() }
        }
        let detail = switch updater.standing {
        case .unmoved: "Move Skynoob to Applications"
        case .locked: "Skynoob’s folder is read-only"
        default: updater.summary
        }
        return MicItem("Check for updates", icon: "arrow.down.circle", detail: detail, enabled: updater.standing == .ready) { $0.updater.check(manual: true) }
    }

    private func helpPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("How to use Skynoob", icon: "book") { $0.openPage(Doors.guide) })
        items.append(MicItem("Report a problem", icon: "exclamationmark.bubble", detail: "Reports are public on GitHub") { $0.reportProblem() })
        items.append(MicItem("Privacy", icon: "hand.raised") { $0.showPrivacy() })
        return items
    }

    private func toolsPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("Session files", .link(.files), icon: "doc.text", detail: memory.temporary ? "Temporary files" : "Files in this session"))
        items.append(MicItem("Skills", .link(.skills), icon: "book.closed", detail: "Save or import workflows"))
        items.append(MicItem("MCP servers", .link(.servers), icon: "network", detail: "Connect external tools"))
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
        if tools.skills.isEmpty { items.append(MicItem("Finish a task to save it as a skill.", .text)) }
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
        if tools.servers.isEmpty { items.append(MicItem("Use a URL or local program.", .text)) }
        if tools.temporary { items.append(MicItem("Changes last only for this session.", .text)) }
        items.append(MicItem("Servers receive tool arguments.", .text))
        items.append(MicItem("Results may go to your model.", .text))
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
        let signedIn = menuSignedIn, keyed = openRouterKey != nil
        let route = route(signedIn: signedIn)
        let main = chosen?.name ?? (route == .login ? "GPT-6.1 Terra · Your plan" : route == .openRouter ? "GPT-6.1 Terra · OpenRouter" : "Choose a model")
        let picker = DecisionModel.configured(pick, picker: self.picker, signedIn: signedIn)
        let decision = picker.map { modelMenu.title($0) + (keyed ? "" : " · Key missing") } ?? "Off"
        var items = [MicItem("Main model", .dropdown(.main), icon: "cpu", detail: main),
                     MicItem("Decision model", .dropdown(.decision), icon: "cursorarrow.click", detail: decision), MicItem.divider]
        if signedIn {
            items.append(MicItem("Account", .link(.account), icon: "person.crop.circle", detail: route == .login ? "Logged in · Using your plan" : "Logged in · Not in use"))
        } else {
            let login = loggingIn ? "Finish in your browser" : "Use your existing plan"
            items.append(MicItem("Log in", icon: "person.crop.circle", detail: login, enabled: !diagnostics) { $0.logInToUse() })
        }
        items.append(MicItem(keyed ? "Change OpenRouter key…" : "Add OpenRouter key…", icon: "key", detail: "Billed separately per request") { $0.setKey() })
        return items
    }

    private func accountPage() -> [MicItem] {
        [MicItem("Manage usage", icon: "chart.bar") { $0.openPage(Doors.planUsage) },
         MicItem("Log out", icon: "rectangle.portrait.and.arrow.right") { $0.logOut() }]
    }

    private func sessionsPage() -> [MicItem] {
        var items = [MicItem]()
        let session = memory
        items.append(MicItem("New session", icon: "plus") { $0.chooseSession() })
        items.append(MicItem("Queue a request", icon: "text.badge.plus") { $0.typeRequest(.queue) })
        items.append(.divider)
        let detail = session.temporary ? "Not saved on this Mac" : "Shared with your selected model"
        items.append(MicItem("Temporary session", .toggle(session.temporary), icon: "circle.dashed", detail: detail, enabled: !isolated) {
            $0.chooseSession(temporaryMode: !session.temporary)
        })
        // Unfinished tasks and saved sessions both grow with use: the first few here, all of them on a page of their own.
        let tasks = session.workItems, work = HaloLayout.first(tasks)
        if !tasks.isEmpty { items.append(MicItem("Queue", .heading)) }
        if agent?.busy == true { items.append(MicItem("Pause queue", icon: "pause") { $0.agent?.pauseQueue() }) }
        items += taskRows(work.shown, of: tasks)
        if work.more { items.append(MicItem("Unfinished tasks", .link(.tasks), detail: "\(tasks.count)")) }
        do {
            let saved = try session.sessions(), recent = Array(saved.prefix(3))
            if saved.count > recent.count {
                items.append(MicItem("Recent sessions", .link(.allSessions), detail: "View all (\(saved.count))"))
            } else if !saved.isEmpty { items.append(MicItem("Recent sessions", .heading)) }
            items += sessionRows(recent)
        } catch { items.append(MicItem("Couldn’t read saved sessions.", .text)) }
        if session.unreadable > 0 { items.append(MicItem("\(session.unreadable) damaged \(session.unreadable == 1 ? "item" : "items") left out of this session.", .text)) }
        if !session.shared.isEmpty {
            items.append(MicItem(session.temporary ? "Temporary preferences" : "Shared preferences", .heading))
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
        items.append(MicItem("Listening mode", .heading))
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
        items.append(MicItem("Open at login", .toggle(SMAppService.mainApp.status == .enabled), icon: "arrow.up.forward.app") { $0.toggleLogin() })
        items.append(MicItem("Sound effects", .toggle(HaloSound.enabled), icon: "speaker.wave.2") { _ in HaloSound.enabled.toggle() })
        items.append(.divider)
        items.append(MicItem("Requests", .link(.requests), icon: "slider.horizontal.3", detail: "Instructions, audio and recordings"))
        items.append(MicItem("Updates", .link(.updates), icon: "arrow.down.circle", detail: updater.ready == nil ? "Check for updates" : "Restart to update"))
        if agent == nil {
            let on = visionEnabled
            items.append(MicItem(on ? "Disable screen capture" : "Allow Screen Recording…", icon: "display", detail: on ? "Screen capture is on" : "Lets Skynoob see your screen") {
                $0.toggleScreen()
            })
            if showControlSettings && !diagnostics { items.append(MicItem("Device Control Settings…", icon: "gearshape") { $0.openControlSettings() }) }
        }
        return items
    }

    private func requestsPage() -> [MicItem] {
        var items = [MicItem]()
        items.append(MicItem("Custom instructions…", icon: "text.alignleft") { $0.editInstructions() })
        if chosen == nil, menuSignedIn { items.append(MicItem("Fast replies", .toggle(fast), icon: "sparkles") { $0.toggleFast() }) }
        items.append(MicItem("Hear what this Mac plays", .toggle(defaults.bool(forKey: "hearMac")), icon: "headphones") { $0.toggleSound() })
        items.append(MicItem("Save task recordings", .toggle(defaults.bool(forKey: "recordTasks")), icon: "record.circle") { owner in
            let on = !owner.defaults.bool(forKey: "recordTasks")
            owner.defaults.set(on, forKey: "recordTasks")
            if on { owner.mic?.notice("Recordings go to Movies/Skynoob.", warning: false) }
        })
        return items
    }

    private func updatesPage() -> [MicItem] {
        var items = [MicItem]()
        let updates = updater.standing == .ready
        items.append(MicItem("Automatic updates", .toggle(updates && updater.automatic), icon: "arrow.triangle.2.circlepath", enabled: updates) { $0.updater.automatic.toggle() })
        items.append(updateAction())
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

import Agent
import AppKit
import AVFoundation
import QuartzCore

/// The first-run setup: one step at a time on a slow Ember sky, with the mark moving between them.
/// Welcome, the three things the Mac must allow, a model, one practice request, then the app starts.
@MainActor final class Setup: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 960, height: 632)
    private final class Canvas: NSView {
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { true }
    }
    /// One step's writing and buttons. `parts` come in one after another, in the order they were added.
    private final class Panel: NSView {
        var parts = [NSView]()
        var primary: SetupButton?
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { true }
        func add(_ view: NSView, _ frame: CGRect, to box: NSView? = nil) {
            view.frame = frame; view.wantsLayer = true
            (box ?? self).addSubview(view)
            parts.append(view)
        }
    }
    private enum Access: Int, CaseIterable {
        // Screen Recording comes second because it needs a restart, which closes Settings.
        case control, screen, microphone
        var name: String { ["Device Control", "Screen Recording", "Microphone"][rawValue] }
        var use: String { ["Click and type for you", "See what’s on your screen", "Optional. You can type your requests."][rawValue] }
        /// Set for the two it can do nothing without.
        var need: Need? { [.control, .screen, nil][rawValue] }
        var symbol: String { ["cursorarrow.rays", "rectangle.on.rectangle", "mic"][rawValue] }
    }
    private enum Lane { case list, key }

    /// Whether it may see the screen and use the mouse and keyboard.
    static var allowed: Bool { Need.allCases.allSatisfy(\.allowed) }

    private weak var owner: App?
    /// Only here to give back a permission: one step, no music, then straight back to work.
    private let returning: Bool
    private let window: NSWindow
    private let sky = SetupSky(size: Setup.size), hero = SetupMark(size: Setup.size)
    private let sound = SetupSound()
    private let mute = SetupButton("Mute music", look: .round, symbol: "speaker.wave.2.fill")
    private var panels = [SetupStep: Panel]()
    private(set) var step: SetupStep
    private let defaults = UserDefaults.standard

    // Access
    private var rows = [Access: SetupRow]()
    private var pressed = [Access: Date]()
    private var had = Set<Access>()
    private var watching: Task<Void, Never>?
    /// What it listens for, apart from whether it may listen: the Mac's own language until another is picked.
    private let language = SetupRow("Language", symbol: "globe")
    private var languages: SpeechLanguages?
    /// Set at the first look at the screen: Continue waits for that look, and no longer than this.
    private var looking: Date?
    // Model
    private static let accountTitle = "Connect your accounts"
    private let summary = SetupInk.label("", SetupInk.strongBody)
    private let explanation = SetupInk.label("", SetupInk.small, SetupInk.soft)
    private var displayedAccounts = SetupAccounts.none
    private var lane = Lane.list
    private var lanes = [Lane: Canvas]()
    private var models = [String: SetupRow]()
    /// When the ChatGPT login was last sent to the browser.
    private var asked: Date?
    private let back = SetupButton("Back", look: .quiet)
    private let getKey = SetupButton("Get a key", look: .chip)
    private lazy var key = SetupEntry("Key", hint: "sk-or-v1-…", secret: true, offer: getKey)
    private var checking: Task<Void, Never>?
    /// Back here because an account would not work, so one that is connected can be connected again.
    private var mending = false
    private let keyError = SetupInk.label("", SetupInk.small, SetupInk.warn, centered: false), loginError = SetupInk.label("", SetupInk.small, SetupInk.warn, centered: false)
    // Practice
    private(set) var practising = false
    private let practice = PracticeHost()
    private var succeeded = false, running = false, tries = 0
    /// Why the last try could not run, when it was the account and not the screen.
    private var trouble: Issue?
    private var fronts: NSObjectProtocol?
    private let phrase = SetupInk.label("“" + PracticePhrase.request + "”", SetupInk.title), finished = SetupInk.label("That’s it.", SetupInk.title)
    private let hint = SetupInk.label("", SetupInk.small, SetupInk.soft)
    private let skip = SetupButton("Skip", look: .quiet)
    // Ready
    private let resting = SetupInk.label("", SetupInk.body, SetupInk.soft)

    init(owner: App, start: SetupStep, returning: Bool = false) {
        self.owner = owner; self.returning = returning
        step = start
        window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Skynoob"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true; window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Nimbus.color(0x090301)
        for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        window.delegate = self
        let canvas = Canvas(frame: CGRect(origin: .zero, size: Self.size))
        canvas.wantsLayer = true
        canvas.addSubview(sky); canvas.addSubview(hero)
        for (step, panel) in [(SetupStep.welcome, welcome()), (.access, access()), (.model, connect()), (.practice, tryIt()), (.ready, ready())] {
            panel.frame = canvas.bounds; panel.isHidden = true
            canvas.addSubview(panel); panels[step] = panel
        }
        mute.frame = CGRect(x: Self.size.width - 48, y: 14, width: 32, height: 32)
        mute.onPress = { [weak self] in self?.toggleSound() }
        mute.isHidden = returning
        canvas.addSubview(mute)
        window.contentView = canvas
        paintSound()
        window.center()
        // It comes back to the same spot after the restart a permission can need.
        window.setFrameAutosaveName("Setup")
    }

    /// While the setup is open the app has a Dock icon and a menu, so the owner can find their way back from System Settings and can paste a key.
    static func menu() -> NSMenu {
        let bar = NSMenu(), app = NSMenu(), edit = NSMenu(title: "Edit"), help = NSMenu(title: "Help")
        help.addItem(withTitle: "Report a Problem…", action: #selector(App.reportProblem), keyEquivalent: "")
        help.addItem(withTitle: "Privacy", action: #selector(App.showPrivacy), keyEquivalent: "")
        app.addItem(withTitle: "Quit Skynoob", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for (title, action, key) in [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        for menu in [app, edit, help] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        return bar
    }

    func show() {
        if !returning { sound.start() }
        sky.show(.of(step), animated: false)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // After a restart the Mac may have brought another app forward meanwhile.
        window.orderFrontRegardless()
        go(step, first: true)
    }

    // MARK: Steps

    private func title(_ text: String) -> NSTextField { SetupInk.label(text, SetupInk.title) }
    private func primary(_ text: String, in panel: Panel, then: @escaping () -> Void) -> SetupButton {
        let button = SetupButton(text, look: .primary)
        button.keyEquivalent = "\r"
        button.onPress = then
        panel.primary = button
        return button
    }
    private let foot = CGRect(x: 388, y: 484, width: 184, height: 44)
    /// The place of a quiet second button, below the main one.
    private func under(_ button: SetupButton) -> CGRect {
        let size = button.intrinsicContentSize
        return CGRect(x: (Self.size.width - size.width) / 2, y: 538, width: size.width, height: size.height)
    }
    private func line(_ y: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: 0, y: y, width: Self.size.width, height: height) }

    private func welcome() -> Panel {
        let panel = Panel()
        // The name arrives a letter at a time.
        let look: [NSAttributedString.Key: Any] = [.font: SetupInk.display, .foregroundColor: SetupInk.ink(), .kern: -1.0]
        let name = "Skynoob", whole = NSAttributedString(string: name, attributes: look).size().width
        let word = Canvas(frame: line(334, 48))
        word.setAccessibilityElement(true); word.setAccessibilityRole(.staticText); word.setAccessibilityLabel(name)
        for index in name.indices {
            let before = NSAttributedString(string: String(name[..<index]), attributes: look).size().width
            let letter = NSTextField(labelWithAttributedString: NSAttributedString(string: String(name[index]), attributes: look))
            letter.setAccessibilityElement(false); letter.wantsLayer = true
            letter.sizeToFit()
            letter.setFrameOrigin(CGPoint(x: (Self.size.width - whole) / 2 + before - 2, y: 0))
            word.addSubview(letter)
        }
        panel.addSubview(word)
        panel.parts.append(word)
        // Run from its disk image it could never update, and it would be gone once the image is put away.
        let unmoved = owner?.unmoved == true
        panel.add(SetupInk.label(unmoved ? "Drag Skynoob to Applications, then open it there." : "Say it. Your Mac does it.", SetupInk.body, SetupInk.soft), line(388, 22))
        panel.add(primary(unmoved ? "Show me" : "Get started", in: panel) { [weak self] in
            if unmoved { self?.owner?.showInstaller() } else { self?.go(.access) }
        }, foot)
        if unmoved {
            let later = SetupButton("Not now", look: .quiet)
            later.onPress = { [weak self] in self?.go(.access) }
            panel.add(later, under(later))
        }
        return panel
    }

    private func access() -> Panel {
        let panel = Panel()
        panel.add(title("Allow access"), line(132, 32))
        let block = Canvas()
        for access in Access.allCases {
            let row = SetupRow(access.name, symbol: access.symbol, detail: access.use)
            row.setFrameOrigin(CGPoint(x: 0, y: CGFloat(access.rawValue) * 72))
            row.onPress = { [weak self] in self?.allow(access) }
            block.addSubview(row); rows[access] = row
        }
        language.setFrameOrigin(CGPoint(x: 0, y: CGFloat(Access.allCases.count) * 72))
        language.onPress = { [weak self] in self?.pickLanguage() }
        language.state = .waiting
        block.addSubview(language)
        panel.add(block, CGRect(x: 260, y: 180, width: 440, height: 280))
        panel.add(primary("Continue", in: panel) { [weak self] in
            guard let self else { return }
            if returning { launch() } else { go(.model) }
        }, foot)
        // Said where it is given the mouse and keyboard.
        panel.add(SetupInk.label("Skynoob can make mistakes. Watch it when it buys, sends or deletes. Esc stops it.", SetupInk.small, SetupInk.soft), line(580, 18))
        return panel
    }

    private func connect() -> Panel {
        let panel = Panel()
        func lane(_ which: Lane, _ heading: String, _ parts: [NSView], error: NSTextField? = nil) {
            let box = Canvas(frame: CGRect(origin: .zero, size: Self.size))
            let head = title(heading)
            head.frame = line(136, 32); head.wantsLayer = true
            box.addSubview(head)
            if which == .list {
                let suggestion = SetupInk.label("We recommend both. Either works on its own.", SetupInk.body, Nimbus.accent)
                suggestion.frame = line(176, 21); suggestion.wantsLayer = true
                box.addSubview(suggestion)
            }
            let block = Canvas(frame: CGRect(x: 260, y: 222, width: 440, height: 186))
            block.wantsLayer = true
            var y: CGFloat = 0
            for part in parts {
                part.setFrameOrigin(CGPoint(x: part is NSTextField ? 16 : 0, y: y))
                block.addSubview(part)
                y += part.frame.height + 8
            }
            if let error {
                error.frame = CGRect(x: 16, y: y, width: 408, height: 18)
                error.setAccessibilityRole(.staticText)
                block.addSubview(error)
            }
            box.addSubview(block)
            if which == .list {
                summary.frame = line(407, 21); explanation.frame = line(432, 19)
                box.addSubview(summary); box.addSubview(explanation)
            }
            box.isHidden = which != .list
            panel.addSubview(box); lanes[which] = box
        }
        let gpt = SetupRow("ChatGPT", symbol: "person.crop.circle"), router = SetupRow("OpenRouter", symbol: "key")
        models = ["gpt": gpt, "openrouter": router]
        for (name, row) in models { row.onPress = { [weak self] in self?.pick(name) } }
        lane(.list, Self.accountTitle, [gpt, router], error: loginError)
        // Entering a key here is agreeing to pay for its use, so it is said beside the field.
        let cost = SetupInk.label("OpenRouter bills you for each decision model request.\nWithout ChatGPT, it also bills you for writing and reasoning.",
                                  SetupInk.small, SetupInk.soft, centered: false)
        cost.frame = CGRect(x: 0, y: 0, width: 408, height: 38)
        cost.lineBreakMode = .byWordWrapping; cost.maximumNumberOfLines = 2; cost.cell?.wraps = true
        lane(.key, "OpenRouter key", [key, cost], error: keyError)
        // What went wrong with a login can take two lines.
        loginError.frame.size.height = 36
        loginError.lineBreakMode = .byWordWrapping; loginError.maximumNumberOfLines = 2; loginError.cell?.wraps = true
        key.onSubmit = { [weak self] in self?.submitModel() }
        getKey.setAccessibilityLabel("Get a key, opens your browser")
        getKey.onPress = { if let page = URL(string: Doors.openRouterKeys) { NSWorkspace.shared.open(page) } }
        // The two ways in share one place on the step, so they come in as one part.
        if let list = lanes[.list] { panel.parts.append(list) }
        panel.add(primary("Continue", in: panel) { [weak self] in self?.submitModel() }, foot)
        // Said before anything is connected: this is where a new owner learns what leaves the Mac.
        panel.add(SetupInk.label("Your request and a screenshot go to each service you use.", SetupInk.small, SetupInk.soft), line(580, 18))
        back.onPress = { [weak self] in self?.open(.list) }
        back.isHidden = true
        back.frame = under(back)
        panel.addSubview(back)
        return panel
    }

    /// One button: the setup's one request goes to the real agent, and there is nothing to type or say.
    private func tryIt() -> Panel {
        let panel = Panel()
        panel.add(phrase, line(148, 34))
        finished.frame = line(148, 32); finished.alphaValue = 0
        panel.addSubview(finished)
        panel.add(hint, line(188, 18))
        panel.add(primary("Try it", in: panel) { [weak self] in self?.pressPractice() }, foot)
        skip.onPress = { [weak self] in self?.go(.ready) }
        skip.isHidden = true
        skip.frame = under(skip)
        panel.addSubview(skip)
        return panel
    }

    private func ready() -> Panel {
        let panel = Panel()
        panel.add(title("Ready."), line(330, 32))
        panel.add(resting, line(370, 22))
        let shortcut = StartShortcut.chosen(defaults)
        var keys = [(caps: ["esc"], use: "Stop")], spoken = "Escape stops it."
        if shortcut != .off { keys.insert((caps: shortcut.caps, use: "Talk"), at: 0); spoken = shortcut.title + " to talk. " + spoken }
        let row = SetupKeys(keys, width: Self.size.width)
        row.setAccessibilityElement(true); row.setAccessibilityRole(.staticText); row.setAccessibilityLabel(spoken)
        panel.add(row, line(414, 26))
        panel.add(primary("Start", in: panel) { [weak self] in self?.launch() }, foot)
        return panel
    }

    /// Where the mark sits on each step: its middle, its size against the 200-point drawing, and how much light is behind it.
    private func seat(_ step: SetupStep) -> (center: CGPoint, scale: CGFloat, glow: Float) {
        switch step {
        case .welcome: (CGPoint(x: 480, y: 216), 0.94, 0.5)
        case .access: (CGPoint(x: 480, y: 78), 0.38, 0.22)
        case .model, .practice: (CGPoint(x: 480, y: 88), 0.38, 0.22)
        case .ready: (CGPoint(x: 480, y: 220), 0.76, 0.62)
        }
    }

    private func go(_ next: SetupStep, first: Bool = false) {
        guard first || next != step else { return }
        let old = step, leaving = panels[old]
        if old == .practice, !first { endPractice() }
        if old == .access { watching?.cancel(); watching = nil; owner?.guide.close() }
        if old == .model { owner?.cancelLogin(); checking?.cancel(); checking = nil }
        step = next
        defaults.set(next.rawValue, forKey: "setupStep")
        if !first, let leaving {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = HaloInk.animate ? 0.3 : 0
                leaving.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated { if self?.step != old { leaving.isHidden = true } }
            })
        }
        sky.show(.of(next), animated: !first)
        let seat = seat(next)
        hero.place(seat.center, scale: seat.scale, glow: seat.glow, seconds: first ? 0 : 1.1)
        hero.show(.rest)
        // On the first and last steps the mark moves with the music.
        hero.level = next == .welcome || next == .ready ? { [weak self] in self?.sound.music?.heard ?? 0 } : nil
        guard let panel = panels[next] else { return }
        panel.isHidden = false; panel.alphaValue = 1
        let lead = first && next == .welcome ? 0.9 : 0.26
        for (order, part) in panel.parts.enumerated() {
            if next == .welcome, order == 0 {
                for (index, letter) in part.subviews.enumerated() { SetupInk.rise(letter, order: index, lead: lead, gap: 0.048) }
            } else { SetupInk.rise(part, order: next == .welcome ? order * 4 + 2 : order, lead: lead) }
        }
        if first, HaloInk.animate {
            window.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.7
                window.animator().alphaValue = 1
            }
        }
        switch next {
        case .access:
            for access in Access.allCases where has(access) { had.insert(access) }
            paintAccess()
            readLanguages()
            watching = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    if !Task.isCancelled { self?.paintAccess() }
                }
            }
        case .model: open(.list)
        case .practice: beginPractice()
        case .ready:
            resting.stringValue = SpeechAssets.shared.fetching ? "Speech is still downloading. You can type until it’s here."
                : "Skynoob rests at the top of your screen." + (has(.microphone) ? "" : " Click it to type.")
        default: break
        }
        sound.music?.scene(scene(next), calm: next == .access && had.count == Access.allCases.count)
        if !first { sound.music?.cue(.step) }
        if next != .practice, let button = panel.primary, button.isEnabled { window.makeFirstResponder(button) }
        say(["Welcome to Skynoob", "Allow access", Self.accountTitle, "Try it: " + PracticePhrase.request, "Ready"][SetupStep.allCases.firstIndex(of: next) ?? 0])
    }
    private func scene(_ step: SetupStep) -> Ambience.Scene {
        switch step {
        case .welcome: .welcome
        case .access: .access
        case .model: .model
        case .practice: .practice
        case .ready: .ready
        }
    }
    private func say(_ text: String) {
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func paintSound() {
        let muted = sound.muted
        mute.show(symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        mute.setAccessibilityLabel(muted ? "Play music" : "Mute music"); mute.toolTip = muted ? "Play music" : "Mute music"
    }
    private func toggleSound() {
        sound.muted.toggle()
        if !sound.muted { sound.music?.scene(scene(step)) }
        paintSound()
    }

    // MARK: Access

    private func has(_ access: Access) -> Bool { access.need?.allowed ?? (AVCaptureDevice.authorizationStatus(for: .audio) == .authorized) }
    /// The two it needs are given by dropping its icon on their lists in Settings. The microphone has no such list to drop on, so the Mac asks for it.
    private func allow(_ access: Access) {
        if let need = access.need {
            // Settings shows one list at a time, so the other row stops waiting.
            for other in Access.allCases where other.need != nil { pressed[other] = nil }
            if need == .screen { ScreenAccess().enable() }
            owner?.guide.open(need) { [weak self] given in self?.guided(access, given) }
        } else if has(access) {
            fetchSpeech()
        } else if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task { [weak self] in
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                self?.paintAccess()
            }
        } else { owner?.openPage(Doors.microphone) }
        pressed[access] = Date()
        paintAccess()
    }
    /// Back from Settings, with the permission or without it.
    private func guided(_ access: Access, _ given: Bool) {
        pressed[access] = nil
        guard step == .access else { return }
        if given {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        paintAccess()
    }
    private func fetchSpeech() {
        Task { [weak self] in
            try? await SpeechAssets.shared.prepare()
            self?.paintAccess()
        }
    }
    /// The microphone is no use without the Mac's speech recognition, so its row also says when that is being fetched. It holds nothing up.
    private func paintSpeech(_ row: SetupRow) {
        var use = "Hear your requests", state = SetupRow.State.done
        switch SpeechAssets.shared.state {
        case .unknown: fetchSpeech()
        case .fetching(let part):
            use = "Downloading speech" + (part < 0.01 ? "" : " · \(Int(part * 100))%"); state = .waiting
        case .failed: use = "Speech didn’t download"; state = .action("Try again")
        case .unsupported: use = "Pick a language below. You can still type."
        case .ready: break
        }
        row.describe(use); row.state = state
    }
    private func readLanguages() {
        Task { [weak self] in
            let found = await SpeechLanguages.read()
            self?.languages = found
            self?.paintLanguage()
        }
    }
    private func paintLanguage() {
        guard let languages else { return }
        let picked = DictationSettings(defaults: defaults).accent, now = languages.locale(for: picked)
        let own = now == nil || now?.identifier(.bcp47) != picked
        language.describe(!own ? "The one you speak" : languages.unheard.map { "\($0) isn’t available" } ?? "Same as your Mac")
        language.state = .choice(now.map(languages.name) ?? "Choose")
    }
    private func pickLanguage() {
        guard let languages else { return }
        let picked = DictationSettings(defaults: defaults).accent, menu = NSMenu()
        func add(_ title: String, _ id: String) {
            let item = NSMenuItem(title: title, action: #selector(languagePicked(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = id; item.state = id == picked ? .on : .off
            menu.addItem(item)
        }
        if let own = languages.detected { add(languages.unheard == nil ? "Same as your Mac · \(languages.name(own))" : "Automatic · \(languages.name(own))", ""); menu.addItem(.separator()) }
        for locale in languages.all { add(languages.name(locale), locale.identifier(.bcp47)) }
        language.drop(menu)
    }
    @objc private func languagePicked(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        var settings = DictationSettings(defaults: defaults)
        settings.accent = id
        settings.save(to: defaults)
        paintLanguage()
        if has(.microphone) { fetchSpeech() }
    }
    /// Whatever Settings says, the Mac asks once more when an app first looks at the screen. Looking here, and keeping nothing, puts that question
    /// with the other permissions and not in the middle of the first request.
    private func firstLook() {
        guard looking == nil, step == .access, ScreenAccess().enabled() else { return }
        looking = Date(timeIntervalSinceNow: 5)
        Task { [weak self] in
            // The step is let in first, so the question comes up over a finished screen.
            try? await Task.sleep(for: .milliseconds(900))
            let eyes = Eyes()
            await eyes.open()
            eyes.close()
            self?.looking = .distantPast
            self?.paintAccess()
        }
    }
    private func paintAccess() {
        for access in Access.allCases {
            guard let row = rows[access] else { continue }
            if has(access) {
                if access == .microphone { paintSpeech(row) } else { row.state = .done }
                if access == .screen { firstLook() }
                guard had.insert(access).inserted, step == .access else { continue }
                sound.music?.cue(.grant(had.count))
                say(access.name + " allowed")
                if had.count == Access.allCases.count { sound.music?.settle() }
            } else if let asked = pressed[access] {
                had.remove(access)
                if access == .microphone { row.describe(access.use) }
                let refused = access == .microphone && AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined
                row.state = refused || Date().timeIntervalSince(asked) > 6 ? .action("Open Settings") : .waiting
            } else {
                had.remove(access)
                row.state = .action("Allow")
            }
        }
        guard let next = panels[.access]?.primary else { return }
        let ready = Access.allCases.allSatisfy { $0.need == nil || had.contains($0) } && looking ?? .distantPast < Date()
        if ready, !next.isEnabled, step == .access {
            next.isEnabled = true
            window.makeFirstResponder(next)
        } else { next.isEnabled = ready }
    }

    // MARK: Model

    private var signedIn: Bool { ChatGPTLogin.loggedIn }
    private func accounts(signedIn: Bool, keyed: Bool) -> SetupAccounts {
        SetupAccounts(signedIn: signedIn, hasKey: keyed, pick: owner?.pick ?? "gpt", picker: owner?.picker)
    }
    private func paintModel() {
        let keyed = OpenRouterKey.load() != nil, waiting = owner?.loggingIn == true, loggedIn = signedIn
        let active = accounts(signedIn: loggedIn, keyed: keyed)
        // A login sent to the browser shows as waiting for a few seconds, then offers to start again in case the tab was closed.
        let fresh = waiting && Date().timeIntervalSince(asked ?? .distantPast) < 6
        let fast = loggedIn && owner?.fast == true && !mending
        let plan = fast ? "Fast replies use 2.5× as much of your plan" : "Writing and reasoning on your plan"
        models["gpt"]?.describe(waiting ? "Finish in your browser" : plan)
        models["gpt"]?.state = fresh ? .waiting : loggedIn && !mending ? .done : .action(waiting ? "Try again" : loggedIn ? "Log in again" : "Log in")
        let unused = keyed && !active.usesKey
        models["openrouter"]?.describe(unused ? "Key saved, not in use" : "Faster Mac controls · Pay per request")
        models["openrouter"]?.state = unused ? .action("Use") : keyed && !mending ? .done : .action(keyed ? "Change key" : "Add key")
        switch active {
        case .none, .both:
            summary.stringValue = "ChatGPT handles writing and reasoning."
            explanation.stringValue = "OpenRouter’s decision model helps Skynoob choose what to click."
        case .chatGPT:
            summary.stringValue = "ChatGPT will handle every request."
            explanation.stringValue = "Without OpenRouter, there’s no separate decision model to pick what to click."
        case .openRouter:
            summary.stringValue = "OpenRouter will handle both decisions and replies."
            explanation.stringValue = "Connect ChatGPT to use your plan for writing and reasoning."
        }
        guard let next = panels[.model]?.primary else { return }
        displayedAccounts = active
        next.title = lane == .list ? active.action : checking == nil ? "Connect" : "Checking"
        next.setAccessibilityLabel(next.title)
        next.busy = checking != nil
        next.isEnabled = lane != .list || active != .none
        back.isHidden = lane == .list
    }
    private func open(_ next: Lane) {
        lane = next
        checking?.cancel(); checking = nil
        keyError.stringValue = ""; loginError.stringValue = ""
        for (which, box) in lanes {
            box.isHidden = which != next
            if which == next { for (order, part) in box.subviews.enumerated() { SetupInk.rise(part, order: order, lead: 0.05) } }
        }
        paintModel()
        switch next {
        case .key: window.makeFirstResponder(key.field)
        case .list: if let button = panels[.model]?.primary, button.isEnabled { window.makeFirstResponder(button) }
        }
    }
    private func pick(_ name: String) {
        if name == "gpt" { logIn(); return }
        guard let owner, OpenRouterKey.load() != nil else { open(.key); return }
        let active = accounts(signedIn: signedIn, keyed: true)
        guard !active.usesKey else { open(.key); return }
        owner.modelChanged()
        if active == .chatGPT {
            owner.usePicker(.jev)
            if owner.decisionModel(signedIn: true) != nil { mending = false }
        } else if owner.useOpenRouter() { mending = false }
        paintModel()
    }
    /// ChatGPT's own login opens in the browser and comes back here. Pressing again starts it over.
    private func logIn() {
        guard let owner else { return }
        loginError.stringValue = ""
        asked = Date()
        owner.logIn { [weak self] trouble in self?.loggedIn(trouble) }
        paintModel()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.paintModel()
        }
    }
    private func loggedIn(_ trouble: String?) {
        guard step == .model else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if trouble == nil { mending = false }
        paintModel()
        if let trouble { refuse(loginError, trouble); return }
        sound.music?.cue(.grant(3)); sound.music?.settle()
        say("ChatGPT connected")
        if lane == .list, let button = panels[.model]?.primary { window.makeFirstResponder(button) }
    }
    private func refuse(_ label: NSTextField, _ text: String) {
        label.stringValue = text
        sound.music?.cue(.error)
        say(text)
    }
    private func submitModel() {
        switch lane {
        case .list:
            let current = accounts(signedIn: signedIn, keyed: OpenRouterKey.load() != nil)
            guard ModelRoute.confirmSetup(displayedAccounts, current: current, in: defaults) else { paintModel(); return }
            go(.practice)
        case .key:
            guard checking == nil else { return }
            let text = key.text
            guard OpenRouterKey.valid(text) else { refuse(keyError, "That is not a valid OpenRouter key."); return }
            keyError.stringValue = ""
            checking = Task { [weak self] in
                let trouble = await OpenRouterKey.trouble(text)
                guard let self, !Task.isCancelled else { return }
                checking = nil
                paintModel()
                if let trouble { refuse(keyError, trouble.message) } else { keep(text) }
            }
            paintModel()
        }
    }
    private func keep(_ text: String) {
        guard OpenRouterKey.save(text) else { refuse(keyError, "That key could not be saved."); return }
        // With a key the fast picker is used; one the owner already chose is left as it is.
        ModelRoute.useKey(in: defaults, signedIn: signedIn)
        owner?.modelChanged()
        mending = false
        key.clear()
        open(.list)
        sound.music?.cue(.grant(3)); sound.music?.settle()
        say("OpenRouter connected")
    }

    // MARK: Practice

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: window.frame.minX + x, y: window.frame.maxY - y) }
    /// The step as it is before the button is pressed, and again after a try that did not land.
    private func offer(_ text: String = "Watch Skynoob do it.") {
        running = false; trouble = nil
        hint.stringValue = text
        phrase.alphaValue = 1; finished.alphaValue = 0
        hero.show(.rest)
        guard let button = panels[.practice]?.primary else { return }
        button.title = "Try it"; button.busy = false
    }
    private func beginPractice() {
        practising = true; succeeded = false
        offer()
        skip.isHidden = true
        panels[.practice]?.primary?.isEnabled = false
        practice.onNews = { [weak self] in self?.news($0) }
        // The calendar floats, so it steps aside while some other app is in front.
        fronts = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let front = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor [weak self] in self?.front(front) }
        }
        practice.open(at: point(160, 224 + PracticeApp.size.height))
        // A calendar that never opens must not leave the owner stuck on this step.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, practising, !running, panels[.practice]?.primary?.isEnabled == false else { return }
            skip.isHidden = false
        }
    }
    private func endPractice() {
        practising = false; running = false
        if let fronts { NSWorkspace.shared.notificationCenter.removeObserver(fronts) }
        fronts = nil
        practice.close()
        owner?.endPractice()
    }
    private func front(_ pid: pid_t?) {
        guard practising, let owner else { return }
        let ours = pid == getpid() || pid == practice.pid
        if ours || !(running || owner.working) { practice.send(ours ? "show" : "hide") }
    }
    /// The one thing to do on this step. Once it has worked, the same button moves on.
    private func pressPractice() {
        if succeeded { go(.ready); return }
        if trouble?.fix == .models { mending = true; go(.model); return }
        if case .open(_, let page)? = trouble?.fix { owner?.openPage(page); offer(); return }
        guard practising, !running, let button = panels[.practice]?.primary else { return }
        running = true; tries = 0
        hint.stringValue = ""
        skip.isHidden = true
        button.title = "Working"; button.busy = true
        sound.music?.cue(.listen)
        hero.show(.working)
        attempt()
    }
    /// The calendar comes to the front as an ordinary window first, because that is where the agent looks for things to press.
    private func attempt() {
        tries += 1
        if let pid = practice.pid, let calendar = NSRunningApplication(processIdentifier: pid) { NSApp.yieldActivation(to: calendar) }
        practice.send("front")
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, practising, running, !succeeded else { return }
            if owner?.runPractice() != true { failed() }
        }
    }
    private func news(_ item: PracticeNews) {
        guard practising else { return }
        switch item {
        case .ready:
            guard !running, !succeeded, let button = panels[.practice]?.primary else { return }
            button.isEnabled = true
            window.makeFirstResponder(button)
            // `--setup practice --try` presses it, so the step can be checked with nobody at the Mac.
            guard CommandLine.words.contains("--try") else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                self?.pressPractice()
            }
        case .draft: sound.music?.cue(.tap)
        case .event: if item.done { succeed() } else { failed() }
        }
    }
    /// The agent's own word on the request. It only matters when the calendar never said the event was added.
    func agent(_ state: DirectAgent.Status) {
        guard practising, running, !succeeded else { return }
        switch state {
        case .finished, .failed:
            if case .failed(let issue) = state { trouble = issue }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard let self, practising, running, !succeeded, owner?.working != true else { return }
                // One quiet second try before saying so: a model can misread a screen once.
                if tries < 2, trouble?.fix == nil { trouble = nil; practice.send("reset"); attempt() } else { failed() }
            }
        default: break
        }
    }
    /// Escape: nothing went wrong, so the step simply offers the request again.
    func stopped() {
        guard practising, !succeeded else { return }
        practice.send("reset"); practice.send("float")
        offer()
        skip.isHidden = false
    }
    /// With no connection the request goes on being tried, so the step says so and can be left.
    func waiting(on trouble: String?) {
        guard practising, running, !succeeded else { return }
        let words = trouble.map { $0 + ". Trying again…" } ?? ""
        guard hint.stringValue != words else { return }
        hint.stringValue = words
        skip.isHidden = trouble == nil
        if trouble != nil { say(words) }
    }
    private func failed() {
        practice.send("reset"); practice.send("float")
        let why = trouble, words = why?.errorDescription ?? "That didn’t land. Try it once more."
        offer(words)
        trouble = why
        switch why?.fix {
        case .models: panels[.practice]?.primary?.title = "Change account"
        case .open(let title, _): panels[.practice]?.primary?.title = title
        default: break
        }
        skip.isHidden = false
        sound.music?.cue(.error)
        say(words)
    }
    private func succeed() {
        succeeded = true; running = false
        practice.send("float")
        sound.music?.cue(.done); sound.music?.settle()
        hint.stringValue = "It works the same in any app."
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HaloInk.animate ? 0.5 : 0
            phrase.animator().alphaValue = 0; finished.animator().alphaValue = 1
        }
        skip.isHidden = true
        hero.show(.rest)
        say("Lunch with Sam added on Friday at noon. That’s it.")
        guard let next = panels[.practice]?.primary else { return }
        next.title = "Continue"; next.busy = false
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(next)
    }

    // MARK: Launch

    /// The window lets go of the mark, which flies up to where the app lives: under the menu bar, in the middle.
    private func launch() {
        guard let owner, let screen = window.screen ?? NSScreen.main else { return }
        watching?.cancel()
        panels[step]?.primary?.isEnabled = false
        sound.music?.cue(.launch); sound.music?.hush(true, slow: true)
        let flight = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        flight.isOpaque = false; flight.backgroundColor = .clear; flight.hasShadow = false
        flight.ignoresMouseEvents = true; flight.level = .floating
        let flying = SetupMark(size: screen.frame.size)
        flight.contentView = flying
        func onScreen(_ spot: CGPoint) -> CGPoint { CGPoint(x: spot.x - screen.frame.minX, y: screen.frame.maxY - spot.y) }
        // The control goes home out of sight first, so the mark flies to exactly where it rests and at its size.
        let rest = owner.controlHome() ?? CGRect(origin: HaloLayout.home(in: screen.visibleFrame), size: .zero).insetBy(dx: -30, dy: -30)
        let seat = seat(step), home = CGPoint(x: rest.midX, y: rest.midY)
        flying.mark.take(after: hero.mark)
        flying.place(onScreen(point(seat.center.x, seat.center.y)), scale: seat.scale, glow: seat.glow, seconds: 0)
        flying.show(.rest)
        flight.orderFrontRegardless()
        hero.fade(false, seconds: 0)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HaloInk.animate ? 0.7 : 0
            window.animator().alphaValue = 0
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            // It slows into place and never passes it; then the control fades in over it, the two marks moving as one.
            flying.place(onScreen(home), scale: rest.width / OrbitArt.canvas.width, glow: 0, seconds: 1.05, curve: SetupInk.calm, shadow: 0)
            try? await Task.sleep(for: .milliseconds(HaloInk.animate ? 1100 : 0))
            owner.finishSetup(after: flying.mark)
            flying.fade(false, seconds: 0.2)
            try? await Task.sleep(for: .milliseconds(HaloInk.animate ? 260 : 0))
            flight.orderOut(nil)
            self?.window.orderOut(nil)
            // The music is given time to fade before the speakers are let go.
            try? await Task.sleep(for: .seconds(9))
            self?.sound.stop()
            owner.setupClosed()
        }
    }

    /// The practice calendar is a window of its own, so it travels with this one when it is dragged.
    func windowDidMove(_ notification: Notification) {
        guard practising else { return }
        let corner = point(160, 224 + PracticeApp.size.height)
        practice.send("move \(Int(corner.x)) \(Int(corner.y))")
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Closing the window before the end leaves setup unfinished; it picks up at the same step next time.
        practice.close()
        NSApp.terminate(nil)
        return true
    }
    func close() {
        practice.close()
        sound.stop()
        window.orderOut(nil)
    }
}

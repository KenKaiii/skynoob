import Agent
import AppKit

/// The setup's practice app: a small calendar that runs as its own process (`--practice X Y`), so the agent sees it and works it exactly as it
/// would any other app. It says what happened in it on standard output, which is the setup's proof that the request was really carried out.
@MainActor final class PracticeApp: NSObject, NSTextFieldDelegate {
    private final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
    }
    private final class Sheet: NSView {
        override var isFlipped: Bool { true }
    }
    static let size = CGSize(width: 640, height: 236)
    private static let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"]
    private static let fixed: [(title: String, day: Int, hour: Int, rows: Int)] = [
        ("Stand-up", 0, 0, 1), ("Quarterly planning with the whole team", 1, 2, 1), ("Dentist", 2, 3, 1), ("Design review", 3, 0, 2)
    ]
    private let window: Window
    private let sheet = Sheet(frame: CGRect(origin: .zero, size: PracticeApp.size))
    private let field = NSTextField()
    private var draft: (day: Int, hour: Int, box: NSView)?
    private var added = [NSView]()

    override init() {
        window = Window(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
    }

    private func cell(_ day: Int, _ hour: Int, rows: Int = 1) -> CGRect {
        CGRect(x: 40 + CGFloat(day) * 120 + 3, y: 64 + CGFloat(hour) * 43 + 2, width: 115, height: CGFloat(rows) * 43 - 4)
    }
    private func tell(_ news: PracticeNews) {
        print(news.line)
        fflush(stdout)
    }

    func show() {
        NSApp.setActivationPolicy(.accessory)
        window.title = "Calendar"
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
        window.level = .floating; window.isMovable = false
        window.appearance = NSAppearance(named: .darkAqua)
        let glass = NSVisualEffectView(frame: sheet.bounds)
        glass.material = .hudWindow; glass.blendingMode = .behindWindow; glass.state = .active
        glass.wantsLayer = true; glass.layer?.cornerRadius = 16; glass.layer?.cornerCurve = .continuous; glass.layer?.masksToBounds = true
        sheet.wantsLayer = true
        sheet.layer?.cornerRadius = 16; sheet.layer?.cornerCurve = .continuous; sheet.layer?.masksToBounds = true
        sheet.layer?.backgroundColor = Nimbus.color(0x170a02).withAlphaComponent(0.62).cgColor
        sheet.layer?.borderColor = SetupInk.rim.cgColor; sheet.layer?.borderWidth = 0.5
        glass.addSubview(sheet)
        window.contentView = glass

        func rule(_ frame: CGRect) {
            let line = NSView(frame: frame)
            line.wantsLayer = true; line.layer?.backgroundColor = SetupInk.rule.cgColor
            sheet.addSubview(line)
        }
        for dot in 0..<3 {
            let circle = NSView(frame: CGRect(x: 12 + CGFloat(dot) * 15, y: 11.5, width: 9, height: 9))
            circle.wantsLayer = true; circle.layer?.cornerRadius = 4.5; circle.layer?.backgroundColor = SetupInk.strong.cgColor
            sheet.addSubview(circle)
        }
        let title = SetupInk.label("Calendar", SetupInk.strongSmall)
        title.frame = CGRect(x: 0, y: 8, width: Self.size.width, height: 16)
        sheet.addSubview(title)
        rule(CGRect(x: 0, y: 32, width: Self.size.width, height: 0.5)); rule(CGRect(x: 0, y: 64, width: Self.size.width, height: 0.5))
        for (day, name) in PracticeNews.days.enumerated() {
            let head = SetupInk.label(name, SetupInk.small, SetupInk.soft)
            head.frame = CGRect(x: 40 + CGFloat(day) * 120, y: 40, width: 120, height: 16)
            head.setAccessibilityLabel(Self.names[day])
            sheet.addSubview(head)
            rule(CGRect(x: 40 + CGFloat(day) * 120, y: 64, width: 0.5, height: 172))
        }
        for (hour, name) in PracticeNews.hours.enumerated() {
            let side = SetupInk.label(name, SetupInk.small, SetupInk.soft, centered: false)
            side.alignment = .right
            side.frame = CGRect(x: 0, y: 64 + CGFloat(hour) * 43 + 4, width: 32, height: 16)
            sheet.addSubview(side)
            if hour > 0 { rule(CGRect(x: 0, y: 64 + CGFloat(hour) * 43, width: Self.size.width, height: 0.5)) }
        }
        // Every empty slot is a real button, so a click or an accessibility press both start an event there.
        for day in 0..<5 {
            for hour in 0..<4 where !Self.fixed.contains(where: { $0.day == day && ($0.hour..<($0.hour + $0.rows)).contains(hour) }) {
                let slot = NSButton(title: "", target: self, action: #selector(begin(_:)))
                slot.isBordered = false; slot.isTransparent = true
                slot.tag = day * 10 + hour
                slot.frame = cell(day, hour)
                slot.setAccessibilityLabel("\(Self.names[day]) \(PracticeNews.hours[hour]), empty")
                sheet.addSubview(slot)
            }
        }
        for event in Self.fixed { sheet.addSubview(card(event.title, in: cell(event.day, event.hour, rows: event.rows), kept: false)) }
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = SetupInk.small; field.textColor = SetupInk.ink(); field.usesSingleLineMode = true
        field.setAccessibilityLabel("New event title")
        field.delegate = self

        let words = CommandLine.arguments, flag = words.firstIndex(of: "--practice") ?? words.count
        if words.indices.contains(flag + 2), let x = Double(words[flag + 1]), let y = Double(words[flag + 2]) {
            window.setFrameOrigin(CGPoint(x: x, y: y))
        } else { window.center() }
        // The setup that opened this window steers it through standard input, and closing that pipe closes the window.
        FileHandle.standardInput.readabilityHandler = { [weak self] file in
            let data = file.availableData
            Task { @MainActor [weak self] in
                guard let self else { return }
                if data.isEmpty { NSApp.terminate(nil); return }
                for line in String(decoding: data, as: UTF8.self).split(separator: "\n") { self.obey(String(line)) }
            }
        }
        window.orderFrontRegardless()
        tell(.ready)
    }

    private func obey(_ line: String) {
        let parts = line.split(separator: " ")
        switch parts.first {
        case "move":
            guard parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) else { return }
            window.setFrameOrigin(CGPoint(x: x, y: y))
        case "hide": window.orderOut(nil)
        case "show": window.orderFrontRegardless()
        case "front":
            // The agent is given the controls of ordinary windows and of those the app in front floats above them. While it works this is an ordinary one.
            window.level = .normal
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        case "float":
            window.level = .floating
            window.orderFrontRegardless()
        case "reset": reset()
        default: break
        }
    }

    private func card(_ title: String, in frame: CGRect, kept: Bool) -> NSView {
        let box = NSView(frame: frame)
        box.wantsLayer = true; box.layer?.cornerRadius = 10; box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = (kept ? Nimbus.accent : SetupInk.strong).cgColor
        let name = SetupInk.label(title, kept ? .systemFont(ofSize: 12, weight: .semibold) : SetupInk.small, kept ? Nimbus.night : SetupInk.ink(), centered: false)
        name.allowsDefaultTighteningForTruncation = true
        name.frame = CGRect(x: 7, y: frame.height - 23, width: frame.width - 12, height: 18)
        box.addSubview(name)
        box.setAccessibilityElement(true); box.setAccessibilityRole(.staticText); box.setAccessibilityLabel(title)
        return box
    }

    @objc private func begin(_ sender: NSButton) {
        let day = sender.tag / 10, hour = sender.tag % 10
        if let draft, draft.day == day, draft.hour == hour { return }
        if draft != nil, !field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty { keep() } else { drop() }
        let box = NSView(frame: cell(day, hour))
        box.wantsLayer = true; box.layer?.cornerRadius = 10; box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = Nimbus.accent.withAlphaComponent(0.2).cgColor
        box.layer?.borderColor = Nimbus.accent.cgColor; box.layer?.borderWidth = 1
        field.stringValue = ""
        field.frame = CGRect(x: 7, y: box.bounds.height - 23, width: box.bounds.width - 12, height: 18)
        box.addSubview(field)
        sheet.addSubview(box)
        draft = (day, hour, box)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = Nimbus.accent
        tell(.draft(day: day, hour: hour))
    }
    private func drop() {
        field.removeFromSuperview()
        draft?.box.removeFromSuperview(); draft = nil
    }
    private func keep() {
        guard let draft else { return }
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { drop(); return }
        drop()
        let event = card(title, in: cell(draft.day, draft.hour), kept: true)
        sheet.addSubview(event); added.append(event)
        if draft.hour < 3 {
            let note = SetupInk.label("✓ Added", SetupInk.small, centered: false)
            let width = ceil(note.intrinsicContentSize.width) + 2, slot = cell(draft.day, draft.hour + 1)
            let pill = NSView(frame: CGRect(x: slot.maxX - width - 20, y: slot.minY + 5, width: width + 16, height: 26))
            pill.wantsLayer = true; pill.layer?.cornerRadius = 13; pill.layer?.backgroundColor = SetupInk.strong.cgColor
            note.frame = CGRect(x: 9, y: 5, width: width, height: 16)
            pill.addSubview(note); sheet.addSubview(pill); added.append(pill)
        }
        tell(.event(title: title.replacingOccurrences(of: "\t", with: " "), day: draft.day, hour: draft.hour))
    }
    private func reset() {
        drop()
        for view in added { view.removeFromSuperview() }
        added.removeAll()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)): keep(); return true
        case #selector(NSResponder.cancelOperation(_:)): drop(); return true
        default: return false
        }
    }
    func controlTextDidEndEditing(_ obj: Notification) { if draft != nil { keep() } }
}

/// The setup's side of the practice app: opens it over the setup window, steers it, and hears what happened in it.
@MainActor final class PracticeHost {
    private var process: Process?
    private var steer: FileHandle?
    var onNews: ((PracticeNews) -> Void)?
    var pid: pid_t? { process?.processIdentifier }

    func open(at origin: CGPoint) {
        // Screenshots leave out every window that carries Skynoob's own identity, and the agent has to see this one,
        // so the built app keeps a copy of itself under another name for it. A bare build has no identity to share.
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Skynoob Practice.app/Contents/MacOS/Skynoob Practice")
        guard process == nil, let program = FileManager.default.isExecutableFile(atPath: helper.path) ? helper : Bundle.main.executableURL else { return }
        let child = Process(), into = Pipe(), out = Pipe()
        child.executableURL = program
        child.arguments = ["--practice", "\(Int(origin.x))", "\(Int(origin.y))"]
        child.standardInput = into; child.standardOutput = out
        out.fileHandleForReading.readabilityHandler = { [weak self] file in
            let data = file.availableData
            guard !data.isEmpty else { file.readabilityHandler = nil; return }
            let news = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { PracticeNews(String($0)) }
            Task { @MainActor [weak self] in for item in news { self?.onNews?(item) } }
        }
        do { try child.run() } catch { return }
        process = child; steer = into.fileHandleForWriting
    }
    func send(_ line: String) { try? steer?.write(contentsOf: Data((line + "\n").utf8)) }
    func close() {
        try? steer?.close()
        steer = nil
        process?.terminate(); process = nil
    }
}

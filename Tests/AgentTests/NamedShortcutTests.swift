import AppKit
import Testing
@testable import Agent

private func item(_ name: String, _ kind: String = "Button", at x: Double = 0, y: Double = 0, width: Double = 60, height: Double = 24, on: Bool = true) -> WindowControls.Item {
    let bounds = CGRect(x: x, y: y, width: width, height: height)
    return WindowControls.Item(kind: kind, name: name, point: CGPoint(x: bounds.midX, y: bounds.midY), enabled: on, bounds: bounds)
}
private func window(_ items: [WindowControls.Item], pid: pid_t = 1, behind: Bool = false, whole: Bool = true) -> WindowControls {
    WindowControls(window: WindowKey(pid: pid, id: CGWindowID(pid), bounds: CGRect(x: 0, y: 0, width: 800, height: 600)), backgroundApp: behind ? "Other" : nil,
                   items: items, whole: whole)
}

@Suite struct PressWordsTests {
    @Test func aControlNamedOutrightIsReadAndEverythingElseIsNot() {
        #expect(PressWords.parse("Click the Save button.")?.short == "save")
        #expect(PressWords.parse("click on Settings please")?.name == "settings")
        #expect(PressWords.parse("Could you press “Don’t Allow”?")?.name == "dont allow" || PressWords.parse("press Not now")?.name == "not now")
        #expect(PressWords.parse("tap the 5")?.name == "5")
        for other in ["save", "open the menu", "click it", "click here", "click that button", "click the button", "click x", "click", "press enter", "press command t",
                      "hit escape", "double click Save", "click the"] {
            #expect(PressWords.parse(other) == nil, "“\(other)” goes to the model")
        }
    }

    /// The question before something that cannot be undone is the model's to ask, so these never skip it.
    @Test func whatTheModelMayAskAboutIsLeftToIt() {
        for other in ["click Send", "click the Buy now button", "press Delete account", "click Empty Trash", "tap Post"] { #expect(PressWords.parse(other) == nil) }
        #expect(PressWords.parse("click Posts") != nil)
    }

    @Test func onlyTheOnlyControlOfThatNameIsPressed() throws {
        func found(_ text: String, _ windows: WindowControls...) throws -> PressWords.Found { PressWords.choose(try #require(PressWords.parse(text)), among: windows) }
        let save = item("Save", at: 100), open = item("Open", at: 200)
        #expect(try found("click the Save button", window([open, save])) == .one(save))
        #expect(try found("click save", window([item("Save…"), open])) == .one(item("Save…")))
        #expect(try found("click save", window([open])) == .none)
        #expect(try found("click save", window([save, item("Save", at: 400)])) == .several)
        #expect(try found("click save", window([save]), window([item("Save", at: 500)], pid: 2, behind: true)) == .several)
        #expect(try found("click save", window([open]), window([save], pid: 2, behind: true)) == .several)
        #expect(try found("click save", window([item("Save", on: false)])) == .several)
        // Longer names are other names, and words after the name are more than a name.
        #expect(try found("click save", window([item("Save as")])) == .none)
        #expect(try found("click save and close the window", window([save])) == .none)
        // The kind they said settles between two; without it nothing does.
        let field = item("Search", "TextField", at: 300), button = item("Search", at: 500)
        #expect(try found("click the search button", window([field, button])) == .one(button))
        #expect(try found("click the search field", window([field, button])) == .one(field))
        #expect(try found("click search", window([field, button])) == .several)
        // A row and the button inside it are one thing.
        let row = item("Juniper", "Row", at: 0, y: 100, width: 400, height: 40), inner = item("Juniper", "Button", at: 10, y: 105)
        #expect(try found("click juniper", window([row, inner])) == .one(inner))
        #expect(try found("click juniper", window([inner, inner])) == .one(inner))
    }
}

@MainActor @Suite struct LocalPressTests {
    private func press(_ quick: WindowControls, full: WindowControls? = nil, holds: Bool = true) -> LocalPress {
        LocalPress(list: { [quick] }, full: { [full ?? quick] }, holds: { _, _, _ in holds }, reacted: { true })
    }
    @Test func aNameIsTheOnlyOneOnlyOnceTheWholeWindowHasBeenRead() async {
        let save = item("Save", at: 100)
        let step = await press(window([save])).step(for: "click save")
        #expect(step?.move == .click(save.point, right: false, count: 1) && step?.note == "Save")
        // Cut short: read to the end first, where there may be another, or no end.
        #expect(await press(window([save], whole: false), full: window([save])).step(for: "click save") != nil)
        #expect(await press(window([save], whole: false), full: window([save, item("Save", at: 400)])).step(for: "click save") == nil)
        #expect(await press(window([save], whole: false), full: window([save], whole: false)).step(for: "click save") == nil)
        // Something lies over it.
        #expect(await press(window([save]), holds: false).step(for: "click save") == nil)
    }
    @Test func aButtonThatMovedWhileTheWordsWereWaitedOutIsNotPressed() async throws {
        final class Cover { var on = false }
        let cover = Cover(), save = item("Save", at: 100)
        let press = LocalPress(list: { [window([save])] }, full: { [] }, holds: { _, _, _ in !cover.on }, reacted: { true })
        let step = try #require(await press.step(for: "click save"))
        #expect(press.stands(step))
        cover.on = true
        #expect(!press.stands(step))
    }
}

@MainActor @Suite struct LocalCommandTests {
    private let menu = [
        MenuCommand(title: "New Tab", enabled: true, keys: "cmd+t"), MenuCommand(title: "Back", enabled: false, keys: "cmd+["),
        MenuCommand(title: "Undo Typing", enabled: true, keys: "cmd+z"), MenuCommand(title: "Copy", enabled: true, keys: "cmd+c"),
        MenuCommand(title: "Reload This Page", enabled: true, keys: "cmd+r"), MenuCommand(title: "Select Next Tab", enabled: true, keys: "ctrl+tab"),
        MenuCommand(title: "Zoom In", enabled: true, keys: nil)
    ]
    private func command(_ menu: [MenuCommand]) -> LocalCommand { LocalCommand(menus: { menu }, reacted: { true }, clipboard: { 1 }) }

    @Test func theAppInFrontSaysWhichKeysAndWhetherItCanBeDone() async {
        for (said, keys) in ["new tab": "cmd+t", "Open a new tab, please.": "cmd+t", "undo": "cmd+z", "refresh the page": "cmd+r", "next tab": "ctrl+tab"] {
            #expect(await command(menu).step(for: said)?.move == .key(keys), "\(said)")
        }
        // Greyed out, without keys, or not in this app: the model decides.
        for said in ["go back", "zoom in", "redo", "close this tab"] { #expect(await command(menu).step(for: said) == nil, "\(said)") }
        #expect(await command(menu + [MenuCommand(title: "New Tab", enabled: true, keys: "cmd+n")]).step(for: "new tab") == nil)
        for said in ["go back to the garden page", "undo that", "copy the title", "open a new tab and search for tea", "delete", "paste it in the notes"] {
            #expect(CommandWords.parse(said) == nil, "“\(said)” goes to the model")
        }
    }
    @Test func copyingIsSeenOnTheClipboardNotTheScreen() async throws {
        let copy = LocalCommand(menus: { menu }, reacted: { true }, clipboard: { 1 })
        let step = try #require(await copy.step(for: "copy"))
        #expect(await copy.watch(step)() == false)
    }
    @Test func aShortcutIsReadTheWayMenusReportIt() {
        #expect(MenuCommand.keys("T", modifiers: 0) == "cmd+t" && MenuCommand.keys("Z", modifiers: 1) == "cmd+shift+z")
        #expect(MenuCommand.keys("\t", modifiers: 13) == "ctrl+shift+tab" && MenuCommand.keys("+", modifiers: 0) == "cmd+plus")
        #expect(MenuCommand.keys(nil, modifiers: 0) == nil && MenuCommand.keys("k", modifiers: 8) == nil && MenuCommand.keys("é", modifiers: 0) == nil)
    }
}

@MainActor @Suite struct LocalOpenTests {
    private let apps = ["Notes", "Safari", "Visual Studio Code"].map { InstalledApp(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app")) }
    private func open(_ items: [WindowControls.Item] = [], front: String = "Notes") -> LocalOpen {
        LocalOpen(apps: apps, list: { [window(items)] }, front: { URL(fileURLWithPath: "/Applications/\(front).app") })
    }
    @Test func anAppIsOpenedByItsExactNameUnlessSomethingOnTheScreenIsCalledTheSame() async throws {
        #expect(await open().step(for: "open Notes")?.move == .openApp("Notes"))
        #expect(await open().step(for: "switch to visual studio code")?.move == .openApp("Visual Studio Code"))
        #expect(await open([item("Notes")]).step(for: "open notes") == nil)
        #expect(await open([item("Notes")]).step(for: "open the Notes app")?.move == .openApp("Notes"))
        for other in ["open the notes from Monday", "open settings", "open code", "notes", "open"] { #expect(!open().fits(other), "\(other)") }
        let step = try #require(await open().step(for: "open Notes"))
        #expect(await open().watch(step)())
    }
    @Test func theFirstThatIsCertainCarriesItOut() async throws {
        let press = LocalPress(list: { [window([item("Back", at: 40)])] }, full: { [] }, holds: { _, _, _ in true }, reacted: { true })
        let all = LocalShortcuts([LocalCommand(menus: { [] }, reacted: { true }, clipboard: { 0 }), open(), press])
        #expect(all.fits("go back") && all.fits("open notes") && all.fits("click back") && !all.fits("write to Sam"))
        #expect(await all.step(for: "go back") == nil)
        let step = try #require(await all.step(for: "click back"))
        #expect(all.stands(step))
        #expect(await all.watch(step)())
    }
}

@Suite struct RaisedWindowTests {
    private let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private func key(_ pid: pid_t, _ id: CGWindowID, _ bounds: CGRect, _ level: CGWindowLevel = 0) -> WindowKey { WindowKey(pid: pid, id: id, bounds: bounds, level: level) }

    /// A pop-up above the ordinary windows: its buttons were not on the list and the ones behind it were, so Open was pressed for Save.
    @Test func aPopUpOfTheAppInFrontIsWorkedInAndHidesWhatIsBehindIt() {
        let popup = CGRect(x: 300, y: 200, width: 400, height: 300)
        let windows = WindowKey.marked([key(1, 1, popup, 8), key(1, 2, display), key(2, 3, display)], apps: [1, nil], display: display)
        #expect(windows.map(\.raised) == [true, false, false])
        #expect(windows[0].owns(CGPoint(x: 400, y: 300), in: windows) && !windows[1].owns(CGPoint(x: 400, y: 300), in: windows))
        #expect(windows[1].owns(CGPoint(x: 50, y: 50), in: windows))
        let alone = WindowKey.marked([key(3, 1, popup, 3), key(2, 3, display)], apps: [3], display: display)
        #expect(WindowControls.sources(front: 3, target: nil, windows: alone, display: display) == [3, 2])
    }
    @Test func menuBarsGlassAndOtherAppsOverlaysAreNotInTheWay() {
        let bar = key(1, 1, CGRect(x: 0, y: 0, width: 1000, height: 24), CGWindowLevelForKey(.mainMenuWindow)), icon = key(1, 2, CGRect(x: 900, y: 0, width: 30, height: 24), 25)
        let glass = key(1, 3, display, 3), other = key(9, 4, display, 3), plain = key(1, 5, display)
        #expect(WindowKey.marked([bar, icon, glass, other, plain], apps: [1], display: display).allSatisfy { !$0.raised })
        // With no ordinary window of its own the whole-screen one is what there is.
        #expect(WindowKey.marked([glass, key(2, 6, display)], apps: [1], display: display)[0].raised)
    }
}

@Suite struct FrameMarkTests {
    private func frame(_ change: (Int, Int)? = nil) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 40, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<40 { for x in 0..<256 { base[y * row + x] = UInt8((x + y) % 251) } }
        if let change { base[change.1 * row + change.0 * 4] ^= 1 }
        return buffer
    }
    @Test func onePixelIsEnoughToTellTwoFramesApart() throws {
        let same = Eyes.mark(of: try frame())
        #expect(Eyes.mark(of: try frame()) == same)
        for change in [(0, 0), (63, 39), (31, 7)] { #expect(Eyes.mark(of: try frame(change)) != same) }
    }
}

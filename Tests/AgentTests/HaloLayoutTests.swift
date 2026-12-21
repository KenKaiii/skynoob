import AppKit
import Testing
@testable import Agent

@Suite struct HaloLayoutTests {
    private let menu = CGSize(width: 280, height: 240)
    private let screen = CGRect(x: -1440, y: -310, width: 1440, height: 808)

    @Test func secondaryClickCanOpenOnReleaseWithoutReopeningAnExistingMenu() {
        #expect(MicMenuGesture.opens(.rightMouseDown, modifiers: [], menuVisible: false))
        #expect(MicMenuGesture.opens(.rightMouseUp, modifiers: [], menuVisible: false))
        #expect(!MicMenuGesture.opens(.rightMouseUp, modifiers: [], menuVisible: true))
        #expect(MicMenuGesture.opens(.leftMouseDown, modifiers: .control, menuVisible: false))
        #expect(!MicMenuGesture.opens(.leftMouseDown, modifiers: [], menuVisible: false))
        #expect(!MicMenuGesture.opens(.leftMouseUp, modifiers: .control, menuVisible: false))
    }

    @Test func nimbusSharesOneTopCenterAcrossStates() {
        for display in [screen, CGRect(x: 0, y: 64, width: 1800, height: 1066)] {
            let home = HaloLayout.home(in: display)
            #expect(home == CGPoint(x: display.midX, y: display.maxY - 30))
            for mode in [MicMode.idle, .starting, .listening, .working, .alert, .menu] {
                let mic = HaloLayout.control(mode, at: home, in: display)
                #expect(mic.frame.maxY == display.maxY && mic.frame.midX == display.midX)
                #expect(mic.orb.size == CGSize(width: 60, height: 60) && mic.field.isEmpty)
                #expect(mic.frame.minY + mic.orb.midY == home.y)
                if mode == .listening || mode == .working || mode == .starting {
                    #expect(mic.pill.midX == mic.orb.midX && mic.pill.height == 30)
                    #expect(mic.pill.maxY - mic.orb.minY == 7)
                } else { #expect(mic.pill.isEmpty) }
                let drop = HaloLayout.place(menu, near: mic.frame, in: display)
                #expect(drop.side == .below && drop.frame.midX == home.x)
            }
            for mode in [MicMode.typing, .typedWork, .reply] {
                let editor = HaloLayout.control(mode, at: home, in: display)
                #expect(editor.orb.isEmpty && editor.field.size == CGSize(width: 268, height: 42))
                #expect(editor.frame.midX == home.x && editor.frame.minY + editor.field.midY == home.y)
                if mode == .typedWork {
                    #expect(editor.pill.midX == editor.field.midX && editor.pill.maxY + 6 == editor.field.minY)
                } else { #expect(editor.pill.isEmpty) }
            }
        }
    }

    @Test func hoverOnlyPreviewsAnIdleComposerAndNeverHidesStop() {
        #expect(MicMode.idle.presented(editing: false, hovering: false, warning: false) == .idle)
        #expect(MicMode.idle.presented(editing: false, hovering: true, warning: false) == .typing)
        #expect(MicMode.idle.presented(editing: false, hovering: true, warning: true) == .alert)
        #expect(MicMode.idle.presented(editing: true, hovering: false, warning: true) == .typing)
        for mode in [MicMode.starting, .listening, .working, .typedWork, .reply] {
            #expect(mode.presented(editing: false, hovering: true, warning: true) == mode)
            #expect(!mode.composer || mode.canStop)
        }
    }

    @Test func compactControlsStayOnTheirScreenAfterDragging() {
        for display in [screen, CGRect(x: -240, y: -700, width: 240, height: 640)] {
            for point in [display.origin, CGPoint(x: display.maxX, y: display.maxY), CGPoint(x: display.midX, y: display.midY)] {
                for mode in [MicMode.idle, .listening, .working, .typing, .typedWork, .reply, .menu] {
                    let layout = HaloLayout.control(mode, at: point, in: display)
                    #expect(display.contains(layout.frame))
                    #expect(!HaloLayout.place(menu, near: layout.frame, in: display).frame.intersects(layout.frame))
                    if mode.composer {
                        #expect(layout.field.width == min(268, display.width) && layout.orb.isEmpty)
                        #expect(CGRect(origin: .zero, size: layout.frame.size).contains(layout.field))
                        #expect(!layout.field.intersects(layout.pill))
                    }
                }
            }
        }
    }

    @Test func aPageOfManyRowsStopsGrowingAndAListShowsItsFirstFew() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let mic = HaloLayout.control(.menu, at: HaloLayout.home(in: display), in: display).frame
        let rows: CGFloat = 47 + 70 * 52
        let page = HaloLayout.place(CGSize(width: 276, height: HaloLayout.pageHeight(rows)), near: mic, in: display).frame
        #expect(page.height == 600 && display.contains(page))
        #expect(HaloLayout.pageHeight(434) == 434)
        #expect(HaloLayout.pageHeight(rows, form: true) == rows)
        let many = HaloLayout.first(Array(1...70)), few = HaloLayout.first(Array(1...4))
        #expect(many.shown == [1, 2, 3] && many.more)
        #expect(few.shown == [1, 2, 3, 4] && !few.more)
    }

    @Test func dropdownFlipsAndKeepsItsSideForSubpages() {
        let mic = CGRect(x: -120, y: -270, width: 68, height: 68)
        let root = HaloLayout.place(menu, near: mic, in: screen)
        #expect(root.side == .above)
        #expect(root.frame.maxX == screen.maxX - 12)
        let page = HaloLayout.place(CGSize(width: 280, height: 462), near: mic, in: screen, prefer: root.side)
        #expect(page.frame.minY == root.frame.minY)
        let top = mic.offsetBy(dx: -860, dy: 656)
        let down = HaloLayout.place(menu, near: top, in: screen, prefer: .above)
        #expect(down.side == .below && down.frame.midX == top.midX)
        #expect(down.frame.maxY < top.minY)
    }

    @Test func respectsTheDockAndEveryScreenEdgeEvenForHugeLists() {
        for display in [screen, CGRect(x: 80, y: 50, width: 620, height: 434), CGRect(x: 1832, y: 90, width: 270, height: 370)] {
            for x in [display.minX, display.midX - 34, display.maxX - 68] {
                for y in [display.minY, display.midY - 34, display.maxY - 68] {
                    let mic = CGRect(x: x, y: y, width: 68, height: 68)
                    for height in [44, 240, 432, 5_000] {
                        let size = CGSize(width: 280, height: height)
                        let frame = HaloLayout.place(size, near: mic, in: display).frame
                        #expect(display.insetBy(dx: 12, dy: 12).contains(frame))
                        #expect(!frame.intersects(mic) && frame.height >= min(100, size.height))
                        #expect(frame.width == min(display.width - 24, size.width))
                    }
                }
            }
        }
    }

    @Test func keepsPillsAndMenuApartAndClampsDragsAfterDisplayChanges() {
        let mic = HaloLayout.clamp(CGRect(x: 121, y: -591, width: 68, height: 68), to: screen)
        #expect(mic.maxX == screen.maxX && mic.minY == screen.minY)
        let alert = HaloLayout.place(CGSize(width: 290, height: 44), near: mic, in: screen, prefer: .above)
        let result = HaloLayout.place(menu, near: mic, in: screen, avoiding: [alert.frame])
        #expect(alert.side == .above && result.side == .left)
        #expect(!alert.frame.intersects(result.frame))
    }
}

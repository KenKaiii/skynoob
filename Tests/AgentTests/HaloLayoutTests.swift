import AppKit
import Testing
@testable import Agent

@Suite struct HaloLayoutTests {
    private let menu = CGSize(width: 280, height: 240)
    private let screen = CGRect(x: -1440, y: -310, width: 1440, height: 808)

    @Test func menuBarPagesStayBelowTheIconAcrossDisplaysAndPageChanges() {
        for display in [screen, CGRect(x: 50, y: 0, width: 390, height: 450)] {
            for x in [display.minX, display.midX - 12, display.maxX - 24] {
                let icon = CGRect(x: x, y: display.maxY - 24, width: 24, height: 24)
                let frame = HaloLayout.menuFrame(below: icon, in: display)
                #expect(frame.maxY == icon.minY - 6)
                #expect(frame.width == min(380, display.width - 16))
                #expect(display.insetBy(dx: 8, dy: 6).contains(frame))
                #expect(frame.height == min(428, display.height - 36))
                if icon.midX == display.midX { #expect(frame.midX == icon.midX) }
            }
        }
    }

    @Test func tabHighlightKeepsItsGapsAndCentresAtEveryStop() {
        for width: CGFloat in [348, 342, 319] {
            let track = CGRect(x: 0, y: 0, width: width, height: 38)
            let tabs = (0..<4).map { HaloLayout.menuTab($0, count: 4, in: track) }
            #expect(tabs[0].minX == 4 && tabs[3].maxX == width - 4)
            for (left, right) in zip(tabs, tabs.dropFirst()) {
                #expect(left.size == right.size && left.midY == track.midY)
                #expect(left.height == 30 && right.minX - left.maxX == 6)
            }
        }
    }

    @Test func sessionDatesShareOneTrailingEdgeWithoutCoveringTheTitle() {
        for width: CGFloat in [348, 302, 192] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: 36)
            for size: CGFloat in [34, 62.5, 110] {
                let row = HaloLayout.sessionRow(in: bounds, stampWidth: size)
                #expect(row.title.minX == 12 && row.stamp.maxX == width - 12)
                #expect(row.title.midY == bounds.midY && row.stamp.midY == bounds.midY)
                #expect(row.stamp.width >= size && row.title.maxX + 12 == row.stamp.minX)
                #expect(row.title.width > 0)
            }
        }
    }

    @Test func nimbusSharesOneTopCenterAcrossStates() {
        for display in [screen, CGRect(x: 0, y: 64, width: 1800, height: 1066)] {
            let home = HaloLayout.home(in: display)
            #expect(home == CGPoint(x: display.midX, y: display.maxY - 30))
            for mode in [MicMode.idle, .starting, .listening, .working, .alert] {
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
                for mode in [MicMode.idle, .listening, .working, .typing, .typedWork, .reply] {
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
        let icon = CGRect(x: 1300, y: display.maxY, width: 22, height: 24)
        let rows: CGFloat = 47 + 70 * 52
        let page = HaloLayout.menuFrame(below: icon, in: display)
        #expect(page.size == HaloLayout.menuSize && display.contains(page))
        #expect(page.height < rows && page.height - 140 == 56 + 4 * 58)
        #expect(page.maxY == display.maxY - 6 && page.midX == icon.midX)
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

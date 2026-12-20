import AppKit
import Testing
@testable import Agent

struct VisibleReferenceTests {
    typealias Item = VisibleReference.Candidate
    let window = WindowKey(pid: 9, id: 15, bounds: CGRect(x: -900, y: 22, width: 900, height: 650))
    func view() -> Sight {
        Sight(key: window, scale: 2, time: 1, blocks: [], tiles: [5], windows: [window])
    }
    @MainActor @Test func onlySmallHighLevelClickThroughWindowsCanBePointerOverlays() {
        var sprite = WindowKey(pid: 999, id: 21, bounds: CGRect(x: -472, y: 250, width: 28, height: 40), level: 110)
        #expect(sprite.isPointerOverlay(over: window) { _ in window.id })
        #expect(!sprite.isPointerOverlay(over: window) { p in p.x < -460 ? sprite.id : window.id })
        sprite.level = 0
        #expect(!sprite.isPointerOverlay(over: window) { _ in window.id })
    }
}

extension VisibleReferenceTests {
    @Test func redirectNeedsIdentityAndNewMatchingTitle() throws {
        let source = try #require(URL(string: "https://media.example/view?item=1029384756&list=482&extra=9"))
        func confirmed(_ query: String, _ title: String = "Explore the Great Lakes – Film") throws -> Bool {
            let page = try #require(URL(string: "https://media.example/view?" + query))
            return VisibleControls.confirmedRedirect(from: source, to: page, name: "Explore the Great Lakes 12 minutes", oldTitle: "Films", title: title)
        }
        #expect(try confirmed("item=1029384756&list=482"))
        #expect(try !confirmed("item=1029384757&list=482"))
        #expect(try !confirmed("list=482"))
        #expect(try !confirmed("item=1029384756", "Films"))
        #expect(try !confirmed("item=1029384756", "Different media"))
        let changed = try #require(URL(string: source.absoluteString + "&item=9999"))
        #expect(!VisibleControls.reachedLink(source, page: changed))
        #expect(!VisibleControls.reachedLink(source, page: URL(string: "https://media.example.invalid/view?item=1029384756&list=482&extra=9")!))
    }

    @Test func onlyComparableExposedVisualCardsMayBeRanked() throws {
        let boxes = [CGRect(x: -770, y: 110, width: 210, height: 140), CGRect(x: -500, y: 110, width: 210, height: 140)]
        #expect(Perception.repeatedCards(boxes: boxes.reversed(), view: view())?.first?.bounds == boxes[1])
        #expect(Perception.repeatedCards(boxes: boxes + [boxes[1]], view: view()) == nil)
        var hidden = view()
        hidden.windows.insert(WindowKey(pid: 12, id: 24, bounds: boxes[0]), at: 0)
        #expect(Perception.repeatedCards(boxes: boxes, view: hidden) == nil)
        let times = boxes.map { Block(text: "4:27", bounds: CGRect(x: $0.maxX - 68, y: $0.maxY - 30, width: 53, height: 21)) }
        let page = Sight(key: window, scale: 2, time: 30, blocks: times, tiles: [9], windows: [window])
        #expect(Perception.repeatedCards(boxes: boxes, view: page)?.first?.name == "4:27")
    }
    @Test func inspectUnlabeledGridInOffsetRetinaWindow() throws {
        let image = try #require(CGContext(data: nil, width: 1800, height: 1300, bitsPerComponent: 8,
                                         bytesPerRow: 7200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        image.setFillColor(gray: 1, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: 1800, height: 1300))
        image.setFillColor(gray: 0.2, alpha: 1)
        for x in [170, 670, 1170] {
            image.fill(CGRect(x: x, y: 570, width: 400, height: 300))
        }
        let screen = Sight(key: window, scale: 2, time: 2, blocks: [], tiles: [3], image: image.makeImage(), windows: [window])
        let cards = try Perception.pictureCards(in: screen).sorted { $0.center.x < $1.center.x }
        #expect(cards.count == 3)
        let hit = try #require(cards.dropFirst().first)
        #expect(abs(hit.center.x - (-465)) < 3 && abs(hit.center.y - 312) < 3)
    }
}

extension VisibleReferenceTests {
    @Test func toolbarNeedsIndependentInkGapsAndUnambiguousLabels() throws {
        func labels(_ names: [String], gap: Int = 18) throws -> [Block]? {
            let width = 74 * names.count + gap * (names.count - 1)
            let strip = try #require(CGContext(data: nil, width: 2*width, height: 40, bitsPerComponent: 8,
                                               bytesPerRow: 2*width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            strip.setFillColor(gray: 1, alpha: 1)
            let row = Block(text: names.joined(separator: " "), bounds: CGRect(x: -800, y: 78, width: width, height: 20), kind: .pixel)
            let words = names.enumerated().map { i, name in
                let x = (74 + gap)*i
                strip.fill(CGRect(x: 2*x, y: 6, width: 148, height: 28))
                return Block(text: name, bounds: CGRect(x: x-802, y: 76, width: 78, height: 20), kind: .pixel)
            }
            return Perception.navigationLabels(row, words: words, strip: try #require(strip.makeImage()), scale: 2)
        }
        let names = ["Home", "Download", "Guides", "Community", "More"]
        #expect(try labels(names, gap: 5) == nil)
        #expect(try labels(["Home", "About", "Download", "Documentation", "Community"])?.map(\.text) == ["Home", "About", "Download", "Documentation", "Community"])
        #expect(try labels(["OVERVIEW", "DOCS", "ISSUES", "COMMUNITY", "FOUNDATION"])?.map(\.text)[3] == "COMMUNITY")
        #expect(try labels(["Home", "Password", "Guides", "More"])?.count == 4)
        let items = try #require(try labels(names))
        let sight = Sight(key: window, scale: 2, time: 1, blocks: items, tiles: [1], windows: [window])
        var scene = ControlScene()
        scene.addLabels(from: sight)
        #expect(scene.items.first(where: { $0.name == "Guides" })?.center == CGPoint(x: -579, y: 88))
    }
    @Test func opposingSymbolsAndRanksNeedIndependentEvidence() throws {
        let f = ControlSceneTests()
        let item = f.button(1, "")
        let scene = ControlScene(items: [item, f.button(2, "")], cards: f.cards)
        var screen = Screen("Symbols", [])
        screen.sight = try f.sight()
        let context = try AgentContext(goal: "mark the second one", screen: screen, scene: scene, completed: [])
        var verdict = EffectCheck(sourceLabel: "", sourceID: 1, group: 2, dropLabel: nil, spatiallyUnique: true, symbolAgrees: true, kind: "enable")
        let target = context.entries.first
        #expect(context.confirms(verdict, target: target, destination: 0))
        verdict.symbolAgrees = false
        #expect(!context.confirms(verdict, target: target, destination: 0))
        verdict.symbolAgrees = true; verdict.group = 1
        #expect(!context.confirms(verdict, target: target, destination: 0))
        verdict.group = 2; verdict.sourceID = 2
        #expect(!context.confirms(verdict, target: target, destination: 0))
    }
    @Test func mixedScriptHeightsCannotReorderOrSkipCaptionedTiles() throws {
        let ctx = try #require(CGContext(data: nil, width: 900, height: 650, bitsPerComponent: 8,
                                       bytesPerRow: 900, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        var lines = [Block]()
        for i in 0..<6 {
            let x = 170 + i%2*360, y = 100 + i/2*90
            for dx in stride(from: -28, through: 28, by: 7) {
                ctx.fill(CGRect(x: x+dx, y: 650-y-15, width: 3, height: 14))
            }
            let h = i == 1 ? 22 : 14
            lines.append(Block(text: "\(450+i) places", bounds: CGRect(x: x-50-900, y: 22+y+32-h/2, width: 100, height: h)))
            if i != 1 { lines.append(Block(text: "Hill", bounds: CGRect(x: x-30-900, y: 22+y, width: 60, height: 16))) }
        }
        func tiles(_ rows: [Block]) throws -> [Item]? {
            let image = try #require(ctx.makeImage())
            let sight = Sight(key: window, scale: 1, time: 1, blocks: rows, tiles: [1], image: image, windows: [window])
            return Perception.captionedTiles(view: sight)
        }
        let items = try #require(try tiles(lines.reversed()))
        #expect(items.count == 6)
        #expect(items[1].center.x == -370 && items[1].center.y < 170)
        #expect(try tiles(Array(lines.dropFirst())) == nil)
        #expect(try tiles(lines + lines) == nil)
    }
    @Test func stateEvidenceCannotTransferToAnotherControl() {
        let box = CGRect(x: -820, y: 150, width: 100, height: 44)
        let control = Item(role: "AXButton", name: "Star this project along with 1,940 people", bounds: box, state: .toggle(false))
        #expect(control.sameIdentity("Star this project along with 1,941 people"))
        #expect(!control.sameIdentity("Hide this project along with 1,941 people"))
        let slot = Item(role: "AXCheckBox", name: "Channel 12", bounds: box, state: .toggle(false))
        #expect(!slot.sameIdentity("Channel 13"))
    }
}

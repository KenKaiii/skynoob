import Testing
import AppKit
@testable import Agent

struct PerceptionTests {
    @Test func retinaCoordinatesAndOcclusion() {
        let key = WindowKey(pid: 4, id: 7, bounds: CGRect(x: -400, y: 50, width: 400, height: 300))
        let crop = CGRect(x: 0, y: 100, width: 800, height: 400)
        let r = Perception.map(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.25), crop: crop, scale: 2, origin: key.bounds.origin)
        #expect(r == CGRect(x: -300, y: 200, width: 200, height: 50))
        let other = WindowKey(pid: 4, id: 8, bounds: key.bounds)
        let view = Sight(key: key, scale: 2, time: 1, blocks: [Block(text: "Ready", bounds: r, kind: .pixel)], tiles: [])
        #expect(!view.fresh(other, now: 1.1))
        #expect(!view.fresh(key, now: 3))
        #expect(Perception.merge([], view, windows: [other, key]).isEmpty)
        #expect(Perception.merge([], view, windows: [key]).count == 1)
    }
    @MainActor @Test func pixelOnlyText() throws {
        let image = NSImage(size: NSSize(width: 440, height: 160), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("Garden Route" as NSString).draw(at: CGPoint(x: 40, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
            return true
        }
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let key = WindowKey(pid: 5, id: 10, bounds: CGRect(origin: .zero, size: image.size))
        let sight = try Perception.analyze(cg, key: key, time: 0)
        #expect(sight.blocks.first?.text == "Garden Route")
        #expect(sight.blocks.first?.bounds.contains(CGPoint(x: 100, y: 75)) == true)
        let feed = ScreenFeed()
        feed.stop()
        #expect(feed.latest(for: key) == nil)
    }
}

extension PerceptionTests {
    @Test func passiveReadDoesNotAuthorizeClicksThroughOverlays() {
        let box = CGRect(x: 2, y: 5, width: 100, height: 100)
        let window = WindowKey(pid: 1, id: 8, bounds: box)
        let overlay = WindowKey(pid: 2, id: 3, bounds: box)
        let sight = Sight(key: window, scale: 1, time: 1, blocks: [Block(text: "Green tree", bounds: box, kind: .pixel)], tiles: [])
        let windows = [overlay, window]
        #expect(Perception.merge([], sight, windows: windows, readable: { $0 == box }).count == 1)
        #expect(!window.exposed(box, in: windows))
    }
}

extension PerceptionTests {
    @Test func iconWithoutEvidenceIsNotAnAction() throws {
        var screen = Screen("Reader", [Control(1, "button", "Save")])
        screen.pixels = [-1: Block(text: "Share", bounds: .zero, kind: .icon)]
        let context = try AgentContext(goal: "Click star", screen: screen, scene: ControlScene(), completed: [])
        #expect(context.entries.count == 1)
        #expect(throws: PlanningFailure.self) {
            try VisualPlanner.resolve(.init(observation: screen.observation, operation: "navigate", target: -1, outcome: "star", progress: "star"), in: context)
        }
    }
    @Test func iconInvalidationCoversEveryTouchedBand() {
        let key = WindowKey(pid: 2, id: 3, bounds: CGRect(x: -400, y: 50, width: 400, height: 144))
        let view = Sight(key: key, scale: 2, time: 1, blocks: [], tiles: [9, 4, 15])
        #expect(view.fingerprint(for: CGRect(x: -300, y: 90, width: 20, height: 8)) == [9])
        #expect(view.fingerprint(for: CGRect(x: -300, y: 90, width: 20, height: 9)) == [9, 4])
        #expect(view.fingerprint(for: CGRect(x: 0, y: 80, width: 20, height: 10)) == nil)
    }
}

extension PerceptionTests {
    @Test(arguments: [1.0, 1.5, 2.0]) func displayTransform(_ scale: CGFloat) {
        let key = WindowKey(pid: 2, id: 1, bounds: CGRect(x: -800, y: -600, width: 800, height: 600))
        let view = Sight(key: key, scale: scale, time: 10, blocks: [], tiles: [], windows: [key], display: 1)
        let region = CGRect(x: -600, y: -400, width: 200, height: 80)
        #expect(Perception.map(CGRect(x: 0, y: 0, width: 1, height: 1), crop: view.pixels(region), scale: scale, origin: key.bounds.origin) == region)
        #expect(view.owner(at: region.origin) == key)
        #expect(!view.fresh(key, now: 9))
        #expect(!view.fresh(key, now: 12))
        let feed = ScreenFeed()
        feed.stop()
        feed.retarget(key, display: 1)
        #expect(feed.mode == "Screen off")
        #expect(feed.latest(for: key) == nil)
    }
}

extension PerceptionTests {
    @Test func cursorCannotStealTargetOwnership() {
        func window(_ id: CGWindowID, _ layer: CGWindowLevel) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid_t(2), kCGWindowNumber as String: id, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 30, height: 40).dictionaryRepresentation]
        }
        let rows = [window(1, CGWindowLevelForKey(.cursorWindow)), window(2, CGWindowLevelForKey(.popUpMenuWindow)), window(3, 0)]
        #expect(WindowKey.visible(rows).map(\.id) == [2, 3])
    }
}

extension PerceptionTests {
    @Test func contourCandidatesUseScreenSpace() throws {
        let cg = try #require(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 2400,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(gray: 1, alpha: 1); cg.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        cg.setFillColor(gray: 0, alpha: 1)
        cg.fillEllipse(in: CGRect(x: 40, y: 200, width: 100, height: 100))
        cg.setFillColor(NSColor.yellow.cgColor)
        cg.fill(CGRect(x: 420, y: 50, width: 120, height: 100))
        let image = try #require(cg.makeImage())
        let boxes = try Perception.objects(in: image, area: CGRect(x: -300, y: 30, width: 300, height: 200))
        #expect(boxes.count == 2)
        #expect(boxes.first?.contains(CGPoint(x: -255, y: 105)) == true)
        #expect(boxes.last?.contains(CGPoint(x: -60, y: 180)) == true)
    }
}

extension PerceptionTests {
    @MainActor @Test func partialOverlayRequiresExactPointHit() {
        let window = WindowKey(pid: 1, id: 3, bounds: CGRect(x: 0, y: 0, width: 600, height: 520))
        let overlay = WindowKey(pid: 9, id: 5, bounds: CGRect(x: 140, y: 0, width: 360, height: 55))
        let first = Block(text: "Spring", bounds: CGRect(x: 160, y: 21, width: 60, height: 15))
        let second = Block(text: "Fall", bounds: CGRect(x: 260, y: 21, width: 40, height: 15))
        var view = Sight(key: window, scale: 2, time: 1, blocks: [first, second], tiles: [], windows: [overlay, window])
        #expect(view.owner(at: first.center) == overlay)
        view.labelHits = view.confirmedLabelHits { $0 == first.center ? window.id : overlay.id }
        #expect(view.owner(at: first.center) == window)
        #expect(view.owner(at: second.center) == overlay)
        #expect(view.owner(at: CGPoint(x: first.center.x+1, y: first.center.y)) == overlay)
    }
}

extension PerceptionTests {
    @Test func hoverPaddingDoesNotAuthorizeATranslatedLabel() {
        let box = CGRect(x: 720, y: 131, width: 91, height: 22)
        let p = CGPoint(x: box.midX, y: box.midY)
        let tight = CGRect(x: 719, y: 134, width: 79, height: 15)
        #expect(Sight.sameLabelBounds(box, tight, at: p))
        #expect(!Sight.sameLabelBounds(box, box.offsetBy(dx: 7, dy: 0), at: p))
        #expect(!Sight.sameLabelBounds(box, tight.offsetBy(dx: -10, dy: 0), at: p))
        #expect(!Sight.sameLabelBounds(box, tight, at: CGPoint(x: 807, y: 140)))
    }
}

extension PerceptionTests {
    @MainActor @Test func modalOverOtherOptionsBlocksInferenceButClickThroughOverlayDoesNot() {
        let target = WindowKey(pid: 1, id: 5, bounds: CGRect(x: 0, y: 0, width: 650, height: 410))
        let modal = WindowKey(pid: 2, id: 6, bounds: CGRect(x: 130, y: -70, width: 310, height: 200))
        let frame = Sight(key: target, scale: 2, time: 1, blocks: [], tiles: [], windows: [modal, target])
        #expect(frame.owner(at: CGPoint(x: 570, y: 40)) == target)
        #expect(frame.hasObstruction { modal.bounds.contains($0) ? modal.id : target.id })
        #expect(!frame.hasObstruction { _ in target.id })
    }
}

extension PerceptionTests {
    @Test func sharingScopeFollowsForegroundProcessButNotAnotherDisplayOrWindow() {
        let bounds = CGRect(x: -1600, y: 0, width: 1600, height: 900)
        let scope = DisplayScope(id: 7, bounds: bounds)
        for pid: pid_t in [1, 2] {
            let key = WindowKey(pid: pid, id: 7, bounds: bounds)
            #expect(scope.permits(key, display: 7))
            #expect(!scope.permits(key, display: nil))
            #expect(!scope.permits(key, display: 8))
            #expect(!scope.permits(WindowKey(pid: pid, id: 8, bounds: bounds), display: 7))
            #expect(!scope.permits(WindowKey(pid: pid, id: 7, bounds: bounds.offsetBy(dx: 1600, dy: 0)), display: 7))
        }
    }
}

extension PerceptionTests {
    @MainActor @Test func floatingDisplayPanelOnlyOccludesItsOwnRegion() {
        let screen = WindowKey(pid: 2, id: 7, bounds: CGRect(x: 0, y: 0, width: 1400, height: 900))
        let front = WindowKey(pid: 2, id: 10, bounds: CGRect(x: 0, y: 35, width: 1400, height: 840))
        let panel = WindowKey(pid: 3, id: 11, bounds: CGRect(x: 550, y: 0, width: 360, height: 120), level: 100)
        let row = Block(text: "Library", bounds: CGRect(x: 665, y: 58, width: 70, height: 18))
        let frame = Sight(key: screen, scale: 2, time: 1, blocks: [row], tiles: [], windows: [panel, front], display: 7)
        #expect(!frame.hasObstruction { _ in panel.id })
        #expect(frame.owner(at: row.center) == panel)
        let target = ControlScene.Item(role: "visualLabel", name: row.text, bounds: row.bounds)
        #expect(!ControlScene(items: [target]).exposes(target, in: frame))
        var modal = frame
        modal.windows[0].level = 0
        #expect(modal.hasObstruction { _ in panel.id })
    }
}

extension PerceptionTests {
    @Test func identicalTranslucentFramesDoNotAccumulateOpacity() throws {
        let context = try #require(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 80,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 0.55)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let before = try #require(context.makeImage())
        #expect(Perception.samePixels(before, before))
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        let after = try #require(context.makeImage())
        #expect(!Perception.samePixels(before, after))
    }
}

extension PerceptionTests {
    @Test(arguments: [1, 2]) func integralCropAndIndependentResize(_ scale: Int) throws {
        func image(_ w: Int, _ h: Int) throws -> CGImage {
            try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.makeImage())
        }
        let key = WindowKey(pid: 31, id: 2, bounds: CGRect(x: -400.25, y: 20.75, width: 400, height: 300))
        let owner = WindowKey(pid: 31, id: 5, bounds: CGRect(x: -350.2, y: 40.5, width: 200, height: 120))
        var view = Sight(key: key, scale: CGFloat(scale), time: 3, blocks: [], tiles: [], image: try image(400*scale, 300*scale), windows: [owner], display: 2)
        let frame = try PictureFrame(view, observation: UUID(), presented: image(101, 61))
        let point = try frame.map(.init(x: 50, y: 30, support: "mark"))
        let expected = scale == 1 ? CGRect(x: 49, y: 19, width: 202, height: 122) : CGRect(x: 98, y: 38, width: 403, height: 243)
        #expect(frame.crop == expected)
        #expect(point == (scale == 1 ? CGPoint(x: -250.25, y: 100.75) : CGPoint(x: -250.5, y: 100.5)))
        for (x, y) in [(-1, 30), (101, 30), (40, 61), (40, Int.min)] {
            #expect(throws: PlanningFailure.self) { try frame.map(.init(x: x, y: y, support: "mark")) }
        }
        view.generation += 1
        #expect(!frame.matches(view))
    }
}

extension PerceptionTests {
    @Test func thinOverlayBetweenDragSamples() throws {
        var view = try #require(VisualDesktopTests().screen().sight)
        let cover = WindowKey(pid: 45, id: 3, bounds: CGRect(x: 87, y: 25, width: 1, height: 48))
        view.windows.insert(cover, at: 0)
        #expect(!view.clearPath(from: .init(x: 20, y: 50), to: .init(x: 380, y: 50), in: view.key))
        #expect(view.clearPath(from: .init(x: 20, y: 50), to: .init(x: 380, y: 290), in: view.key))
    }
}

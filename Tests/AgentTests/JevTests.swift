import AppKit
import Synchronization
import Testing
@testable import Agent

private func decision(_ operation: String, target: String = "id1", effect: String? = nil,
                      visible: Double = 1, left: Double = 0.1, finished: Double = 0, drop: Bool = false) throws -> Data {
    func choice(_ value: String) -> [String: Any] { ["type": "choice", "choice": value, "confidence": 0.99] }
    func probability(_ value: Double) -> [String: Any] { ["type": "noul", "noul": value] }
    var answers: [String: Any] = ["action": choice(operation), "effect": choice(effect ?? operation),
        "visible": probability(visible), "finished": probability(finished),
        "target": choice(target), "destination": choice("id2"), "site": choice("site0"), "total": choice("n2"),
        "source": ["type": "box", "confidence": 0.98, "box": ["left": left, "right": 0.2, "top": 0.2, "bottom": 0.4]]]
    if drop { answers["drop"] = ["type": "box", "confidence": 0.98, "box": ["left": 0.7, "right": 0.8, "top": 0.2, "bottom": 0.4]] }
    return try JSONSerialization.data(withJSONObject: ["answers": answers])
}

struct JevTests {
    static let items = [ControlScene.Item(role: "AXButton", name: "Index", bounds: CGRect(x: 20, y: 50, width: 140, height: 90)),
                        ControlScene.Item(role: "AXButton", name: "Help", bounds: CGRect(x: 240, y: 50, width: 120, height: 90))]
    static let inventory: ControlScene.Read = { _ in .init(items: items) }

    @Test func optInBeforeTransport() async throws {
        #expect(throws: Issue.self) { try Planner.jevForSession(openRouterKey: "") }
        #expect(Planner().visualModel is LocalAgentModel)
        let model = JevModel { _ in Issue.record("Unexpected upload"); throw JevFailure.connection }
        let planner = Planner(model: model, inventory: Self.inventory)
        try await planner.prepare()
        let page = try VisualDesktopTests().screen()
        #expect(try await planner.next("open", screen: page, final: false) == [.clarify])
    }

    @Test func sensitiveLookingScreensAndRequestsStillReachTheModel() async throws {
        var page = try VisualDesktopTests().screen()
        page.sight?.title = "Enter your password"
        let sent = Mutex([String]())
        let inventory: ControlScene.Read = { _ in .init(items: [
            .init(role: "AXButton", name: "Private key marker", bounds: CGRect(x: 20, y: 50, width: 140, height: 90))
        ]) }
        let planner = Planner(model: JevModel { data in
            sent.withLock { $0.append(String(decoding: data, as: UTF8.self)) }
            return try decision("navigate")
        }, inventory: inventory)
        for goal in ["Read the password", "API key: sample", "verification code", "Use 1234567890123456"] {
            guard case .interact(let step) = try await planner.next(goal, screen: page).first else { Issue.record("No step for \(goal)"); continue }
            #expect(Authorization.decide(step, request: goal, screen: page, final: true) == .automatic)
        }
        let bodies = sent.withLock { $0 }
        #expect(bodies.count == 4 && bodies.allSatisfy { $0.contains("Private key marker") && $0.contains("image_url") })
    }

    @Test func singleRequestAndNoSubstitution() async throws {
        var page = try VisualDesktopTests().screen()
        page.memory.clarification = "Choose a section"
        page.applications = [InstalledApp(name: "UnrelatedApplication", url: URL(fileURLWithPath: "/Fixture/Example"))]
        let calls = Mutex(0)
        let planner = Planner(model: JevModel { data in
            calls.withLock { $0 += 1 }
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(request["model"] as? String == "typesafe/jev-1.16")
            let state = try #require(request["state"] as? [Any])
            #expect(state.count == 2)
            let text = try #require(state.first as? String)
            #expect(text.contains("Index, not Help")); #expect(text.contains("Choose a section"))
            #expect(text.contains("verifiedThisTurn")); #expect(!text.contains("UnrelatedApplication"))
            return try decision("navigate")
        }, inventory: Self.inventory)
        guard case .interact(let step) = try await planner.next("Index, not Help", screen: page).first else {
            Issue.record("Expected point"); return
        }
        #expect(calls.withLock { $0 } == 1)
        #expect(step.point == CGPoint(x: 60.5, y: 90.5)); #expect(step.assessed == .navigate)
        #expect(Authorization.decide(step, request: "Index, not Help", screen: page, final: true) == .automatic)
        page.observation = UUID()
        #expect(Authorization.decide(step, request: "Index, not Help", screen: page, final: true) == .blocked)
    }

    @Test func smallWindowUsesProviderMinimum() async throws {
        let key = WindowKey(pid: 2, id: 3, bounds: CGRect(x: 0, y: 0, width: 520, height: 260))
        let canvas = try #require(CGContext(data: nil, width: 520, height: 260, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        var page = Screen("Trial", [])
        page.key = key
        page.sight = Sight(key: key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [],
                           image: canvas.makeImage(), windows: [key], display: 3)
        let planner = Planner(model: JevModel { data in
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require(request["state"] as? [Any])
            let text = try #require(state.first as? String)
            #expect(text.contains(#""imageWidth":560"#) && text.contains(#""imageHeight":280"#))
            return try decision("navigate")
        }, inventory: Self.inventory)
        guard case .interact(let step) = try await planner.next("Index", screen: page).first else {
            Issue.record("Expected point"); return
        }
        #expect(step.point == CGPoint(x: 78.5, y: 78.5))
    }

    @Test func resizedRetinaDragAndComparison() async throws {
        let display = WindowKey(pid: 2, id: 3, bounds: CGRect(x: -1800, y: 20, width: 1800, height: 1100))
        let window = WindowKey(pid: 2, id: 4, bounds: CGRect(x: -1700, y: 100, width: 1568, height: 900))
        let canvas = try #require(CGContext(data: nil, width: 3600, height: 2200, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let view = Sight(key: display, scale: 2, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [],
                         image: canvas.makeImage(), windows: [window], display: 3)
        var page = Screen("Trial", [])
        page.key = display; page.sight = view
        let model = JevModel { data in
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require(request["state"] as? [Any])
            let text = try #require(state.first as? String)
            for part in state.dropFirst() {
                let item = try #require(part as? [String: Any])
                let image = try #require(item["image_url"] as? [String: String])
                let url = try #require(image["url"])
                let bytes = try #require(Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))))
                let png = try #require(NSBitmapImageRep(data: bytes))
                #expect(png.pixelsWide == 1568 && png.pixelsHigh == 900)
            }
            if state.count == 3 {
                #expect(text.contains("Picture 1568x900 from top left, source pixel 235,270. Drop pixel 1176,270."))
                return Data(#"{"answers":{"changed":{"type":"noul","noul":0}}}"#.utf8)
            }
            #expect(state.count == 2)
            #expect(text.contains(#""imageWidth":1568"#) && text.contains(#""imageHeight":900"#))
            let questions = try #require(request["questions"] as? [String: [String: Any]])
            let targets = try #require(questions["target"]?["criteria"] as? [String: String])
            #expect(targets["id1"]?.contains("@200,240 80x60") == true)
            return try decision("drag", drop: true)
        }
        let planner = Planner(model: model, inventory: { _ in .init(items: [
            .init(role: "AXButton", name: "Start", bounds: CGRect(x: -1500, y: 340, width: 80, height: 60)),
            .init(role: "AXButton", name: "End", bounds: CGRect(x: -560, y: 340, width: 80, height: 60))
        ]) })
        guard case .interact(let step) = try await planner.next("move", screen: page).first else {
            Issue.record("Expected drag"); return
        }
        #expect(step.point == CGPoint(x: -1464.75, y: 370.25))
        #expect(step.input == .drag(CGPoint(x: -523.75, y: 370.25)))
        #expect(step.direct?.frame.width == 3136)
        let crop = try #require(view.crop(view.activeRegion))
        _ = try await model.compare(before: crop, after: crop, step: step)
    }

    @Test func rejectsDisagreementOrMissing() async throws {
        let page = try VisualDesktopTests().screen()
        for response in try [decision("navigate", target: "id2"), decision("navigate", effect: "menu"), decision("drag", visible: 0.4)] {
            let planner = Planner(model: JevModel { _ in response }, inventory: Self.inventory)
            #expect(try await planner.next("Select", screen: page) == [.clarify])
        }
        for response in try [decision("navigate", left: -0.1), decision("drag"), decision("submit"),
                             decision("complete", finished: 1), Data("{}".utf8)] {
            let planner = Planner(model: JevModel { _ in response }, inventory: Self.inventory)
            await #expect(throws: (any Error).self) { try await planner.next("Select", screen: page) }
        }
        let offline = Planner(model: JevModel { _ in throw URLError(.timedOut) }, inventory: Self.inventory)
        await #expect(throws: JevFailure.connection) { try await offline.next("Select", screen: page) }
    }

    @Test func dragEndpointsAndExplicitDestination() async throws {
        let page = try VisualDesktopTests().screen()
        let drag = Planner(model: JevModel { _ in try decision("drag", drop: true) }, inventory: Self.inventory)
        guard case .interact(let step) = try await drag.next("move", screen: page).first else { Issue.record("Expected drag");return }
        #expect(step.input == .drag(CGPoint(x: 300.5, y: 90.5)))
        #expect(Authorization.decide(step, request: "move", screen: page, final: true) == .automatic)
        let visit = Planner(model: JevModel { _ in try decision("visit") }, inventory: Self.inventory)
        #expect(try await visit.next("Go to example.org", screen: page) == [.visit(URL(string: "https://example.org/")!)])
        await #expect(throws: PlanningFailure.self) { try await visit.next("Go there", screen: page) }
    }

    @MainActor @Test(arguments: [true, false]) func verifiedLoop(_ changed: Bool) async throws {
        let base = try #require(VisualDesktopTests().screen().sight)
        let canvas = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        canvas.setFillColor(gray: 1, alpha: 1); canvas.fill(CGRect(x: 46, y: 192, width: 50, height: 40))
        let after = try #require(canvas.makeImage())
        let posts = Mutex([CGPoint]()), calls = Mutex(0)
        let model = JevModel { data in
            let index = calls.withLock { n in n += 1; return n }
            if index == 1 { return try decision("navigate") }
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require(payload["state"] as? [Any])
            if index == 2 {
                #expect(state.count == 3)
                return Data("{\"answers\":{\"changed\":{\"type\":\"noul\",\"noul\":\(changed ? 1 : 0)}}}".utf8)
            }
            #expect(state.count == 2); #expect((state.first as? String)?.contains("Verified change") == true)
            return try decision("complete", finished: 1)
        }
        let driver = VisualDesktop(io: .init(read: {
            Sight(key: base.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: [], tiles: [],
                  image: posts.withLock { $0.isEmpty } ? base.image : after, windows: base.windows)
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, _ in
            if event.type == .leftMouseUp { posts.withLock { $0.append(event.location) } }
        }, inventory: Self.inventory, current: { _ in true }), model: model)
        let loop = Loop(driver: driver, planner: Planner(model: model, inventory: Self.inventory), stability: .zero, continuous: true) { _ in }
        defer { loop.cancel() }
        loop.ingest(.init(range: 1..<2, words: [.init(start: 1, end: 2, text: "Select Index", final: true)]))
        await loop.idle()
        #expect(posts.withLock { $0 } == [CGPoint(x: 60.5, y: 90.5)])
        #expect(calls.withLock { $0 } == (changed ? 3 : 2))
        #expect(loop.samples.count == (changed ? 1 : 0))
    }

    @MainActor @Test func namedSiteClarifiesThenReusesVerifiedVisit() async throws {
        let base = try #require(VisualDesktopTests().screen().sight)
        let opened = Mutex([URL]()), calls = Mutex(0)
        let browser = URL(fileURLWithPath: "/Fixture/Browser")
        let url = try #require(URL(string: "https://example.org/"))
        let model = JevModel { data in
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require(request["state"] as? [Any])
            let text = try #require(state.first as? String)
            let questions = try #require(request["questions"] as? [String: [String: Any]])
            let ops = try #require(questions["action"]?["criteria"] as? [String: String])
            let index = calls.withLock { n in n += 1; return n }
            switch index {
            case 1:
                #expect(ops["visit"] == nil && ops["clarifySite"] == nil && ops["clarify"] != nil && questions["site"] == nil)
                return try decision("clarify")
            case 2, 4:
                let sites = try #require(questions["site"]?["criteria"] as? [String: String])
                #expect(sites["site0"] == "example.org" && ops["visit"] != nil)
                if index == 2 { #expect(text.contains(#""clarificationOf":"Go to Example""#)) }
                return try decision("visit")
            default:
                let payload = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
                let receipts = try #require(payload["verifiedThisTurn"] as? [String])
                #expect(receipts.count == 1 && receipts[0].contains("https://example.org/"))
                return try decision("complete", finished: 1)
            }
        }
        let driver = VisualDesktop(io: .init(read: {
            let labels: [Block] = opened.withLock { $0.isEmpty } ? [] : [
                Block(text: "example.org", bounds: CGRect(x: 70, y: 25, width: 140, height: 22))
            ]
            return Sight(key: base.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: labels,
                         tiles: [], image: base.image, windows: base.windows)
        }, matches: { _, _, _ in false }, safe: { _, _ in false }, post: { _, _ in Issue.record("Unexpected input") },
        inventory: Self.inventory, open: { destination in opened.withLock { $0.append(destination) }; return browser },
        application: { _ in browser }), model: model)
        let loop = Loop(driver: driver, planner: Planner(model: model, inventory: Self.inventory), stability: .zero,
                        continuous: true) { _ in }
        defer { loop.cancel() }
        for (n, text) in ["Go to Example", "example dot org", "Go to Example"].enumerated() {
            let start = Double(2*n+1)
            loop.ingest(.init(range: start..<(start+1), words: [.init(start: start, end: start+1, text: text, final: true)]))
            await loop.idle()
            if n == 0 { #expect(loop.progress == "Target unclear · please clarify") }
            #expect(opened.withLock { $0 } == Array(repeating: url, count: n))
            #expect(loop.samples.count == n)
        }
    }

    @Test func siteMetadataOnlyOffersUniqueCandidates() {
        let hosts: Set<String> = ["example.org", "photos.test", "other.net", "broken.local"]
        #expect(Navigation.sites(in: "Go to Example", verified: [], catalog: hosts) == ["example.org"])
        #expect(Navigation.sites(in: "Open Photos", verified: [], catalog: hosts) == ["photos.test"])
        #expect(Navigation.sites(in: "Open unknown.net", verified: [], catalog: hosts) == ["unknown.net"])
        for name in ["Go to Example", "Go to notexample", "Go to broken", "Go to Example or Photos"] {
            #expect(Navigation.sites(in: name, verified: ["example.com"], catalog: hosts).isEmpty)
        }
        #expect(Navigation.sites(in: "Go to Example", verified: [], catalog: []).isEmpty)
    }

    @MainActor @Test(arguments: ["changing", "challenge", "generation", "redirect", "click"])
    func changingScreenDuringDecision(_ mode: String) async throws {
        let base = try #require(VisualDesktopTests().screen().sight)
        let opened = Mutex([URL]()), count = Mutex(0), reads = Mutex(0), events = Mutex([TurnTrace.Event]())
        let browser = URL(fileURLWithPath: "/Fixture/Browser")
        let url = try #require(URL(string: "https://example.org/"))
        let model = JevModel { _ in
            let call = count.withLock { n in n += 1; return n }
            if mode == "click" { return try decision("navigate") }
            if opened.withLock({ $0.isEmpty }) { return try decision("visit") }
            #expect(call == 2)
            return try decision("complete", finished: 1)
        }
        let driver = VisualDesktop(io: .init(read: {
            let n = reads.withLock { value in value += 1; return value }
            let stage = count.withLock { $0 }
            let label = mode == "challenge" && stage > 0 ? "Verify you are human" : "Counter \(n)"
            var blocks = [Block(text: label, bounds: CGRect(x: 60, y: 230, width: 150, height: 20))]
            if !opened.withLock({ $0.isEmpty }) {
                let address = mode == "redirect" && stage == 2 ? "example.org.evil.test" : "example.org"
                blocks.append(Block(text: address, bounds: CGRect(x: 70, y: 25, width: 140, height: 22)))
            }
            return Sight(key: base.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: blocks,
                         tiles: [], image: base.image, windows: base.windows, generation: mode == "generation" ? n : 0)
        }, matches: { _, _, _ in false }, safe: { _, _ in false }, post: { _, _ in Issue.record("Unexpected input") },
        inventory: Self.inventory, open: { destination in opened.withLock { $0.append(destination) }; return browser },
        application: { _ in browser }), model: model)
        let loop = Loop(driver: driver, planner: Planner(model: model, inventory: Self.inventory), stability: .zero,
                        continuous: true) { _ in }
        defer { loop.cancel() }
        let text = mode == "click" ? "Select Index" : "Go to example.org"
        TurnTrace.$sink.withValue({ event in events.withLock { $0.append(event) } }, operation: {
            loop.ingest(.init(range: 1..<2, words: [.init(start: 1, end: 2, text: text, final: true)]))
        })
        await loop.idle()
        let shouldOpen = mode == "changing" || mode == "challenge" || mode == "redirect"
        #expect(opened.withLock { $0 } == (shouldOpen ? [url] : []))
        #expect(loop.samples.count == (mode == "changing" || mode == "challenge" ? 1 : 0))
        let trace = events.withLock { $0 }
        #expect(trace.filter { $0.stage == .dispatch }.count == (shouldOpen ? 1 : 0))
        if !shouldOpen { #expect(trace.contains { $0.reason == (mode == "click" ? "observation" : "navigation") }) }
    }

    @Test func websiteProvenance() async throws {
        var page = try VisualDesktopTests().screen()
        let url = try #require(URL(string: "https://example.org/"))
        #expect(throws: Authorization.Reason.target) {
            try Authorization.require(.visit(url), on: page, request: "Go to Example")
        }
        let capitalized = try #require(URL(string: "https://Example.org/"))
        #expect(Navigation.reached(url, destination: capitalized))
        #expect(!Navigation.reached(URL(string: "https://example.org.evil.org/")!, destination: capitalized))
        page.memory.verifiedSites = ["example.org"]
        for request in ["notexample", "example.com", "example.org/private", "example@other.org", "http://example.org", "example dot org dot other", "example dot org/private"] {
            #expect(throws: Authorization.Reason.target) {
                try Authorization.require(.visit(url), on: page, request: request)
            }
        }
        page.memory.verifiedSites.insert("example.com")
        #expect(throws: Authorization.Reason.target) {
            try Authorization.require(.visit(url), on: page, request: "Go to Example")
        }
    }

    @MainActor @Test func browserReceiptThenContinueWithoutReopening() async throws {
        let base = try #require(VisualDesktopTests().screen().sight)
        let browser = URL(fileURLWithPath: "/Fixture/Browser")
        let url = try #require(URL(string: "https://example.org/"))
        let opens = Mutex([URL]()), wheels = Mutex([Int64]()), calls = Mutex(0)
        let goal = "Open example.org and scroll down"
        let model = JevModel { data in
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let state = try #require(request["state"] as? [Any])
            let text = try #require(state.first as? String)
            let payload = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            #expect(payload["userRequest"] as? String == goal)
            let steps = try #require(payload["verifiedThisTurn"] as? [String])
            let index = calls.withLock { n in n += 1; return n }
            #expect(steps.count == index - 1)
            if index == 1 { return try decision("visit") }
            if index == 2 {
                let questions = try #require(request["questions"] as? [String: [String: Any]])
                let ops = try #require(questions["action"]?["criteria"] as? [String: String])
                #expect(ops["clarifySite"] == nil && ops["visit"] == nil && ops["down"] != nil)
                #expect(payload["browserVisit"] != nil && payload["webPageVisible"] as? Bool == true)
                return try decision("down")
            }
            return try decision("complete", finished: 1)
        }
        let driver = VisualDesktop(io: .init(read: {
            let y = wheels.withLock { $0.isEmpty } ? 165 : 125
            let blocks = [Block(text: "First", bounds: CGRect(x: 110, y: y, width: 90, height: 18)),
                          Block(text: "Next", bounds: CGRect(x: 110, y: y+42, width: 90, height: 18))]
            return Sight(key: base.key, scale: 1, time: ProcessInfo.processInfo.systemUptime, blocks: blocks,
                         tiles: [], image: base.image, windows: base.windows)
        }, matches: { _, _, _ in true }, safe: { _, _ in true }, post: { event, _ in
            if event.type == .scrollWheel { wheels.withLock { $0.append(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) } }
            else { #expect(event.type == .mouseMoved) }
        }, inventory: Self.inventory, open: { target in opens.withLock { $0.append(target) }; return browser },
        application: { _ in browser }, document: { _ in opens.withLock { $0.isEmpty ? nil : url } }), model: model)
        let loop = Loop(driver: driver, planner: Planner(model: model, inventory: Self.inventory), stability: .zero, continuous: true) { _ in }
        defer { loop.cancel() }
        loop.ingest(.init(range: 1..<2, words: [.init(start: 1, end: 2, text: goal, final: true)]))
        await loop.idle()
        #expect(opens.withLock { $0 } == [url])
        #expect(wheels.withLock { $0.count == 1 && $0[0] < 0 })
        #expect(calls.withLock { $0 } == 3)
        #expect(loop.samples.count == 1)
        var conflict = base
        conflict.browserDocument = URL(string: "https://example.org.evil.test/")
        #expect(!conflict.showsAddress(url))
    }

    @Test func cancellationDropsLateDecision() async throws {
        let page = try VisualDesktopTests().screen()
        let signal = AsyncStream.makeStream(of: Bool.self)
        let planner = Planner(model: JevModel { _ in
            signal.continuation.yield(true)
            try? await Task.sleep(for: .seconds(2))
            return try decision("navigate")
        }, inventory: Self.inventory)
        let task = Task { try await planner.next("Choose", screen: page) }
        for await _ in signal.stream { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

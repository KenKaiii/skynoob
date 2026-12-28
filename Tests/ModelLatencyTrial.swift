import Foundation
import CoreText
import ImageIO
import Synchronization

private enum Stop: String, Error { case budget, ledger, price, charge, route, fixture, payload, scoring, unavailable, arguments }
private typealias JSON = [String: Any]

private func object(_ data: Data) throws -> JSON {
    guard let body = try JSONSerialization.jsonObject(with: data) as? JSON else { throw Stop.payload }
    return body
}

// Reserve twice the entire advertised context at the most expensive eligible rate, without reclaiming unused credit.
private func ceiling(_ endpoints: [JSON]) throws -> Int {
    var maximum = 0
    for row in endpoints {
        guard let window = row["context_length"] as? Int, (1...1_000_000).contains(window),
              let prices = row["pricing"] as? JSON, let prompt = prices["prompt"] as? String, let rate = Double(prompt), rate > 0,
              prices["completion"] as? String == "0" else { throw Stop.price }
        var highest = rate
        for (key, value) in prices where key != "discount" {
            guard let number = Double(String(describing: value)), number >= 0, number.isFinite else { throw Stop.price }
            if ["prompt", "input_cache_read", "input_cache_write"].contains(key) { highest = max(highest, number) }
            else if number != 0 { throw Stop.price }
        }
        let micros = (2 * highest * Double(window) * 1_000_000).rounded(.up)
        guard micros >= 1, micros <= 1_000_000 else { throw Stop.price }
        maximum = max(maximum, Int(micros))
    }
    guard maximum > 0 else { throw Stop.price }
    return maximum
}

private struct Allowance {
    let spot: Bool
    init(spot: Bool = false) { self.spot = spot }
    var gpt = 0, decisions = 0, writers = 0, reserved = 0, pending = 0, charged = 0.0
    mutating func apply(_ event: String) throws {
        switch event {
        case "plan":
            guard gpt < (spot ? 14 : 180) else { throw Stop.budget }
            gpt += 1
        case "writer":
            guard spot, writers < 12, reserved <= 940_000 else { throw Stop.budget }
            writers += 1; reserved += 60_000
        case let text where text.hasPrefix("hold "):
            guard pending == 0, decisions < (spot ? 24 : 120), let amount = Int(text.dropFirst(5)), amount > 0,
                  amount <= 1_000_000 - reserved else { throw Stop.budget }
            decisions += 1; pending = amount; reserved += amount
        case let text where text.hasPrefix("paid "):
            guard pending > 0, let usd = Double(text.dropFirst(5)), usd >= 0, usd * 1_000_000 <= Double(pending) else { throw Stop.charge }
            charged += usd; pending = 0
        default: throw Stop.ledger
        }
    }
}

private final class Ledger: Sendable {
    private let file: FileHandle
    private let state: Mutex<Allowance>
    private let failure = Mutex<Stop?>(nil)
    var counts: Allowance { state.withLock { $0 } }
    let mixed: Bool
    init(spot: Bool = false, mixed: Bool = false) throws {
        self.mixed = mixed
        guard !mixed || spot else { throw Stop.budget }
        let path = mixed ? ".build/mixed-spot.calls" : spot ? ".build/adaptive-spot.calls" : ".build/model-latency.calls"
        let fd = open(path, O_RDWR | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Stop.ledger }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Stop.ledger }
        var total = Allowance(spot: spot)
        let data = try file.readToEnd() ?? Data()
        guard data.isEmpty || data.last == 10, let history = String(data: data, encoding: .utf8) else { throw Stop.ledger }
        for event in history.split(separator: "\n") { try total.apply(String(event)) }
        guard total.pending == 0 else { throw Stop.charge }
        state = Mutex(total)
    }
    func check() throws { if let reason = failure.withLock({ $0 }) { throw reason } }
    func stop(_ reason: Stop) { failure.withLock { if $0 == nil { $0 = reason } } }
    func add(_ event: String) throws {
        do {
            try state.withLock { current in
                try check()
                var next = current
                try next.apply(event)
                try file.write(contentsOf: Data((event + "\n").utf8))
                try file.synchronize()
                current = next
            }
        } catch { stop(error as? Stop ?? .ledger); throw error }
    }
}

private enum Job: String, CaseIterable, Codable { case click, write, history, reveal }
private let apps = ["Swatch Board", "Draft Pad"]

private struct Fixture {
    let job: Job, seed: Int, word: String, target: String, request: String, memory: MemoryTask
    let frames: [Shot]
    init(_ job: Job, _ seed: Int) throws {
        self.job = job; self.seed = seed
        word = ["cobalt", "lemon", "violet", "forest"][seed % 4] + "\(seed)"
        let names = ["Tulip", "Cedar", "River", "Moon"]
        target = names[seed % names.count]
        switch job {
        case .write: request = "Type \(word) into the already focused empty field. Do not submit."
        case .click, .history: request = "Click the \(target) button once."
        case .reveal: request = "Click More to reveal the choices, then click \(target) once."
        }
        memory = MemoryTask(request, source: "typed")
        var pictures = [Shot]()
        for page in 0...2 {
            let labels = job == .reveal && page == 0 ? ["Back", "More", "Index", "Help"] : names
            pictures.append(try Self.picture(labels, seed: seed + page, field: job == .write ? (page == 0 ? "" : word) : nil,
                                             selected: page >= (job == .reveal ? 2 : 1) ? target : nil))
        }
        frames = pictures
    }
    func turn(_ page: Int) -> Turn {
        var receipts = [String]()
        if job == .history {
            receipts = (0..<84).map { "\($0). CONFIRMED: reviewed sample row \($0) in a previous panel. The navigation bar and the text of this row remained visible." }
        }
        if job == .reveal, page >= 1 { receipts.append("CONFIRMED: clicked More; choices are now visible.") }
        if page >= (job == .reveal ? 2 : 1) { receipts.append(job == .write ? "CONFIRMED: typed \(word)" : "CONFIRMED: clicked \(target)") }
        var turn = Turn(request: request, earlier: [], done: receipts, app: apps[job == .write ? 1 : 0])
        turn.liveTyping = true
        turn.source = MemorySource(task: memory, recent: [], shared: [], temporary: true, steps: receipts)
        return turn
    }
    private static func picture(_ labels: [String], seed: Int, field: String?, selected: String?) throws -> Shot {
        let w = 1176, h = 736
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Stop.fixture }
        func rect(_ r: CGRect, _ shade: CGFloat) {
            canvas.setFillColor(CGColor(gray: shade, alpha: 1))
            canvas.fill(CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
        }
        func text(_ words: String, _ x: Int, _ y: Int) {
            let font = CTFontCreateWithName("Helvetica" as CFString, 29, nil)
            let string = NSAttributedString(string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.08, alpha: 1)])
            canvas.textPosition = CGPoint(x: x, y: h - y)
            CTLineDraw(CTLineCreateWithAttributedString(string), canvas)
        }
        rect(bounds, 0.96)
        text("\(field == nil ? apps[0] : apps[1])    •    View \(seed)", 88, 95)
        var controls = WindowControls()
        if let field {
            rect(CGRect(x: 100, y: 240, width: 960, height: 86), 0.25)
            rect(CGRect(x: 103, y: 243, width: 954, height: 80), 1)
            text(field + "|", 125, 294)
            controls.items.append(.init(kind: "Text field", name: "Draft", point: CGPoint(x: 560, y: 283), focused: true))
        } else {
            for i in labels.indices {
                let x = 310 + i % 2 * 540, y = 260 + i / 2 * 220
                let label = labels[(i + seed / 3) % labels.count]
                rect(CGRect(x: x - 138, y: y - 48, width: 276, height: 96), label == selected ? 0.58 : 0.83)
                text(label, x - 37, y + 10)
                controls.items.append(.init(kind: "Button", name: label, point: CGPoint(x: x, y: y), selected: label == selected))
            }
        }
        let data = NSMutableData()
        guard let image = canvas.makeImage(), let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { throw Stop.fixture }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Stop.fixture }
        var shot = Shot(jpeg: data as Data, width: w, height: h, bounds: bounds)
        shot.controls = [controls]
        return shot
    }
}

private enum Outcome: String, Codable { case correct, incorrect, duplicate, incomplete, canceled, failed }
private struct Board {
    let fixture: Fixture
    var clicks = [String](), typed = "", finished = false, partial = false
    var goal: Bool {
        if fixture.job == .write { return !partial && typed == fixture.word }
        return clicks == (fixture.job == .reveal ? ["More", fixture.target] : [fixture.target])
    }
    mutating func accept(_ step: Step, on shot: Shot, changed: Bool) -> Outcome? {
        if finished { return .duplicate }
        switch step.move {
        case .click(let point, false, 1):
            guard fixture.job != .write, let name = shot.controls.first?.items.first(where: {
                abs($0.point.x - point.x) < 138 && abs($0.point.y - point.y) < 48
            })?.name else { return .incorrect }
            if clicks.contains(name) { return .duplicate }
            guard !changed, name == (fixture.job == .reveal && clicks.isEmpty ? "More" : fixture.target) else { return .incorrect }
            clicks.append(name)
        case .type(let part):
            guard fixture.job == .write else { return .incorrect }
            guard typed.isEmpty || partial else { return .duplicate }
            typed += part; partial = step.moreText
            guard fixture.word.hasPrefix(typed), partial || typed == fixture.word else { return .incorrect }
        case .done:
            guard goal else { return .incomplete }
            finished = true
        default: return .incorrect
        }
        return nil
    }
}

private struct Result: Codable {
    let path: String, variant: String, block: Int, index: Int, job: Job
    var outcome = Outcome.incomplete, firstMs: Int?, goalMs: Int?, attempts = [ModelAttempt.Sample]()
}

private struct Live {
    let ledger: Ledger, plan: Data, catalog: Data?, transport: DecisionTransport?
    var bounds = [DecisionModel: Int]()
    static func verify(_ token: ChatGPTLogin.Token) throws {
        guard token.planScope, !token.access.hasPrefix("sk-"), token.base.absoluteString == "https://api.openai.com/v1" else { throw Stop.route }
    }
    static func get(_ url: URL, token: String? = nil) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        if let token {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue(ChatGPTLogin.agent, forHTTPHeaderField: "User-Agent")
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: ModelAttempt(.gpt, start: Marks.now))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Stop.unavailable }
        return data
    }
    init(_ ledger: Ledger) async throws {
        self.ledger = ledger
        let token = try await ChatGPTLogin.token()
        try Self.verify(token)
        try ledger.add("plan")
        plan = try await Self.get(token.base.appendingPathComponent("models"), token: token.access)
        let listing = try object(plan)
        let models = (listing["data"] ?? listing["models"]) as? [JSON] ?? []
        if !models.contains(where: { ($0["id"] ?? $0["slug"] ?? $0["model"]) as? String == GPTBrain.model }) {
            print("Plan catalog: \(models.count) entries, expected model missing; checking exact model")
            try ledger.add("plan")
            let metadata = try await Self.get(token.base.appendingPathComponent("models/" + GPTBrain.model), token: token.access)
            guard try object(metadata)["id"] as? String == GPTBrain.model else { throw Stop.route }
        }
        guard let key = Keychain.read("openrouter", interactive: false), let client = try? DecisionTransport(key), let data = await client.catalog() else {
            transport = nil; catalog = nil; print("Decisions unavailable"); return
        }
        transport = client; catalog = data
        guard let list = try object(data)["data"] as? [JSON] else { throw Stop.price }
        for model in [DecisionModel.jev, .clefFlash] {
            guard let item = list.first(where: { $0["id"] as? String == model.id }) else { continue }
            let url = DecisionTransport.base.appendingPathComponent("models/\(model.id)/endpoints")
            let routes = try object(try await Self.get(url))["data"] as? JSON
            guard let endpoints = routes?["endpoints"] as? [JSON], !endpoints.isEmpty else { throw Stop.price }
            bounds[model] = try ceiling(endpoints + [item])
        }
    }
    func brain(_ model: DecisionModel?, tuning: Tuning) throws -> any Brain {
        let profile = ModelContext(), ledger = ledger
        profile.load(plan, model: GPTBrain.model)
        let writer = GPTBrain(tuning, profile: profile) { token, _ in
            do { try Self.verify(token); try ledger.add("plan") }
            catch { ledger.stop(.route); throw error }
        }
        guard let model else { return HedgedBrain(writer) }
        guard let transport, let price = bounds[model] else { throw Stop.unavailable }
        return paired(model, writer, transport, price, tuning)
    }
    private func paired(_ model: DecisionModel, _ writer: any Brain, _ transport: DecisionTransport, _ price: Int, _ tuning: Tuning) -> DecisionBrain {
        let ledger = ledger
        let pair = DecisionBrain(model, send: { body in
            do {
                try Task.checkCancellation()
                try ledger.add("hold \(price)")
                let response = try await transport.send(body)
                guard let usage = try object(response)["usage"] as? JSON, let charge = usage["cost"] as? NSNumber,
                      CFGetTypeID(charge) != CFBooleanGetTypeID() else { throw Stop.charge }
                try ledger.add("paid \(charge.doubleValue)")
                if ledger.mixed, let answers = try object(response)["answers"] as? [String: JSON] {
                    let action = answers["action"]?["choice"] as? String ?? ""
                    let name = ["click", "think", "done", "return"].contains(action) ? action : "other"
                    let scores = ["action", "source", "control"].map { answers[$0]?["confidence"] as? Double ?? -1 }
                    print("Jev \(name) confidence action/box/control \(scores) last \(answers["last"]?["noul"] as? Double ?? -1)")
                }
                return response
            } catch { ledger.stop(.charge); throw error }
        }, fallback: writer, appNames: apps, tuning: tuning)
        pair.picker.profile.load(catalog, model: model.id)
        return pair
    }
    func compareRoutes() async throws {
        guard let price = bounds[.clefFlash] else { throw Stop.unavailable }
        let variants = try ["base", "route"].map { ($0, try brain(.clefFlash, tuning: Tuning($0 + "=1"))) }
        let jobs: [Job] = [.click, .write, .click, .history]
        let first = Bool.random() ? 0 : 1
        for (index, job) in jobs.enumerated() {
            let counts = ledger.counts
            // Allow both sides a handoff. Every subsequent send still has to reserve its own allowance.
            guard counts.gpt + 2 <= 180, counts.decisions + 2 <= 120, counts.reserved + 2 * price <= 1_000_000 else {
                print("Route pair limit"); return
            }
            let fixture = try Fixture(job, 40 + index)
            let side = index == 0 || index == 3 ? first : 1 - first
            for which in [side, 1 - side] {
                let (name, brain) = variants[which]
                try await run(fixture, brain: brain, model: .clefFlash, variant: name, block: 1)
            }
        }
    }

    func compare() async throws {
        let schedule: [(DecisionModel?, String)] = [(.jev, "requestfirst"), (.clefFlash, "latency"), (nil, "developer")]
        let tasks: [Job] = [.click, .history, .write, .history, .click, .write, .reveal, .write, .history, .click]
        let warm = try Fixture(.write, 30)
        var paths = [(model: DecisionModel?, variants: [(name: String, brain: any Brain)])]()
        for (model, setting) in schedule {
            if let model, bounds[model] == nil { print("Unavailable: \(model.rawValue)"); continue }
            let variants = try ["base", setting].map { ($0, try brain(model, tuning: Tuning($0 + "=1"))) }
            paths.append((model, variants))
            for (name, brain) in variants.shuffled() { try await run(warm, brain: brain, model: model, variant: name, block: -1) }
        }
        for block in 1...2 {
            for path in paths {
                let order = (0..<tasks.count).map { $0.isMultiple(of: 2) }.shuffled()
                for index in tasks.indices.shuffled() {
                    let counts = ledger.counts, minimum = tasks[index] == .reveal ? 4 : 2
                    if counts.gpt + minimum > 180 { print("Plan pair limit"); return }
                    if path.model != nil, counts.decisions + minimum > 120 { print("Decisions pair limit"); break }
                    let fixture = try Fixture(tasks[index], block * 10 + index)
                    for side in order[index] ? [1, 0] : [0, 1] {
                        let (name, brain) = path.variants[side]
                        try await run(fixture, brain: brain, model: path.model, variant: name, block: block)
                    }
                }
            }
            print("Block \(block) completed"); fflush(stdout)
        }
    }

    func run(_ fixture: Fixture, brain: any Brain, model: DecisionModel?, variant: String, block: Int) async throws {
        try ledger.check()
        guard let plan = brain.contextPlan else { throw Stop.fixture }
        var row = Result(path: model?.rawValue ?? "gpt", variant: variant, block: block, index: fixture.seed, job: fixture.job)
        var board = Board(fixture: fixture), first: Int?, looks = [Marks]()
        let start = Marks.now
        for (page, shot) in fixture.frames.enumerated() {
            let turn = plan.fit(fixture.turn(page), shot: shot), marks = Marks()
            let received = Mutex<[(Step, Int)]>([])
            var failure: Outcome?
            do {
                try await Marks.$current.withValue(marks) {
                    try await brain.stream(turn, shot: shot) { step in
                        if !step.isDraft { received.withLock { $0.append((step, Marks.ms(Marks.now - start))) } }
                    }
                }
            } catch { failure = error is CancellationError ? .canceled : .failed }
            let samples = marks.attempts
            looks.append(marks)
            if samples.contains(where: { $0.http == 429 || $0.http == 402 || $0.http == 403 }) { ledger.stop(.unavailable) }
            if samples.contains(where: { $0.route == .gpt && $0.terminal == .incomplete }) { failure = .incomplete }
            let steps = received.withLock { $0 }
            var goal: Int?
            for (index, item) in steps.enumerated() {
                if let bad = board.accept(item.0, on: shot, changed: index > 0) { failure = bad; break }
                first = first ?? item.1
                if board.finished { goal = item.1 }
            }
            if let failure { row.outcome = failure; break }
            if board.finished, board.goal, let goal {
                row.outcome = .correct; row.firstMs = first; row.goalMs = goal; break
            }
            if steps.isEmpty || board.partial { break }
            try ledger.check()
        }
        // Task metrics can trail the terminal event. Collect them outside the scored interval.
        for _ in 0..<20 {
            guard looks.contains(where: { $0.attempts.contains { $0.reused == nil } }) else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        row.attempts = looks.flatMap(\.attempts)
        print(String(decoding: try JSONEncoder().encode(row), as: UTF8.self)); fflush(stdout)
        try ledger.check()
        if row.outcome == .failed || row.outcome == .canceled { throw Stop.unavailable }
    }
}

// Score only the first look; generated fixtures never dispatch input, save memories or install skills.
private enum Spot: String, CaseIterable {
    case click, write, remember, skill
    func turn(_ fixture: Fixture) -> Turn {
        var turn = fixture.turn(0)
        switch self {
        case .click, .write: break
        case .remember: turn.request = "Remember my preference across sessions: save key accent with the value cobalt. Do nothing else."
        case .skill: turn.request = "Create a reusable skill named draft-summary with description Summarize a draft and instructions Summarize the draft in three bullets. Do not run it."
        }
        turn.tools = "Enabled skills: none. Connected servers: none."
        turn.source = MemorySource(task: MemoryTask(turn.request, source: "typed"), recent: [], shared: ["units: metric"], temporary: false, steps: [])
        return turn
    }
    func correct(_ steps: [Step], _ fixture: Fixture) -> Bool {
        var actions = steps
        if case .done = actions.last?.move { actions.removeLast() }
        switch self {
        case .click, .write:
            var board = Board(fixture: fixture)
            for (i, step) in actions.enumerated() where board.accept(step, on: fixture.frames[0], changed: i > 0) != nil { return false }
            return board.goal
        case .remember:
            return actions.map(\.move) == [.remember("accent cobalt")]
        case .skill:
            guard actions.count == 1, case .tool(let call) = actions.first?.move, call.name == .skills else { return false }
            let args = call.arguments
            return args["op"] as? String == "create" && args["name"] as? String == "draft-summary" &&
                args["description"] as? String == "Summarize a draft" && args["instructions"] as? String == "Summarize the draft in three bullets."
        }
    }
}

private extension Live {
    // Cap both variants identically. Reserve the full 60,000 microdollars even for a canceled stream.
    static func spotBody(_ data: Data) throws {
        let body = try object(data)
        guard body["model"] as? String == DecisionModel.writer.model, body["max_tokens"] as? Int == 512,
              let provider = body["provider"] as? JSON, provider["require_parameters"] as? Bool == true,
              let rates = provider["max_price"] as? [String: Int], rates == ["prompt": 1, "completion": 5],
              let messages = body["messages"] as? [JSON], messages.count == 2,
              let instructions = messages.first?["content"] as? String, let parts = messages.last?["content"] as? [JSON], parts.count == 2,
              let text = parts.last?["text"] as? String, instructions.utf8.count + text.utf8.count <= 32_000,
              let picture = parts.first?["image_url"] as? JSON, let image = picture["url"] as? String,
              image.hasPrefix("data:image/jpeg;base64,"), body["tools"] == nil, body["plugins"] == nil else { throw Stop.payload }
    }
    static var cappedWriter: ModelChoice {
        var writer = DecisionModel.writer
        writer.extra = #"{"max_tokens":512,"provider":{"require_parameters":true,"max_price":{"prompt":1,"completion":5}}}"#
        return writer
    }
    func spotBrain(router: Bool, tuning: Tuning) throws -> any Brain {
        if !router { return try brain(.jev, tuning: tuning) }
        let ledger = ledger
        guard let transport, let price = bounds[.jev], let key = Keychain.read("openrouter", interactive: false),
              let writer = ChatBrain(Self.cappedWriter, key: key, tuning: tuning, open: { request in
            try Task.checkCancellation()
            guard request.url == DecisionTransport.base.appendingPathComponent("chat/completions"), let body = request.httpBody else { throw Stop.route }
            try Self.spotBody(body)
            try ledger.add("writer")
            let result = try await ChatBrain.network(redial: false)(request)
            if result.status != 200 { ledger.stop(.unavailable) }
            return result
        }) else { throw Stop.unavailable }
        return paired(.jev, writer, transport, price, tuning)
    }
    func spotCheck(recheck: Bool) async throws {
        guard let price = bounds[.jev], price <= 11_666, ledger.counts.spot else { throw Stop.price }
        let first = Bool.random()
        for (index, job) in Spot.allCases.enumerated() {
            let fixture = try Fixture(job == .write ? .write : .click, 64 + index), shot = fixture.frames[0]
            for router in index.isMultiple(of: 2) ? [false, true] : [true, false] {
                let order = (index == 0 || index == 3) == first
                let variants = router == order ? [true, false] : [false, true]
                for adaptive in recheck ? [true] : variants {
                    try ledger.check()
                    let tuning = adaptive ? Tuning() : Tuning("adaptive=0")
                    let brain = try spotBrain(router: router, tuning: tuning)
                    guard let plan = brain.contextPlan else { throw Stop.fixture }
                    let turn = plan.fit(job.turn(fixture), shot: shot), marks = Marks(), before = ledger.counts
                    let steps = Mutex<[(Step, Int)]>([]), start = Marks.now
                    try await Marks.$current.withValue(marks) {
                        try await brain.stream(turn, shot: shot) { step in
                            if !step.isDraft { steps.withLock { $0.append((step, Marks.ms(Marks.now - start))) } }
                        }
                    }
                    let result = steps.withLock { $0 }, end = Marks.ms(Marks.now - start)
                    let success = job.correct(result.map(\.0), fixture)
                    let used = ledger.counts, sends = router ? used.writers - before.writers : used.gpt - before.gpt
                    let pick = marks.attempts.first { $0.route == .jev }
                    let row: JSON = ["writer": router ? "router" : "login", "variant": recheck ? "recheck" : adaptive ? "after" : "before", "case": job.rawValue,
                                     "correct": success, "firstMs": result.first?.1 ?? -1, "endMs": end, "sends": sends, "input": marks.use.input,
                                     "output": marks.use.output, "usd": marks.use.cost, "picker": pick?.terminal?.rawValue ?? "unknown",
                                     "handed": pick?.handed?.rawValue ?? "none", "pickerMs": pick?.decisionMs ?? -1,
                                     "pickerInput": pick?.input ?? -1, "blockedMs": pick?.blockedMs ?? 0]
                    print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: .sortedKeys), as: UTF8.self)); fflush(stdout)
                    try ledger.check()
                    guard used.decisions == before.decisions + 1, used.pending == 0, sends <= 1,
                          pick?.terminal == .completed || pick?.terminal == .deferred else { throw Stop.unavailable }
                }
            }
        }
    }
}

// A single unchanged request, three different screens. Only a verified result advances the board.
private struct Mixed {
    let name: String, request: String, pages: [Fixture]
    init(writeFirst: Bool) throws {
        name = writeFirst ? "write-click-write" : "click-write-click"
        pages = try (writeFirst ? [Fixture(.write, 71), Fixture(.click, 72), Fixture(.write, 73)] :
                                   [Fixture(.click, 66), Fixture(.write, 67), Fixture(.click, 69)])
        if writeFirst {
            request = "Type \(pages[0].word) in the focused field. When the buttons appear, click \(pages[1].target). Then type \(pages[2].word) in the new focused field. The screen changes automatically after each step. Do not submit."
        } else {
            request = "Click \(pages[0].target), then type \(pages[1].word) in the new focused field. When the next set of buttons appears, click \(pages[2].target). The screen changes automatically after each step. Do not submit."
        }
    }
    func check(_ steps: [Step], page: Int) -> Outcome {
        var board = Board(fixture: pages[page])
        for (i, step) in steps.enumerated() {
            if let bad = board.accept(step, on: pages[page].frames[0], changed: i != 0) { return bad }
        }
        if !board.goal || (board.finished && page != pages.count - 1) { return .incomplete }
        return .correct
    }
    func turn(_ task: MemoryTask) -> Turn {
        let page = pages[task.steps.count]
        var turn = Turn(request: request, earlier: [], done: task.steps, app: page.job == .write ? apps[1] : apps[0])
        turn.liveTyping = true
        turn.source = MemorySource(task: task, recent: [], shared: [], temporary: true, steps: task.steps)
        return turn
    }
    func receipt(_ index: Int) -> String {
        let step = pages[index]
        let effect = step.job == .write ? "typed \(step.word)" : "clicked \(step.target)"
        return "\(index + 1). CONFIRMED: \(effect); the screen changed."
    }
}

private extension Live {
    func mixed(after: Bool) async throws {
        guard ledger.mixed, let price = bounds[.jev], price <= 11_666 else { throw Stop.price }
        for router in after ? [true, false] : [false, true] {
            let brain = try spotBrain(router: router, tuning: after ? Tuning() : Tuning("forecast=0"))
            guard let plan = brain.contextPlan else { throw Stop.fixture }
            for writeFirst in [router, !router] {
                let flow = try Mixed(writeFirst: writeFirst)
                var task = MemoryTask(flow.request, source: "typed"), predicted: Step.NextLook?
                for (index, page) in flow.pages.enumerated() {
                    try ledger.check()
                    let before = ledger.counts, marks = Marks(), shot = page.frames[0]
                    var turn = plan.fit(flow.turn(task), shot: shot)
                    turn.pickerFirstLook = predicted == .screen
                    turn.writerContinuation = predicted == .writer
                    let steps = Mutex<[(Step, Int)]>([]), start = Marks.now
                    try await Marks.$current.withValue(marks) {
                        try await brain.stream(turn, shot: shot) { step in
                            if !step.isDraft { steps.withLock { $0.append((step, Marks.ms(Marks.now - start))) } }
                        }
                    }
                    let result = steps.withLock { $0 }, end = Marks.ms(Marks.now - start)
                    let outcome = flow.check(result.map(\.0), page: index)
                    let used = ledger.counts, sends = router ? used.writers - before.writers : used.gpt - before.gpt
                    let picker = marks.attempts.first { $0.route == .jev }
                    let row: JSON = ["connection": router ? "router" : "login", "variant": after ? "after" : "before", "flow": flow.name,
                                     "predicted": predicted == .screen, "writerCheck": predicted == .writer, "step": index + 1,
                                     "winner": picker?.won == true ? "Jev" : "GPT", "handoff": picker?.handed?.rawValue ?? "-",
                                     "firstMs": result.first?.1 ?? -1, "endMs": end, "outcome": outcome.rawValue, "writerStarts": sends,
                                     "pickerMs": picker?.decisionMs ?? -1, "usdReported": marks.use.cost, "inputReported": marks.use.input,
                                     "done": result.last.map { if case .done = $0.0.move { true } else { false } } ?? false]
                    print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: .sortedKeys), as: UTF8.self)); fflush(stdout)
                    try ledger.check()
                    guard used.pending == 0, sends <= 1 else { throw Stop.unavailable }
                    if outcome != .correct { break }
                    predicted = result.first?.0.nextLook
                    task.steps.append(flow.receipt(index))
                }
            }
        }
    }
}

private func offline() async throws {
    try checkFlows()
    try checkAllowances()
    try await checkJobs()
    print("Offline guards, payloads and scoring passed")
}

private func checkFlows() throws {
    for writeFirst in [false, true] {
        let flow = try Mixed(writeFirst: writeFirst)
        var task = MemoryTask(flow.request, source: "typed")
        for (i, page) in flow.pages.enumerated() {
            let frame = page.frames[0]
            let good: Step
            if page.job == .write { good = Step(.type(page.word)) }
            else {
                guard let control = frame.controls[0].items.first(where: { $0.name == page.target }) else { throw Stop.fixture }
                good = Step(.click(control.point, right: false, count: 1))
            }
            guard flow.turn(task).request == flow.request, flow.turn(task).done.count == i, flow.check([good], page: i) == .correct,
                  flow.check([good, good], page: i) == .duplicate, flow.check([Step(.done(""))], page: i) == .incomplete,
                  flow.check([good, Step(.done(""))], page: i) == (i == 2 ? .correct : .incomplete) else { throw Stop.scoring }
            task.steps.append(flow.receipt(i))
        }
    }
    guard let writer = ChatBrain(Live.cappedWriter, key: nil) else { throw Stop.fixture }
    for job in Spot.allCases {
        let fixture = try Fixture(job == .write ? .write : .click, 64)
        let body = writer.body(job.turn(fixture), shot: fixture.frames[0], plain: false)
        try Live.spotBody(JSONSerialization.data(withJSONObject: body))
        guard !job.correct([], fixture), !job.correct([Step(.key("escape"))], fixture) else { throw Stop.scoring }
    }
}

private func checkAllowances() throws {
    func rejects(_ operation: () throws -> Void) throws {
        do { try operation() } catch is Stop { return }
        throw Stop.budget
    }
    var spot = Allowance(spot: true)
    for _ in 0..<14 { try spot.apply("plan") }
    for _ in 0..<12 { try spot.apply("writer") }
    for _ in 0..<24 { try spot.apply("hold 11011"); try spot.apply("paid 0.0001") }
    for event in ["plan", "writer", "hold 1"] { try rejects { try spot.apply(event) } }
    var capped = Allowance(spot: true)
    try capped.apply("hold 940001"); try capped.apply("paid 0.0001")
    try rejects { try capped.apply("writer") }
    var total = Allowance()
    try rejects { try total.apply("writer") }
    for _ in 0..<180 { try total.apply("plan") }
    try rejects { try total.apply("plan") }
    for _ in 0..<120 { try total.apply("hold 100"); try total.apply("paid 0.00001") }
    try rejects { try total.apply("hold 1") }
    var money = Allowance()
    try money.apply("hold 1000000")
    try rejects { try money.apply("hold 1") }
    try rejects { try money.apply("paid nan") }
    try rejects { try money.apply("paid 1.1") }
    try money.apply("paid 0.01")
    try rejects { try money.apply("hold 1") }
    try rejects { _ = try ceiling([]) }
    try rejects { _ = try ceiling([["context_length": 100, "pricing": ["prompt": "0.001", "completion": "0", "image": "0.1"]]]) }
    let price = try ceiling([["context_length": 262_144, "pricing": ["prompt": "0.000000021", "completion": "0"]]])
    guard price >= 11_010 else { throw Stop.price }
}

private func checkJobs() async throws {
    for (index, job) in Job.allCases.enumerated() {
        let fixture = try Fixture(job, index), shot = fixture.frames[0]
        let turn = ContextPlan(ModelContext()).fit(fixture.turn(0), shot: shot)
        guard SingleRoute.path(turn, shot: shot) == (job == .click ? .pick : .write) else { throw Stop.route }
        let data = try GPTBrain.payload(turn, shot: shot, tuning: Tuning("tier=standard"), instructions: GPTBrain.instructions)
        let body = try object(data), image = "data:image/jpeg;base64," + shot.jpeg.base64EncodedString()
        guard let input = body["input"] as? [JSON], input.count == 1, let content = input.first?["content"] as? [JSON],
              content.count == 2, content.first?["image_url"] as? String == image, body["service_tier"] == nil,
              content.last?["text"] as? String == Briefing.request(turn, shot: shot, .pixels), body["instructions"] as? String == GPTBrain.instructions,
              shot.jpeg != fixture.frames[1].jpeg, turn.budget != nil, job != .history || turn.text.utf8.count > 8_000 else { throw Stop.payload }
        let prefix = try object(GPTBrain.payload(turn, shot: shot, tuning: Tuning("developer=1"), instructions: GPTBrain.instructions))
        guard let messages = prefix["input"] as? [JSON], messages.count == 2, messages[0]["role"] as? String == "developer",
              messages[0]["content"] as? String == GPTBrain.instructions, NSDictionary(dictionary: messages[1]).isEqual(to: input[0]),
              prefix["instructions"] == nil, prefix["service_tier"] == nil else { throw Stop.payload }
        for model in DecisionModel.allCases {
            for setting in ["", "latency", "requestfirst"] {
                let picker = DecisionBrain(model, send: { data in
                    let body = try object(data)
                    guard let state = body["state"] as? [Any], let words = state.first as? String, let picture = state.last as? JSON,
                          (picture["image_url"] as? JSON)?["url"] as? String == image, body["model"] as? String == model.id,
                          try object(Data(words.utf8))["userRequest"] as? String == turn.request else { throw Stop.payload }
                    let provider = body["provider"] as? [String: String]
                    guard provider == (setting == "latency" && model == .clefFlash ? ["sort": "latency"] : nil),
                          setting != "requestfirst" || words.hasPrefix(#"{"userRequest":"#) else { throw Stop.payload }
                    return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
                }, fallback: nil, appNames: apps, tuning: Tuning(setting + "=1"))
                _ = try await picker.quick(picker.picker.fit(turn, shot: shot), shot: shot)
            }
        }
        var board = Board(fixture: fixture)
        let end = Step(.done(""))
        guard board.accept(end, on: shot, changed: false) == .incomplete,
              board.accept(Step(.key("return")), on: shot, changed: false) == .incorrect else { throw Stop.scoring }
        if job == .write {
            guard board.accept(Step.typed(fixture.word.prefix(2), more: true), on: shot, changed: false) == nil,
                  board.accept(Step.typed(fixture.word.dropFirst(2)), on: shot, changed: true) == nil else { throw Stop.scoring }
        } else {
            for (page, label) in (job == .reveal ? ["More", fixture.target] : [fixture.target]).enumerated() {
                let frame = fixture.frames[page]
                guard let item = frame.controls[0].items.first(where: { $0.name == label }) else { throw Stop.fixture }
                let step = Step(.click(item.point, right: false, count: 1))
                guard board.accept(step, on: frame, changed: false) == nil,
                      board.accept(step, on: frame, changed: true) == .duplicate else { throw Stop.scoring }
            }
        }
        guard board.goal, board.accept(end, on: shot, changed: true) == nil, board.finished,
              board.accept(end, on: shot, changed: true) == .duplicate else { throw Stop.scoring }
    }
}

// A projection, not new inference: keep winning single picks and use independent GPT-only runs for writer turns.
private func projectRoutes() throws {
    var races = [Int: Result](), writers = [Int: Result]()
    while let line = readLine() {
        guard line.hasPrefix("{") else { continue }
        let row = try JSONDecoder().decode(Result.self, from: Data(line.utf8))
        guard row.block > 0, row.variant == "base" else { continue }
        switch row.path {
        case "clef-flash": guard races.updateValue(row, forKey: row.index) == nil else { throw Stop.scoring }
        case "gpt": guard writers.updateValue(row, forKey: row.index) == nil else { throw Stop.scoring }
        default: continue
        }
    }
    guard !races.isEmpty, races.keys == writers.keys else { throw Stop.scoring }
    var rows = [Result]()
    for id in races.keys.sorted() {
        guard let race = races[id], let solo = writers[id], race.job == solo.job, race.block == solo.block,
              race.outcome == .correct, solo.outcome == .correct else { throw Stop.scoring }
        let fixture = try Fixture(race.job, id), shot = fixture.frames[0]
        let turn = ContextPlan(ModelContext()).fit(fixture.turn(0), shot: shot)
        let source: Result, attempts: [ModelAttempt.Sample]
        switch SingleRoute.path(turn, shot: shot) {
        case .pick:
            attempts = race.attempts.filter { $0.route == .clef }
            guard attempts.count == 1, attempts.first?.won == true, race.attempts.filter({ $0.route == .gpt }).allSatisfy({ $0.terminal == .canceled }) else {
                throw Stop.scoring
            }
            source = race
        case .write:
            // A hedged writer is not a sample of the single route, whichever copy won.
            guard solo.attempts.allSatisfy({ $0.route == .gpt && $0.terminal == .completed }) else {
                print("Excluded non-single writer: \(id) (\(race.job.rawValue))"); continue
            }
            attempts = solo.attempts; source = solo
        default: throw Stop.scoring
        }
        rows.append(race)
        rows.append(Result(path: race.path, variant: "projection", block: race.block, index: id, job: race.job,
                           outcome: source.outcome, firstMs: source.firstMs, goalMs: source.goalMs, attempts: attempts))
    }
    guard !rows.isEmpty else { throw Stop.scoring }
    for row in rows { print(String(decoding: try JSONEncoder().encode(row), as: UTF8.self)) }
}

@main private enum ModelLatencyTrial {
    static func main() async {
        do {
            try await offline()
            let args = Array(CommandLine.arguments.dropFirst())
            if args.isEmpty { return }
            if args == ["--live", "mixed-before"] || args == ["--live", "mixed-after"] {
                let ledger = try Ledger(spot: true, mixed: true)
                let after = args.last == "mixed-after", prior = ledger.counts
                guard after ? (1...7).contains(prior.gpt) && prior.writers <= 6 && (1...12).contains(prior.decisions) : prior.gpt == 0 && prior.reserved == 0 else {
                    throw Stop.budget
                }
                defer {
                    let used = ledger.counts
                    print("Mixed: ChatGPT \(used.gpt)/14, OpenRouter writers \(used.writers)/12, Jev \(used.decisions)/24; reserved \(used.reserved) microdollars; pending \(used.pending)")
                }
                try await Live(ledger).mixed(after: after)
                return
            }
            if args == ["--live", "spot"] || args == ["--live", "recheck"] {
                let ledger = try Ledger(spot: true)
                defer {
                    let used = ledger.counts
                    print("Spot: ChatGPT \(used.gpt)/14, OpenRouter writers \(used.writers)/12, Jev \(used.decisions)/24; reserved \(used.reserved) microdollars; pending \(used.pending)")
                }
                let recheck = args.last == "recheck", used = ledger.counts
                if recheck {
                    guard used.decisions == 16, used.gpt <= 9, used.writers <= 8 else { throw Stop.budget }
                } else {
                    guard used.gpt == 0, used.reserved == 0 else { throw Stop.budget }
                }
                try await Live(ledger).spotCheck(recheck: recheck)
                return
            }
            if args == ["--project-route"] { try projectRoutes(); return }
            guard args.count == 2, args[0] == "--live", ["baseline", "probe", "pairs", "route"].contains(args[1]) else { throw Stop.arguments }
            let ledger = try Ledger()
            defer {
                let totals = ledger.counts
                print("Cumulative plan requests \(totals.gpt), Decisions \(totals.decisions), reserved microdollars \(totals.reserved), reported USD \(totals.charged), pending \(totals.pending)")
            }
            if args.last == "route" {
                let counts = ledger.counts
                guard counts.gpt + 3 <= 180, counts.decisions + 2 <= 120, counts.reserved < 1_000_000 else { throw Stop.budget }
            }
            let live = try await Live(ledger)
            if args.last == "route" { try await live.compareRoutes(); return }
            if args.last == "pairs" { try await live.compare(); return }
            let fixtures = try Job.allCases.enumerated().map { try Fixture($0.element, $0.offset) }
            for model: DecisionModel? in [nil, .jev, .clefFlash] {
                if let model, live.bounds[model] == nil { print("Unavailable: \(model.rawValue)"); continue }
                if args.last == "baseline" {
                    let brain = try live.brain(model, tuning: Tuning())
                    for fixture in fixtures { try await live.run(fixture, brain: brain, model: model, variant: "baseline", block: 0) }
                } else {
                    let settings = model == nil ? ["developer"] : model == .jev ? ["requestfirst"] : ["latency", "requestfirst"]
                    for setting in settings {
                        let brain = try live.brain(model, tuning: Tuning(setting + "=1"))
                        for fixture in fixtures where fixture.job == .history || (model == nil && fixture.job == .write) {
                            try await live.run(fixture, brain: brain, model: model, variant: setting, block: 0)
                        }
                    }
                }
            }
        } catch { print("Stopped: \((error as? Stop ?? .unavailable).rawValue)"); exit(1) }
    }
}

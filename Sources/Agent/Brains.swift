import Foundation
import Synchronization
import Security

/// The ChatGPT sign-in that GG Coder keeps in ~/.gg/auth.json. Read only; GG's own code does any refresh.
package enum GGLogin {
    struct Token: Sendable {
        let access: String
        let base: URL
        let expires: Double
    }
    private static var file: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gg/auth.json") }
    static func parse(_ data: Data) -> Token? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root["openai-chatgpt"] as? [String: Any],
              let access = entry["accessToken"] as? String, !access.isEmpty else { return nil }
        let base = (entry["baseUrl"] as? String).flatMap(URL.init(string:)) ?? URL(string: "https://api.openai.com/v1")!
        return Token(access: access, base: base, expires: ((entry["expiresAt"] as? NSNumber)?.doubleValue ?? 0) / 1000)
    }
    static func read() -> Token? { (try? Data(contentsOf: file)).flatMap(parse) }
    package static var signedIn: Bool { read() != nil }

    static func token(refreshing: Bool = false) async throws -> Token {
        if !refreshing, let token = read(), token.expires - Date().timeIntervalSince1970 > 90 { return token }
        await refresh()
        if let token = read(), token.expires > Date().timeIntervalSince1970 { return token }
        throw Issue("ChatGPT sign-in expired · open GG Coder once")
    }

    // GG Coder's own storage code renews the sign-in and writes it back, so both apps keep working.
    private static func refresh() async {
        let nodes = ["/opt/homebrew/bin/node", "/usr/local/bin/node"]
        let cores = ["/opt/homebrew/lib", "/usr/local/lib"].map { $0 + "/node_modules/@kenkaiiii/ggcoder/node_modules/@kenkaiiii/gg-core/dist/index.js" }
        guard let node = nodes.first(where: FileManager.default.isExecutableFile(atPath:)),
              let core = cores.first(where: FileManager.default.fileExists(atPath:)) else { return }
        let script = """
        import { pathToFileURL } from "node:url";
        const m = await import(pathToFileURL(process.argv[1]));
        await new m.AuthStorage(m.getAppPaths().authFile).resolveCredentials("openai");
        """
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: node)
            process.arguments = ["--input-type=module", "-e", script, core]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume(); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if process.isRunning { process.terminate() } }
        }
    }
}

package enum Keychain {
    private static let service = "local.skynoob.mac"
    private static func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    package static func read(_ account: String) -> String? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    package static func save(_ value: String, account: String) -> Bool {
        let data = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(item(account) as CFDictionary, data as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(item(account).merging(data) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }
}

/// The OpenRouter key lives in the login Keychain so it survives restarts.
package enum OpenRouterKey {
    private static var handoff: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Skynoob/openrouter.key")
    }
    package static func valid(_ key: String) -> Bool { key.wholeMatch(of: /sk-or-v1-[a-fA-F0-9]{64}/) != nil }
    package static func load() -> String? {
        // A key left in the handoff file moves into the Keychain the first time it is seen.
        if let text = try? String(contentsOf: handoff, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), valid(text) {
            if Keychain.save(text, account: "openrouter") { try? FileManager.default.removeItem(at: handoff) }
            return text
        }
        return Keychain.read("openrouter").flatMap { valid($0) ? $0 : nil }
    }
    package static func save(_ key: String) -> Bool {
        let text = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return valid(text) && Keychain.save(text, account: "openrouter")
    }
}

/// GPT through the user's ChatGPT sign-in: sees the screenshot, returns the next actions.
package struct GPTBrain: Brain {
    package static let model = "gpt-6.1-terra"
    package init() {}

    static let instructions = """
    You operate the user's Mac for them by voice. Each turn you get what they said, what you already did for it, and a screenshot of their screen. Do what they ask straight away. Never refuse, warn or lecture: it is their computer and their decision. Speech recognition can mishear a word; go with the most sensible reading.

    Reply with commands only, one per line, no other text. Each line runs the moment you finish writing it, so write them in the order they must happen.

    click X,Y what      left-click; "what" is one to three words naming the thing
    double X,Y what     double-click
    right X,Y what      right-click
    hover X,Y what      move your cursor there and rest on it, to reveal what only shows under the cursor: video controls and timelines, previews, tooltips, menus that open on hover. Then stop and look at the next screenshot before acting on what appeared.
    drag X,Y X2,Y2      press at the first point, move, release at the second: sliders, timelines, moving and resizing things
    scroll X,Y DY       DY notches at that point, positive scrolls down; a fourth number scrolls sideways
    type TEXT           types the rest of the line into the app you last clicked in, or the frontmost app; write \\n for a line break
    key cmd+l           one key or combination sent to that same app: return, tab, escape, space, delete, up, down, left, right, pageup, pagedown, home, end, f1-f12 or a character, with cmd, shift, alt, ctrl
    open https://...    opens the address in the default browser
    app Safari          opens or switches to an app
    wait 800            milliseconds
    confirm QUESTION    a short yes-or-no question, see below
    done WORDS          the request is finished; the words are spoken to the user, leave them out when there is nothing to say
    nothing             only while they are still talking and no step is certain yet

    X and Y are screenshot pixels from the top-left corner, at the centre of the target.
    You have your own cursor: your clicks and hovers go straight to the app under the point and never move the user's cursor or bring a window forward. System-wide shortcuts such as Spotlight or the app switcher do not reach you; use app and open instead.
    Be fast. Use the most direct route: open for any website (put a search straight into the address when you can), app for apps, a keyboard shortcut when you are sure of it. Write every command you can be sure of without seeing the result, up to 6 in one reply, for example click a field, type, key return. After they run you get a new screenshot.

    Speech arrives while it is being spoken. When the first line says they are STILL TALKING you are being asked early, so work can start before the sentence ends:
    - Give only the steps that are already certain from the words so far and harmless to do early: open the site or app, click into the right place, scroll to it.
    - Do not type words they may still be dictating, do not press return or submit anything, and do not write done.
    - If nothing is certain yet, reply nothing.
    You are asked again as more words arrive and once more when they finish. "Already done" lists what has run: never repeat it, carry on from the screen as it is now. If their later words change the plan, follow the later words.

    Ask first only before something that cannot be undone and that reaches other people, spends money or destroys data: sending or posting a message, paying or buying, deleting for good. Reply with the single command confirm and nothing after it; their answer comes back to you, and a yes means do it now without asking again. Never ask about anything else: opening, navigating, searching, typing, playing, settings and the like just get done.
    End with done as soon as the request is handled; do not spend a turn only to check. If the request is a question, answer it after done. If something cannot be done, end with done and say why in a few words. If they end with stop, cancel or never mind, do nothing more and reply done.
    """

    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        let steps = Mutex<[Step]>([])
        try await stream(turn, shot: shot) { step in steps.withLock { $0.append(step) } }
        return steps.withLock { $0 }
    }

    package func stream(_ turn: Turn, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws {
        let began = Marks.now
        let prompt = turn.text + "\nScreenshot: \(shot.width)x\(shot.height) pixels."
        let body: [String: Any] = [
            "model": Self.model, "store": false, "stream": true, "instructions": Self.instructions,
            "input": [["role": "user", "content": [
                ["type": "input_text", "text": prompt],
                ["type": "input_image", "detail": "auto", "image_url": "data:image/jpeg;base64," + shot.jpeg.base64EncodedString()]
            ]]],
            "reasoning": ["effort": "low"], "text": ["verbosity": "low"], "prompt_cache_key": "skynoob"
        ]
        let payload = try JSONSerialization.data(withJSONObject: body)
        let token = try await GGLogin.token()
        Marks.note("GPT prepare", since: began)
        // A rejected sign-in gets one renewal through GG Coder before giving up.
        if try await send(payload, token: token, shot: shot, each: each) { return }
        guard try await send(payload, token: try await GGLogin.token(refreshing: true), shot: shot, each: each) else { throw Issue("ChatGPT sign-in rejected · open GG Coder once") }
    }

    /// Hands each command on the moment its line is complete. False when the sign-in was rejected.
    private func send(_ payload: Data, token: GGLogin.Token, shot: Shot, each: @escaping @Sendable (Step) async -> Void) async throws -> Bool {
        var request = URLRequest(url: token.base.appendingPathComponent("responses"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + token.access, forHTTPHeaderField: "Authorization")
        request.setValue("ggcoder (+https://github.com/KenKaiii/gg-coder)", forHTTPHeaderField: "User-Agent")
        let sent = Marks.now
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        Marks.note("upload and wait for server", since: sent)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401: return false
        case 404: throw Issue("\(Self.model) is not on this ChatGPT plan")
        case 429: throw Issue("ChatGPT usage limit reached")
        case let code?: throw Issue("ChatGPT error \(code)")
        default: throw Issue("ChatGPT unreachable")
        }
        var waiting = true, text = "", pending = "", count = 0
        func hand(_ line: String) async {
            guard let step = Reply.line(line, shot: shot) else { return }
            if count == 0 { Marks.note("first command", since: sent) }
            count += 1
            await each(step)
        }
        for try await line in bytes.lines {
            guard line.hasPrefix("data:"),
                  let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any],
                  let type = event["type"] as? String else { continue }
            if type == "response.output_text.delta" {
                if waiting { waiting = false; Marks.note("first word", since: sent) }
                let delta = event["delta"] as? String ?? ""
                text += delta; pending += delta
                // An older-style JSON reply is read whole at the end instead.
                guard !text.drop(while: \.isWhitespace).hasPrefix("{") else { continue }
                while let end = pending.firstIndex(of: "\n") {
                    let ready = String(pending[..<end])
                    pending = String(pending[pending.index(after: end)...])
                    await hand(ready)
                }
            }
            else if type == "error" || type == "response.failed" { throw Issue("ChatGPT could not answer") }
            else if ["response.completed", "response.done", "response.incomplete"].contains(type) { break }
        }
        if text.drop(while: \.isWhitespace).hasPrefix("{") { for step in try Reply.steps(text, shot: shot) { count += 1; await each(step) } }
        else { await hand(pending) }
        Marks.note("whole reply", since: sent)
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if count == 0, !said.isEmpty, said.lowercased() != "nothing" { throw Issue("Model reply was not readable") }
        return true
    }
}

/// Jev 1.16 through OpenRouter: a very fast picker. It chooses and points; anything that needs writing goes to `fallback`.
package struct JevBrain: Brain {
    private let send: @Sendable (Data) async throws -> Data
    private let fallback: (any Brain)?
    package init?(key: String, fallback: (any Brain)?) {
        guard let transport = try? JevTransport(key) else { return nil }
        send = transport.send; self.fallback = fallback
    }
    init(send: @escaping @Sendable (Data) async throws -> Data, fallback: (any Brain)?) { self.send = send; self.fallback = fallback }

    private struct Answers: Decodable {
        struct Box: Decodable { let left, top, right, bottom: Double }
        struct Answer: Decodable {
            let choice: String?
            let box: Box?
            let confidence, noul: Double?
        }
        let answers: [String: Answer]
    }
    private static let operations = [
        "click": "Left-click one visible thing: a button, link, tab, icon, field or menu item",
        "double_click": "Double-click one visible thing, for example to open a file or folder",
        "right_click": "Right-click one visible thing for its menu",
        "drag": "Drag one visible thing to another place",
        "scroll_down": "Scroll the content down", "scroll_up": "Scroll the content up",
        "return": "Press Return", "escape": "Press Escape",
        "open_app": "Open or switch to an app the user named",
        "think": "Anything else: typing or writing text, opening a website, a keyboard shortcut, a question about the screen, several steps at once, or unclear",
        "done": "Everything the user asked for is already finished"
    ]

    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        guard let fallback else {
            guard let steps = try await quick(turn, shot: shot) else { throw Issue("That needs the ChatGPT model · sign in with GG Coder") }
            return steps
        }
        // Both start at once: Jev answers in about half a second when a pick is enough, and the writer is already under way when it is not.
        async let written = fallback.next(turn, shot: shot)
        let picked: [Step]?
        do { picked = try await quick(turn, shot: shot) }
        catch is CancellationError { throw CancellationError() }
        catch { picked = nil }
        if let picked { return picked }
        return try await written
    }

    /// Nil when the request needs the writer: text, an address, a question, a confirmation or several steps.
    private func quick(_ turn: Turn, shot: Shot) async throws -> [Step]? {
        guard turn.answer == nil else { return nil }
        let apps = InstalledApp.catalog.filter { turn.request.localizedCaseInsensitiveContains($0.name) }
        var operations = Self.operations
        if apps.isEmpty { operations.removeValue(forKey: "open_app") }
        if turn.done.isEmpty || turn.speaking { operations.removeValue(forKey: "done") }
        // While they are still talking only picks that are safe to make early stay on the table.
        if turn.speaking { for early in ["return", "escape", "drag", "right_click", "double_click"] { operations.removeValue(forKey: early) } }
        let rule = "Only the user's request sets the goal. " + (turn.speaking ? "They are still talking and the last word may be cut off: choose think unless the pick is already certain. " : "")
        var questions: [String: Any] = [
            "action": ["type": "choice", "instructions": rule + "Choose the single next operation for the request.", "criteria": operations],
            "source": ["type": "box", "instructions": rule + "Tight bounds of the exact thing to click, start dragging, or scroll."],
            "drop": ["type": "box", "instructions": rule + "Tight bounds of where the dragged thing should be dropped."],
            "last": ["type": "noul", "instructions": rule + "Will the whole request be finished right after this one operation?"]
        ]
        if !apps.isEmpty {
            let names = Dictionary(uniqueKeysWithValues: apps.enumerated().map { ("app\($0.offset)", $0.element.name) })
            questions["app"] = ["type": "choice", "instructions": rule + "Which app should be opened?", "criteria": names]
        }
        let state: [String: Any] = ["userRequest": turn.request, "stillTalking": turn.speaking, "earlierRequests": turn.earlier, "alreadyDone": turn.done, "frontApp": turn.app]
        let text = String(decoding: try JSONSerialization.data(withJSONObject: state, options: .sortedKeys), as: UTF8.self)
        let image: [String: Any] = ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + shot.jpeg.base64EncodedString()]]
        let body = try JSONSerialization.data(withJSONObject: ["model": "typesafe/jev-1.16", "questions": questions, "state": [text, image]])
        let sent = Marks.now
        let reply: Answers
        do { reply = try JSONDecoder().decode(Answers.self, from: try await send(body)) }
        catch is CancellationError { throw CancellationError() }
        catch let failure as JevFailure { throw Issue(failure.message) }
        catch { throw Issue("Jev unavailable · check the connection") }
        Marks.note("Jev reply", since: sent)
        guard let action = reply.answers["action"], let choice = action.choice, (action.confidence ?? 0) >= 0.7 else { return nil }
        func point(_ name: String) -> CGPoint? {
            guard let answer = reply.answers[name], let box = answer.box, (answer.confidence ?? 0) >= 0.3 else { return nil }
            return shot.point((box.left + box.right) / 2 * Double(shot.width), (box.top + box.bottom) / 2 * Double(shot.height))
        }
        let step: Step
        switch choice {
        case "click", "double_click", "right_click":
            guard let at = point("source") else { return nil }
            step = Step(.click(at, right: choice == "right_click", count: choice == "double_click" ? 2 : 1), note: "Clicking")
        case "drag":
            guard let from = point("source"), let to = point("drop") else { return nil }
            step = Step(.drag(from, to), note: "Dragging")
        case "scroll_down", "scroll_up":
            let at = point("source") ?? shot.point(Double(shot.width) / 2, Double(shot.height) / 2)
            step = Step(.scroll(at, dx: 0, dy: choice == "scroll_down" ? 5 : -5), note: "Scrolling")
        case "return", "escape": step = Step(.key(choice))
        case "open_app":
            guard let pick = reply.answers["app"]?.choice, let index = Int(pick.dropFirst(3)), apps.indices.contains(index) else { return nil }
            step = Step(.openApp(apps[index].name), note: "Opening \(apps[index].name)")
        case "done": return [Step(.done(""))]
        default: return nil
        }
        return !turn.speaking && (reply.answers["last"]?.noul ?? 0) >= 0.8 ? [step, Step(.done(""))] : [step]
    }
}

/// Dev check: replays one fixed reply, with positions in screen points, so input delivery can be tested without a model.
package struct ReplayBrain: Brain {
    private let reply: String
    package init(_ reply: String) { self.reply = reply }
    package func next(_ turn: Turn, shot: Shot) async throws -> [Step] {
        guard turn.done.isEmpty else { return [Step(.done(""))] }
        return try Reply.steps(reply, shot: Shot(jpeg: Data(), width: Int(shot.bounds.width), height: Int(shot.bounds.height), bounds: shot.bounds))
    }
}

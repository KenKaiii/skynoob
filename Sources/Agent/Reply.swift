import AppKit

enum Reply {
    static func steps(_ text: String, shot: Shot) throws -> [Step] {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any] else {
            throw Issue("Model reply was not readable")
        }
        let raw = object["actions"] as? [[String: Any]] ?? (object["do"] != nil ? [object] : [])
        return try raw.map { try step($0, shot: shot) }
    }
    /// What may stand before a command and says nothing by itself.
    static func filler(_ character: Character) -> Bool { character.isWhitespace || "-*•>`\"'".contains(character) }
    private struct Command {
        let verb: String, rest: Substring
        init?(_ raw: String) {
            let line = raw.drop(while: Reply.filler)
            guard !line.isEmpty else { return nil }
            let split = line.firstIndex(of: " ") ?? line.endIndex
            let name = line[..<split].lowercased()
            switch name {
            case "double-click", "double_click", "doubleclick": verb = "double"
            case "right-click", "right_click", "rightclick": verb = "right"
            default: verb = name
            }
            rest = line[split...].drop(while: \.isWhitespace)
        }
        func message(_ shot: Shot, partial: Bool = false) -> (words: String, point: CGPoint?) {
            guard rest.first == "@" else { return (String(rest), nil) }
            let pair = rest.dropFirst().prefix { !$0.isWhitespace }
            // Don't flash a half-written position. Literal @names and numbers are still answers.
            if partial, pair.endIndex == rest.endIndex, pair.allSatisfy({ $0.isNumber || "-.,()[]".contains($0) }) { return ("", nil) }
            guard let point = shot.point(pair) else { return (String(rest), nil) }
            return (String(rest[pair.endIndex...].drop(while: \.isWhitespace)), point)
        }
        func numbers(_ most: Int, partial: Bool = false) -> (values: [Double], tail: String) {
            var values = [Double](), token = "", index = rest.startIndex
            while index < rest.endIndex, values.count < most {
                let character = rest[index]
                if character.isNumber || character == "." || (character == "-" && token.isEmpty) { token.append(character) }
                else if ", ()[]".contains(character) { if let value = Double(token) { values.append(value) }; token = "" }
                else { break }
                index = rest.index(after: index)
            }
            // In a partial line the last number may still be growing.
            if !partial, values.count < most, let value = Double(token) { values.append(value) }
            return (values, String(rest[index...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,)]`\"")))
        }
    }

    static func typingBody(_ raw: String) -> Substring? {
        guard let command = Command(raw), command.verb == "type" || command.verb == "text" else { return nil }
        return command.rest
    }

    static func draft(_ raw: String, shot: Shot) -> Move? {
        guard let command = Command(raw) else { return nil }
        // Being stuck is looked into first, so it is not shown while it is being written.
        if command.verb == "done" {
            let (text, point) = command.message(shot, partial: true)
            return text.isEmpty || slip(text, shot: shot) != nil ? nil : .done(text, near: point)
        }
        if command.verb == "label", case .put(let mark) = Ink.parse("label", String(command.rest), shot: shot) { return .ink(.put(mark)) }
        return nil
    }

    static func preview(_ raw: String, shot: Shot) -> CGPoint? {
        guard let command = Command(raw), ["click", "double", "right", "hover", "drag", "scroll", "scrollto", "read"].contains(command.verb) else { return nil }
        let at = command.numbers(2, partial: true).values
        return at.count == 2 ? shot.point(at[0], at[1]) : nil
    }

    private static let placing: Set = ["click", "double", "right", "hover", "drag", "scroll", "scrollto", "read"]
    /// A command that acts at a place, written with numbers and in lower case where an answer was expected. Prose starts otherwise.
    /// Only reading on is carried out from there; anything that acts is sent back to be written as a command.
    static func slip(_ words: String, shot: Shot) -> Step? {
        let parts = words.split(whereSeparator: \.isWhitespace)
        guard parts.count > 1, placing.contains(String(parts[0])), parts[1].first.map({ $0.isNumber || $0 == "-" }) == true else { return nil }
        if let step = parse(words, shot: shot), case .read = step.move { return step }
        return Step(.unread(words))
    }

    /// One command per line, the way the model writes them: `click 812,440 Search box`, `type hello`, `key return`, `done`.
    /// One of them with a part missing comes back as `unread`; anything else is not a command.
    static func line(_ raw: String, shot: Shot) -> Step? {
        if let step = parse(raw, shot: shot) {
            if case .done(let words, _) = step.move, let meant = slip(words, shot: shot) { return meant }
            return step
        }
        let words = raw.trimmingCharacters(in: .whitespaces), parts = words.split(whereSeparator: \.isWhitespace)
        // Short and in lower case, as commands are: “Right now it is raining” is an answer.
        guard let verb = parts.first.map(String.init), parts.count <= 6, placing.contains(verb) else { return nil }
        return Step(.unread(words))
    }
    private static func parse(_ raw: String, shot: Shot) -> Step? {
        guard let command = Command(raw.trimmingCharacters(in: .whitespaces)) else { return nil }
        let verb = command.verb, rest = String(command.rest)
        switch verb {
        case "tool": return Step(.tool(.parse(rest, shot: shot)))
        case "click", "double", "right", "hover":
            let (at, label) = command.numbers(2)
            guard at.count == 2 else { return nil }
            let point = shot.point(at[0], at[1])
            return Step(verb == "hover" ? .hover(point) : .click(point, right: verb == "right", count: verb == "double" ? 2 : 1), note: label)
        case "drag":
            let (at, label) = command.numbers(4)
            return at.count == 4 ? Step(.drag(shot.point(at[0], at[1]), shot.point(at[2], at[3])), note: label) : nil
        case "scroll":
            let at = command.numbers(4).values
            return at.count >= 3 ? Step(.scroll(shot.point(at[0], at[1]), dx: at.count > 3 ? whole(at[3]) : 0, dy: whole(at[2]))) : nil
        case "scrollto":
            let (at, words) = command.numbers(2)
            return at.count == 2 && !words.isEmpty ? Step(.seek(shot.point(at[0], at[1]), words)) : nil
        case "read":
            let (at, tail) = command.numbers(3)
            if at.count < 2 {
                guard tail.isEmpty, let count = screenCount(at.first ?? 6) else { return nil }
                return unplaced(count, shot: shot)
            }
            guard let count = screenCount(at.count > 2 ? at[2] : 6) else { return nil }
            return Step(.read(shot.point(at[0], at[1]), count))
        case "draw", "label", "erase", "select": return Step(.ink(Ink.parse(verb, rest, shot: shot)))
        case "note": return rest.isEmpty ? nil : Step(.note(rest))
        case "remember": return rest.isEmpty ? nil : Step(.remember(rest))
        case "recall": return Step(.recall(rest))
        case "resume": return Step(.resume(rest))
        case "type", "text": return rest.isEmpty ? nil : Step.typed(command.rest)
        case "key", "press", "hotkey": return rest.isEmpty ? nil : Step(.key(rest))
        case "open": return address(rest).map { Step(.openURL($0)) }
        case "app": return rest.isEmpty ? nil : Step(.openApp(rest))
        case "wait", "sleep":
            if rest.hasPrefix("until ") { return Step.scheduled(String(rest.dropFirst(6))) }
            return Step.delay(ms: Double(rest) ?? 500)
        case "confirm", "done", "stuck":
            let (words, point) = command.message(shot)
            if verb != "confirm" {
                var step = Step(.done(words, near: point))
                step.stuck = verb == "stuck"
                return step
            }
            return words.isEmpty ? nil : Step(.confirm(words, near: point))
        default: return nil
        }
    }
    private static func unplaced(_ screens: Int, shot: Shot) -> Step {
        var step = Step(.read(shot.point(Double(shot.width) / 2, Double(shot.height) / 2), screens))
        step.placed = false
        return step
    }
    private static func screenCount(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        let count = Int(min(max(value, -30), 30))
        return count == 0 ? 6 : count
    }
    /// A model can write any number, and `Int` ends the app on one that does not fit.
    private static func whole(_ value: Double) -> Int { value.isNaN ? 0 : Int(min(max(value, -1000), 1000)) }
    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
    }
    static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let full = trimmed.contains(":") ? trimmed : "https://" + trimmed
        return URL(string: full) ?? full.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }
    private static func step(_ action: [String: Any], shot: Shot) throws -> Step {
        let note = action["note"] as? String ?? ""
        func point(_ x: String, _ y: String) throws -> CGPoint {
            guard let px = number(action[x]), let py = number(action[y]), px.isFinite, py.isFinite else { throw Issue("Model left out a position") }
            return shot.point(px, py)
        }
        let centre = shot.point(Double(shot.width) / 2, Double(shot.height) / 2)
        let kind = (action["do"] as? String ?? "").lowercased()
        switch kind {
        case "tool": return Step(.tool(ToolCall(action["name"] as? String, action["arguments"], shot: shot)))
        case "click", "double_click", "right_click":
            let count = kind == "double_click" ? 2 : whole(number(action["count"]) ?? 1)
            let right = kind == "right_click" || (action["button"] as? String)?.lowercased() == "right"
            return Step(.click(try point("x", "y"), right: right, count: min(max(count, 1), 3)), note: note)
        case "drag": return Step(.drag(try point("x", "y"), try point("x2", "y2")), note: note)
        case "type", "text":
            guard let text = action["text"] as? String else { throw Issue("Model left out the text to type") }
            return Step(.type(text), note: note)
        case "key", "press", "hotkey":
            guard let keys = action["keys"] as? String ?? action["key"] as? String ?? action["name"] as? String else { throw Issue("Model left out the key") }
            return Step(.key(keys), note: note)
        case "scroll":
            let at = (try? point("x", "y")) ?? centre
            return Step(.scroll(at, dx: whole(number(action["dx"]) ?? 0), dy: whole(number(action["dy"]) ?? 0)), note: note)
        case "scrollto":
            guard let text = action["text"] as? String, !text.isEmpty else { throw Issue("Model left out the words to look for") }
            return Step(.seek(try point("x", "y"), text), note: note)
        case "read":
            guard let value = number(action["screens"] ?? 6), let count = screenCount(value) else { throw Issue("Invalid number of screens") }
            return (try? point("x", "y")).map { Step(.read($0, count), note: note) } ?? unplaced(count, shot: shot)
        case "draw", "label", "erase", "select":
            return Step(.ink(Ink.parse(kind, action["text"] as? String ?? "", shot: shot)))
        case "recall": return Step(.recall(action["text"] as? String ?? ""))
        case "resume": return Step(.resume(action["text"] as? String ?? action["id"] as? String ?? ""))
        case "remember":
            guard let text = action["text"] as? String, !text.isEmpty else { throw Issue("Model left out the preference") }
            return Step(.remember(text))
        case "note":
            guard let text = action["text"] as? String, !text.isEmpty else { throw Issue("Model left out the note") }
            return Step(.note(text), note: note)
        case "open_url":
            guard let url = (action["url"] as? String).flatMap(address) else { throw Issue("Model left out the address") }
            return Step(.openURL(url), note: note)
        case "open_app":
            guard let name = action["name"] as? String, !name.isEmpty else { throw Issue("Model left out the app name") }
            return Step(.openApp(name), note: note)
        case "wait", "sleep":
            if let until = action["until"] {
                guard let step = Step.scheduled(String(describing: until), note: note) else { throw Issue("Invalid check time") }
                return step
            }
            guard let step = Step.delay(ms: number(action["ms"]) ?? 500, note: note) else { throw Issue("Invalid wait") }
            return step
        case "confirm", "done", "stuck":
            let text = action["say"] as? String ?? ""
            let near = try? point("x", "y")
            if kind != "confirm" {
                var step = Step(.done(text, near: near), note: note)
                step.stuck = kind == "stuck"
                return step
            }
            guard !text.isEmpty else { throw Issue("Model left out the question") }
            return Step(.confirm(text, near: near), note: note)
        default: throw Issue("Model asked for an unknown action")
        }
    }
}

import Foundation

struct MemoryTask: Codable, Sendable {
    let id: String
    var revision = 0
    var updated = Date.now
    var source: String
    var request: String
    var steps = [String]()
    var places = [String]()
    var notes = [Int]()
    var pending: String?
    var outcome = "paused after interruption"
    var reply = ""

    init(_ request: String, source: String) {
        id = String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(12))
        self.request = request
        self.source = source
    }
    var resumable: Bool { outcome != "finished" && outcome != "no answer to its question" }
    var transcript: String {
        var lines = ["#\(id) \(source) request: \(request)", "Outcome: \(outcome)"]
        if !reply.isEmpty { lines.append("Assistant: \(reply)") }
        lines += steps
        if let pending { lines.append("No receipt; may already have run: \(pending)") }
        return lines.joined(separator: "\n")
    }
}

struct Preferences: Codable {
    var revision = 0
    var facts = [String: String]()
    var lines: [String] { facts.keys.sorted().map { "\($0): \(facts[$0, default: ""])" } }
}

@MainActor package final class SessionMemory {
    package struct Entry {
        package let id: String
        package let title: String
        package let updated: Date
        init(id: String, last: MemoryTask) {
            self.id = id
            title = String(last.request.prefix(100)).replacingOccurrences(of: "\n", with: " ")
            updated = last.updated
        }
    }
    private let store: MemoryStore?
    private var preferences = Preferences()
    private var workspace = Workspace()
    package var files: [Workspace.File] { workspace.sorted }
    package func editFile(_ args: [String: Any]) throws {
        var next = workspace
        _ = try next.apply(args, bytes: 512)
        guard next.revision != workspace.revision else { return }
        try store?.commit(next, session: selected, receipt: nil)
        workspace = next
        snapshot()
    }
    func file(_ args: [String: Any], bytes: Int, task: inout MemoryTask) throws -> String {
        var next = workspace
        let result = try next.apply(args, bytes: bytes)
        guard next.revision != workspace.revision else { return result }
        var saved = task
        saved.revision += 1; saved.updated = .now; saved.pending = nil
        saved.steps.append("\(saved.steps.count + 1). tool file \(result); do not replay")
        try store?.commit(next, session: selected, receipt: saved)
        workspace = next
        task = saved
        unsaved.remove(saved.id)
        recent.removeAll { $0.id == saved.id }
        recent.insert(saved, at: 0)
        return result
    }
    private(set) var recent = [MemoryTask]()
    private var unsaved = Set<String>()
    package private(set) var selected = UUID().uuidString
    package var warning: ((String) -> Void)?
    package var shared: [String] { preferences.lines }
    package var lastCompletedID: String? { recent.first(where: { $0.outcome == "finished" })?.id }
    package var lastPaused: String? { recent.first?.resumable == true ? recent.first?.request : nil }
    package var temporary: Bool { store == nil }
    package init() { store = nil }
    init(store: MemoryStore) throws {
        self.store = store
        preferences = try store.preferences()
        if let id = try store.selected() {
            selected = id
            recent = try store.page(id).map(\.task)
            workspace = try store.workspace(id)
        } else { try store.select(selected) }
    }
    package static func local() throws -> SessionMemory { try SessionMemory(store: .local()) }

    package func sessions() throws -> [Entry] { try store?.sessions() ?? [] }
    package func select(_ id: String? = nil) throws {
        guard unsaved.isEmpty else { throw Issue("Some work is still only in memory.") }
        let next = id ?? UUID().uuidString
        let previous = try store?.page(next).map(\.task) ?? []
        let files = try store?.workspace(next) ?? Workspace()
        try store?.select(next)
        workspace = files
        selected = next
        recent = previous
        if temporary { preferences = Preferences() }
    }
    func checkpoint(_ task: inout MemoryTask) {
        task.revision += 1
        task.updated = .now
        if let index = recent.firstIndex(where: { $0.id == task.id }) { recent.remove(at: index) }
        recent.insert(task, at: 0)
        guard let store else { return }
        do {
            try store.save(task, in: selected)
            unsaved.remove(task.id)
            if recent.count > 32 { recent = Array(recent.prefix(32)) + recent.dropFirst(32).filter { unsaved.contains($0.id) } }
        } catch {
            task.revision -= 1
            recent[0] = task
            if unsaved.insert(task.id).inserted { warning?("Couldn’t save this task. Its latest steps are only in memory.") }
        }
    }
    func snapshot() {
        do { try store?.snapshotIfDue() }
        catch { warning?("Couldn’t update the local session backup.") }
    }
    func remember(_ words: String) -> String {
        let parts = words.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0].utf8.count <= 48 else { return "FAILED: use remember KEY VALUE with a short key" }
        let key = parts[0].lowercased()
        var next = preferences
        next.facts[key] = parts[1] == "-" ? nil : String(parts[1])
        guard next.lines.joined(separator: "\n").utf8.count <= 1_600 else { return "FAILED: shared preferences full; shorten or replace an existing preference" }
        next.revision += 1
        do { try store?.save(next) }
        catch {
            warning?("Couldn’t save that preference.")
            return "FAILED: could not save that preference"
        }
        preferences = next
        return "updated preference \(key)" + (temporary ? " for this temporary session only" : "")
    }

    func recall(_ query: String, bytes: Int, excluding activeID: String? = nil) async throws -> String {
        let parts = query.split(whereSeparator: \.isWhitespace)
        let session = selected
        if let first = parts.first, first.first == "#" {
            let id = first.dropFirst().lowercased()
            let offset = parts.count == 1 ? 0 : Int(parts[1]) ?? -1
            guard let found = try recent.first(where: { $0.id == id }) ?? store?.page(session, id: id).first?.task else { return "No such task in this session." }
            let text = found.transcript.unicodeScalars
            guard offset >= 0, offset < text.count else { return "Offset outside this task." }
            var page = "", next = offset
            let reserve = "\nMore: recall #\(id) \(text.count)".utf8.count
            for scalar in text.dropFirst(offset) {
                if page.utf8.count + scalar.utf8.count > bytes - reserve { break }
                page.unicodeScalars.append(scalar)
                next += 1
            }
            if next < text.count { page += "\nMore: recall #\(id) \(next)" }
            return page
        }
        var matches = [String]()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matchesPage(_ tasks: [MemoryTask]) -> Bool {
            for task in tasks {
                let text = task.transcript
                guard term.isEmpty || text.localizedCaseInsensitiveContains(term) else { continue }
                var item = "#\(task.id) \(task.outcome) · \(task.request.prefix(100))"
                if !term.isEmpty, let range = text.range(of: term, options: .caseInsensitive) {
                    let start = text.index(range.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
                    item += " · …" + text[start...].prefix(180)
                }
                matches.append(item)
                if matches.count == 6 { return true }
            }
            return false
        }
        if !matchesPage(recent.filter { $0.id != activeID }), let store {
            let seen = Set(recent.map(\.id))
            var cursor = Int64.max
            while selected == session {
                await Task.yield()
                try Task.checkCancellation()
                let page = try store.page(session, before: cursor)
                guard let last = page.last else { break }
                if matchesPage(page.map(\.task).filter { !seen.contains($0.id) }) { break }
                cursor = last.sequence
            }
        }
        return matches.isEmpty ? "No matches in this session." : matches.joined(separator: "\n").clipped(bytes)
    }
}

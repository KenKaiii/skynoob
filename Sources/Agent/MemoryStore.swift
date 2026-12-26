import CryptoKit
import Foundation
import SQLite3

// All access belongs to the session on the main actor. The database contains no plaintext conversation text.
final class MemoryStore {
    private let db: OpaquePointer
    private let key: SymmetricKey
    private let backupURL: URL
    static var failure: Issue { Issue("Saved sessions unavailable. Check the Keychain and free disk space.") }

    static func local() throws -> MemoryStore {
        let folder = URL.applicationSupportDirectory.appending(path: "Skynoob/Memory", directoryHint: .isDirectory)
        let file = folder.appending(path: "sessions.sqlite")
        let account = "session-memory-v1"
        let previous = folder.appending(path: "previous.sqlite")
        if Keychain.read(account) == nil, !FileManager.default.fileExists(atPath: file.path), !FileManager.default.fileExists(atPath: previous.path) {
            let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            Keychain.addIfMissing(bytes.base64EncodedString(), account: account)
        }
        guard let encoded = Keychain.read(account), let bytes = Data(base64Encoded: encoded), bytes.count == 32 else { throw failure }
        if !FileManager.default.fileExists(atPath: file.path), FileManager.default.fileExists(atPath: previous.path) {
            throw Issue("Main archive missing. The previous local snapshot is still available.")
        }
        return try MemoryStore(file: file, key: SymmetricKey(data: bytes))
    }

    init(file: URL, key: SymmetricKey) throws {
        self.key = key
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Foundation shortens /private/var to the /var symlink, which SQLite's NOFOLLOW rightly rejects.
        guard let real = realpath(folder.path, nil) else { throw Self.failure }
        defer { free(real) }
        let resolved = URL(filePath: String(cString: real), directoryHint: .isDirectory)
        let path = resolved.appending(path: file.lastPathComponent).path
        backupURL = resolved.appending(path: "previous.sqlite")
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        guard status == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Issue("Couldn’t open saved sessions (SQLite \(status)).")
        }
        db = handle
        sqlite3_busy_timeout(db, 500)
        try execute("PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;")
        let version = try rows("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first
        switch version {
        case 0:
            try execute("""
            BEGIN IMMEDIATE;
            CREATE TABLE sessions(id TEXT PRIMARY KEY NOT NULL, selected REAL NOT NULL) STRICT;
            CREATE TABLE tasks(
                sequence INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, session TEXT NOT NULL REFERENCES sessions(id) ON DELETE RESTRICT,
                revision INTEGER NOT NULL CHECK(revision > 0), body TEXT NOT NULL CHECK(length(body) > 0)
            ) STRICT;
            CREATE INDEX task_order ON tasks(session, sequence DESC);
            CREATE TABLE preferences(id INTEGER PRIMARY KEY CHECK(id = 1), revision INTEGER NOT NULL CHECK(revision > 0), body TEXT NOT NULL) STRICT;
            PRAGMA user_version=1;
            COMMIT;
            """)
            fallthrough
        case 1:
            try execute("""
            BEGIN IMMEDIATE;
            CREATE TABLE workspaces(
                session TEXT PRIMARY KEY NOT NULL REFERENCES sessions(id) ON DELETE RESTRICT,
                revision INTEGER NOT NULL CHECK(revision > 0), body TEXT NOT NULL CHECK(length(body) > 0)
            ) STRICT;
            PRAGMA user_version=2;
            COMMIT;
            """)
        case 2: break
        default: throw Issue("This session archive needs a newer version of Skynoob.")
        }
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        let status = sqlite3_exec(db, sql, nil, nil, nil)
        guard status == SQLITE_OK else { throw Issue("Couldn’t prepare saved sessions (SQLite \(status)).") }
    }

    private func rows<T>(_ sql: String, _ values: [String] = [], read: (OpaquePointer) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw Self.failure }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, copy) == SQLITE_OK else { throw Self.failure }
        }
        var result = [T]()
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(try read(statement))
            case SQLITE_DONE: return result
            default: throw Self.failure
            }
        }
    }
    private func change(_ sql: String, _ values: [String]) throws {
        _ = try rows(sql, values) { _ in () }
        guard sqlite3_changes(db) == 1 else { throw Issue("Session changed in another window. Reopen Skynoob to reload it.") }
    }
    private func column(_ statement: OpaquePointer, _ index: Int32) throws -> String {
        guard let value = sqlite3_column_text(statement, index) else { throw Self.failure }
        return String(cString: value)
    }
    private func seal(_ value: some Encodable, as identity: String) throws -> String {
        let box = try AES.GCM.seal(JSONEncoder().encode(value), using: key, authenticating: Data(identity.utf8))
        guard let bytes = box.combined else { throw Self.failure }
        return bytes.base64EncodedString()
    }
    private func open<T: Decodable>(_ body: String, as identity: String) throws -> T {
        guard let data = Data(base64Encoded: body) else { throw Self.failure }
        let box = try AES.GCM.SealedBox(combined: data)
        let bytes = try AES.GCM.open(box, using: key, authenticating: Data(identity.utf8))
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    func select(_ id: String) throws {
        try change("INSERT INTO sessions(id, selected) VALUES(?, ?) ON CONFLICT(id) DO UPDATE SET selected=excluded.selected",
                   [id, String(Date.now.timeIntervalSince1970)])
    }
    func selected() throws -> String? {
        try rows("SELECT id FROM sessions ORDER BY selected DESC LIMIT 1") { try column($0, 0) }.first
    }
    func sessions() throws -> [SessionMemory.Entry] {
        try rows("""
        SELECT s.id, t.id, t.revision, t.body, s.selected FROM sessions s LEFT JOIN tasks t ON t.sequence=(
            SELECT sequence FROM tasks WHERE session=s.id ORDER BY sequence DESC LIMIT 1
        ) WHERE t.id IS NOT NULL OR EXISTS(SELECT 1 FROM workspaces w WHERE w.session=s.id) ORDER BY s.selected DESC
        """) { row in
            let session = try column(row, 0)
            if sqlite3_column_type(row, 1) == SQLITE_NULL {
                var entry = MemoryTask("Session files", source: "editor")
                entry.updated = Date(timeIntervalSince1970: sqlite3_column_double(row, 4))
                return SessionMemory.Entry(id: session, last: entry)
            }
            if let last = (try? task(row, session: session)) ?? (try? page(session).tasks.first?.task) { return SessionMemory.Entry(id: session, last: last) }
            var entry = MemoryTask("Can’t be read", source: "archive")
            entry.updated = Date(timeIntervalSince1970: sqlite3_column_double(row, 4))
            return SessionMemory.Entry(id: session, last: entry)
        }
    }
    private func task(_ row: OpaquePointer, session: String) throws -> MemoryTask {
        let id = try column(row, 1), revision = sqlite3_column_int64(row, 2)
        let task: MemoryTask = try open(column(row, 3), as: "\(session):\(id):\(revision)")
        guard task.id == id, task.revision == revision else { throw Self.failure }
        return task
    }
    struct Page {
        let tasks: [(sequence: Int64, task: MemoryTask)]
        /// Where the page after this one starts; nil after the last.
        let next: Int64?
        /// Rows that are kept as they are and could not be opened.
        let unreadable: Int
    }
    func page(_ session: String, before: Int64 = .max, id: String? = nil) throws -> Page {
        let filter = id == nil ? "" : " AND id=?"
        let params = [session, String(before)] + (id.map { [$0] } ?? [])
        let found = try rows("SELECT sequence, id, revision, body FROM tasks WHERE session=? AND sequence<?\(filter) ORDER BY sequence DESC LIMIT 32", params) { row in
            (sequence: sqlite3_column_int64(row, 0), task: try? task(row, session: session))
        }
        let tasks = found.compactMap { row in row.task.map { (sequence: row.sequence, task: $0) } }
        return Page(tasks: tasks, next: found.count == 32 ? found.last?.sequence : nil, unreadable: found.count - tasks.count)
    }
    /// Whether the key opens anything kept here. When it opens nothing the key is wrong, and that is not a damaged row or two.
    func opens() throws -> Bool {
        if let kept = try? preferences(), kept.revision > 0 { return true }
        return try rows("SELECT sequence, id, revision, body, session FROM tasks") { row in (try? task(row, session: column(row, 4))) != nil }.contains(true)
    }
    func save(_ task: MemoryTask, in session: String) throws {
        let body = try seal(task, as: "\(session):\(task.id):\(task.revision)")
        try change("""
        INSERT INTO tasks(id, session, revision, body) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET
          revision=excluded.revision, body=excluded.body WHERE session=excluded.session AND revision=excluded.revision-1
        """, [task.id, session, String(task.revision), body])
    }
    func workspace(_ session: String) throws -> Workspace {
        try rows("SELECT revision,body FROM workspaces WHERE session=?", [session]) { row in
            let revision = sqlite3_column_int64(row, 0)
            let value: Workspace = try open(column(row, 1), as: "files:\(session):\(revision)")
            guard value.revision == revision else { throw Self.failure }
            return value
        }.first ?? Workspace()
    }
    func commit(_ workspace: Workspace, session: String, receipt: MemoryTask?) throws {
        let body = try seal(workspace, as: "files:\(session):\(workspace.revision)")
        try execute("BEGIN IMMEDIATE")
        do {
            try change("""
            INSERT INTO workspaces(session,revision,body) VALUES(?,?,?) ON CONFLICT(session) DO UPDATE SET
                revision=excluded.revision, body=excluded.body WHERE revision=excluded.revision-1
            """, [session, String(workspace.revision), body])
            if let receipt { try save(receipt, in: session) }
            try execute("COMMIT")
        } catch {
            try execute("ROLLBACK")
            throw error
        }
    }
    func preferences() throws -> Preferences {
        try rows("SELECT revision, body FROM preferences WHERE id=1") { row in
            let revision = sqlite3_column_int64(row, 0)
            let value: Preferences = try open(column(row, 1), as: "preferences:\(revision)")
            guard value.revision == revision else { throw Self.failure }
            return value
        }.first ?? Preferences()
    }
    func save(_ preferences: Preferences) throws {
        let body = try seal(preferences, as: "preferences:\(preferences.revision)")
        try change("""
        INSERT INTO preferences(id, revision, body) VALUES(1,?,?) ON CONFLICT(id) DO UPDATE SET
          revision=excluded.revision, body=excluded.body WHERE revision=excluded.revision-1
        """, [String(preferences.revision), body])
    }

    // SQLite's backup API includes committed WAL pages and rolls back the destination if the copy fails.
    // With something unreadable here, the last copy may be the only one that still has it whole, so it is put aside first.
    func snapshotIfDue(damaged: Bool = false) throws {
        if let date = try? backupURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Date.now.timeIntervalSince(date) < 86_400 { return }
        let whole = backupURL.deletingLastPathComponent().appending(path: "before-damage.sqlite"), files = FileManager.default
        if damaged, files.fileExists(atPath: backupURL.path), !files.fileExists(atPath: whole.path) { try files.moveItem(at: backupURL, to: whole) }
        var destination: OpaquePointer?
        defer { sqlite3_close(destination) }
        guard sqlite3_open_v2(backupURL.path, &destination, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let copy = sqlite3_backup_init(destination, "main", db, "main") else { throw Self.failure }
        let result = sqlite3_backup_step(copy, -1)
        guard sqlite3_backup_finish(copy) == SQLITE_OK, result == SQLITE_DONE else { throw Self.failure }
    }
}

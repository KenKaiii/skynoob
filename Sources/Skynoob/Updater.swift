import Agent
import AppKit
import Security

/// Apple's code-signing checks. They alone decide whether a download may take this app's place.
enum Seal {
    /// Signed for handing out: a Developer ID certificate, which only Apple issues.
    private static let handedOut = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

    private static func rule(_ text: String) -> SecRequirement? {
        var made: SecRequirement?
        return SecRequirementCreateWithString(text as CFString, SecCSFlags(), &made) == errSecSuccess ? made : nil
    }
    private static func words(_ status: OSStatus) -> String { SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)" }

    /// The running copy's own requirement (this app, from this developer), and whether it was signed for handing out.
    static func own() -> (rule: SecRequirement, published: Bool)? {
        var running: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &running) == errSecSuccess, let running else { return nil }
        var fixed: SecStaticCode?
        guard SecCodeCopyStaticCode(running, SecCSFlags(), &fixed) == errSecSuccess, let fixed else { return nil }
        var mine: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(fixed, SecCSFlags(), &mine) == errSecSuccess, let mine else { return nil }
        let published = rule(handedOut).map { SecCodeCheckValidity(running, SecCSFlags(), $0) == errSecSuccess } ?? false
        return (mine, published)
    }

    /// Nil when `app` is this same app, whole, signed by the same developer and notarized by Apple. Otherwise what was wrong with it.
    static func refusal(of app: URL) -> String? {
        guard let own = own(), own.published else { return "this copy is not signed for handing out, so nothing can be compared with it" }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, SecCSFlags(), &code) == errSecSuccess, let code else { return "it is not an app" }
        let whole = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures | kSecCSRestrictSymlinks | kSecCSRestrictToAppLike)
        let signed = SecStaticCodeCheckValidityWithErrors(code, whole, own.rule, nil)
        guard signed == errSecSuccess else { return "signature: " + words(signed) }
        guard let notarized = rule("notarized") else { return "the notarization check is unavailable" }
        let ticket = SecStaticCodeCheckValidity(code, SecCSFlags(), notarized)
        return ticket == errSecSuccess ? nil : "not notarized by Apple: " + words(ticket)
    }
}

/// Keeps a downloaded copy current. It asks GitHub for the newest release, downloads it, lets Apple's signature checks decide whether it is
/// this app from this developer, and swaps it in. Nothing that fails a check is installed, and the app never restarts on its own.
@MainActor final class Updater {
    private struct Trouble: Error { let why: String }
    private struct Staged { let version: AppVersion; let app: URL }
    private enum Feed { case release(Release), nothing, trouble(String) }
    private enum Keys {
        static let automatic = "updateAutomatic", checked = "updateChecked", mark = "updateMark", feed = "updateFeed", told = "updateTold", from = "updateFrom"
    }

    static let running = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap { AppVersion($0) }
    private static let home = Bundle.main.bundleURL
    /// Downloads are unpacked and checked here. Only this one folder is ever emptied.
    private static let workshop = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
        .appendingPathComponent("local.skynoob.mac/Update", isDirectory: true)
    private static let web: URLSession = {
        let plain = URLSessionConfiguration.ephemeral
        plain.requestCachePolicy = .reloadIgnoringLocalCacheData
        plain.timeoutIntervalForRequest = 20
        plain.timeoutIntervalForResource = 600
        return URLSession(configuration: plain)
    }()

    let standing: UpdateStanding
    /// Nil for the `--update` probes, which must leave the owner's settings as they are.
    private let store: UserDefaults?
    private let busy: () -> Bool
    private let notice: (String, String) -> Void
    private var staged: Staged?
    private var work: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    private var rounds: Task<Void, Never>?

    /// `busy` says whether a request is running or the microphone is on; `notice` shows one quiet line with an optional second.
    init(store: UserDefaults?, busy: @escaping () -> Bool, notice: @escaping (String, String) -> Void) {
        self.store = store; self.busy = busy; self.notice = notice
        let folder = Self.home.deletingLastPathComponent().path, manager = FileManager.default
        let fixed = (try? Self.home.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? true
        standing = .judge(developerID: Seal.own()?.published == true, path: Self.home.path, readOnly: fixed,
                          writable: Self.home.pathExtension == "app" && manager.isWritableFile(atPath: folder) && manager.isWritableFile(atPath: Self.home.path))
    }

    // MARK: What the menu shows

    /// The version waiting behind “Restart to update”.
    var ready: AppVersion? { staged?.version }
    /// Under “Check for Updates…”: the version, or why this copy stays as it is.
    var summary: String { standing.reason ?? Self.running.map { "Version \($0)" } ?? "Version unknown" }
    var automatic: Bool {
        get { store?.object(forKey: Keys.automatic) as? Bool ?? true }
        set { store?.set(newValue, forKey: Keys.automatic) }
    }

    /// On an ordinary launch: says once that an update went in, clears what an unfinished one left behind, and starts the daily look.
    func start() {
        guard rounds == nil else { return }
        if let from = store?.string(forKey: Keys.from).flatMap({ AppVersion($0) }) {
            store?.removeObject(forKey: Keys.from)
            if let now = Self.running, now > from { notice("Updated to Skynoob \(now)", "") }
        }
        if FileManager.default.fileExists(atPath: Self.workshop.path) {
            // A download that was never installed is fetched again rather than trusted after a restart.
            try? FileManager.default.removeItem(at: Self.workshop)
            store?.removeObject(forKey: Keys.checked)
        }
        guard standing == .ready else { return }
        rounds = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                guard let self else { return }
                if automatic, UpdateFeed.due(last: store?.object(forKey: Keys.checked) as? Date, now: Date()) { check(manual: false) }
                try? await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        }
    }

    /// From the menu: finds, downloads, installs and restarts in one go. On its own: downloads quietly and offers the restart.
    func check(manual: Bool) {
        if staged != nil { if manual { install() }; return }
        guard work == nil else { return }
        guard standing == .ready, let running = Self.running else {
            if manual { notice(standing.reason ?? "This copy can’t update itself", "") }
            return
        }
        work = Task { [weak self] in
            await self?.look(manual: manual, running: running)
            self?.work = nil
            if manual, self?.staged != nil { self?.install() }
        }
    }
    private func look(manual: Bool, running: AppVersion) async {
        if manual { notice("Checking for updates…", "") }
        let found: Release
        switch await feed(UpdateFeed.latest) {
        case .trouble:
            if manual { notice("Couldn’t check for updates", "Check your connection and try again.") }
            return
        case .nothing:
            store?.set(Date(), forKey: Keys.checked)
            if manual { notice("No release to check against", "You have version \(running). Try again later.") }
            return
        case .release(let release): found = release
        }
        store?.set(Date(), forKey: Keys.checked)
        guard UpdateFeed.newer(found, than: running) else {
            if manual { notice("Skynoob is up to date", "Version \(running)") }
            return
        }
        if manual { notice("Downloading Skynoob \(found.version)…", "") }
        switch await stage(found) {
        case .failure:
            if manual { notice("The download didn’t pass its checks.", "Nothing was installed.") }
        case .success(let copy):
            staged = copy
            guard !manual, store?.string(forKey: Keys.told) != copy.version.description else { return }
            store?.set(copy.version.description, forKey: Keys.told)
            notice("Skynoob \(copy.version) is ready", "Restart to update from the menu.")
        }
    }

    /// Swaps the checked copy in and reopens the app. Waits for a running request and an open microphone to finish first.
    func install() {
        guard let copy = staged, work == nil else { return }
        guard !busy() else {
            guard waiting == nil else { return }
            notice("Will restart when this request is finished", "")
            waiting = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, !Task.isCancelled else { return }
                    if !busy() { waiting = nil; install(); return }
                }
            }
            return
        }
        waiting?.cancel(); waiting = nil
        work = Task { [weak self] in
            guard let self else { return }
            do { try await swap(copy) } catch {
                staged = nil; work = nil
                notice("Couldn’t install the update", "This version is still here. Try again later.")
                return
            }
            if let running = Self.running { store?.set(running.description, forKey: Keys.from) }
            guard Self.reopen(["-n", Self.home.path]) else {
                work = nil
                notice("Updated to Skynoob \(copy.version)", "Quit and open Skynoob to finish.")
                return
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: The feed

    private func feed(_ address: String) async -> Feed {
        guard let url = URL(string: address) else { return .trouble("not an address") }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Skynoob", forHTTPHeaderField: "User-Agent")
        // GitHub answers "unchanged" for free when nothing was published since the last look.
        let kept = store?.data(forKey: Keys.feed)
        if kept != nil, let mark = store?.string(forKey: Keys.mark) { request.setValue(mark, forHTTPHeaderField: "If-None-Match") }
        guard let (body, reply) = try? await Self.web.data(for: request), let reply = reply as? HTTPURLResponse else { return .trouble("no answer") }
        switch reply.statusCode {
        case 200:
            guard let release = try? UpdateFeed.release(from: body) else { return .trouble("an answer that could not be read") }
            if let mark = reply.value(forHTTPHeaderField: "ETag") { store?.set(mark, forKey: Keys.mark); store?.set(body, forKey: Keys.feed) }
            return .release(release)
        case 304:
            guard let kept, let release = try? UpdateFeed.release(from: kept) else { store?.removeObject(forKey: Keys.mark); return .trouble("nothing kept to reuse") }
            return .release(release)
        case 404: return .nothing
        default: return .trouble("HTTP \(reply.statusCode)")
        }
    }

    // MARK: Download and checks

    /// Downloads (or takes `file`), unpacks and checks. What it hands back has passed every check; anything else is deleted.
    private func stage(_ release: Release?, file: URL? = nil) async -> Result<Staged, Trouble> {
        let manager = FileManager.default, root = Self.workshop
        func refuse(_ why: String) -> Result<Staged, Trouble> { try? manager.removeItem(at: root); return .failure(Trouble(why: why)) }
        try? manager.removeItem(at: root)
        let archive = root.appendingPathComponent(UpdateFeed.archive), unpacked = root.appendingPathComponent("unpacked", isDirectory: true)
        do {
            try manager.createDirectory(at: unpacked, withIntermediateDirectories: true)
            if let file { try manager.copyItem(at: file, to: archive) } else if let release { try await Self.download(release, to: archive) }
        } catch { return refuse("download: " + ((error as? Trouble)?.why ?? error.localizedDescription)) }
        guard await Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path]) else { return refuse("the archive could not be unpacked") }
        let app = unpacked.appendingPathComponent("Skynoob.app", isDirectory: true)
        let kind = try? app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard (try? manager.contentsOfDirectory(atPath: unpacked.path)) == ["Skynoob.app"], kind?.isDirectory == true, kind?.isSymbolicLink == false else {
            return refuse("the archive holds something other than the app")
        }
        if let why = await Self.inspect(app) { return refuse(why) }
        guard let inside = Self.version(in: app), let running = Self.running else { return refuse("no version to compare") }
        guard release.map({ UpdateFeed.accepts(inside: inside, announced: $0.version, running: running) }) ?? (inside > running) else {
            return refuse("version \(inside) inside, \(release.map { "\($0.version) announced, " } ?? "")\(running) running")
        }
        return .success(Staged(version: inside, app: app))
    }
    private nonisolated static func download(_ release: Release, to archive: URL) async throws {
        let (file, reply) = try await web.download(from: release.archive)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw Trouble(why: "HTTP \((reply as? HTTPURLResponse)?.statusCode ?? 0)") }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        guard size == release.size else { throw Trouble(why: "\(size ?? 0) bytes where \(release.size) were announced") }
        try FileManager.default.moveItem(at: file, to: archive)
    }
    private nonisolated static func run(_ tool: String, _ arguments: [String]) async -> Bool {
        await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let child = Process()
            child.executableURL = URL(fileURLWithPath: tool)
            child.arguments = arguments
            child.standardInput = FileHandle.nullDevice; child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
            child.terminationHandler = { done.resume(returning: $0.terminationStatus == 0) }
            do { try child.run() } catch { child.terminationHandler = nil; done.resume(returning: false) }
        }
    }
    private nonisolated static func inspect(_ app: URL) async -> String? {
        await Task.detached { Seal.refusal(of: app) }.value
    }
    private nonisolated static func version(in app: URL) -> AppVersion? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return (list["CFBundleShortVersionString"] as? String).flatMap { AppVersion($0) }
    }

    // MARK: The swap

    /// The old copy is moved aside and the new one moved in, both renames on one disk. If the new one cannot go in, the old one goes back.
    private func swap(_ copy: Staged) async throws {
        let manager = FileManager.default, home = Self.home
        let side = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home, create: true)
        let fresh = side.appendingPathComponent("Skynoob.app", isDirectory: true), old = side.appendingPathComponent("Skynoob (old).app", isDirectory: true)
        do {
            try manager.moveItem(at: copy.app, to: fresh)
            // Checked again where it now lies, so nothing can have changed between the check and the swap.
            if let why = await Self.inspect(fresh) { throw Trouble(why: why) }
            guard Self.version(in: fresh) == copy.version else { throw Trouble(why: "the version changed") }
            try manager.moveItem(at: home, to: old)
        } catch {
            try? manager.removeItem(at: side)
            throw error
        }
        do { try manager.moveItem(at: fresh, to: home) } catch {
            // If even the way back fails, the old copy stays where it was put and is never deleted.
            do { try manager.moveItem(at: old, to: home) } catch { throw Trouble(why: "the old copy is at \(old.path)") }
            try? manager.removeItem(at: side)
            throw error
        }
        try? manager.removeItem(at: side)
        try? manager.removeItem(at: Self.workshop)
    }
    /// Waits for this copy to quit, then opens what is now in its place. The words after the script are `open`'s own, never read as shell.
    static func reopen(_ arguments: [String]) -> Bool {
        let script = #"trap '' HUP; n=0; while /bin/kill -0 "$1" 2>/dev/null && [ "$n" -lt 300 ]; do /bin/sleep 0.2; n=$((n+1)); done; shift; exec /usr/bin/open "$@""#
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier)] + arguments
        child.standardInput = FileHandle.nullDevice
        return (try? child.run()) != nil
    }

    // MARK: `--update check|stage|install|report`

    /// The same steps as the menu, printed, for checking a build before it is handed out. Reads no key and changes no setting.
    static func probe(_ mode: String) {
        Task { @MainActor in
            let updater = Updater(store: nil, busy: { false }, notice: { title, detail in print("notice: " + (detail.isEmpty ? title : title + " · " + detail)) })
            let passed = await updater.probe(mode)
            fflush(stdout)
            exit(passed ? 0 : 1)
        }
    }
    private func probe(_ mode: String) async -> Bool {
        print("current: \(Self.running.map(\.description) ?? "unknown") at \(Self.home.path)")
        if mode == "report" { return true }
        print("eligible: " + (standing.reason.map { "no · " + $0 } ?? "yes"))
        guard ["check", "stage", "install"].contains(mode) else { print("--update check | stage [--from FILE] | install [--tag vX] | report"); return false }
        var found: Release?
        let file = mode == "stage" ? CommandLine.value("--from").map { URL(fileURLWithPath: $0) } : nil
        if file == nil {
            let tag = CommandLine.value("--tag")
            guard let address = tag.map({ UpdateFeed.tagged($0) }) ?? UpdateFeed.latest else { print("--tag: not a version"); return false }
            switch await feed(address) {
            case .trouble(let why): print("latest: could not ask · " + why); return false
            case .nothing: print("latest: nothing published"); return mode == "check"
            case .release(let release):
                found = release
                let newer = Self.running.map { UpdateFeed.newer(release, than: $0) ? "yes" : "no" } ?? "unknown"
                print("latest: \(release.version) · \(release.size) bytes · \(release.archive.absoluteString)\nnewer: \(newer)")
            }
            if mode == "check" { return true }
        }
        switch await stage(found, file: file) {
        case .failure(let trouble):
            print("verdict: refused · " + trouble.why)
            return false
        case .success(let copy):
            print("verdict: passes · \(copy.version), same app, same developer, notarized")
            guard mode == "install" else { try? FileManager.default.removeItem(at: Self.workshop); return true }
            guard standing == .ready else { print("install: not done · this copy can’t replace itself"); return false }
            do { try await swap(copy) } catch { print("install: failed · " + ((error as? Trouble)?.why ?? error.localizedDescription)); return false }
            let report = FileManager.default.temporaryDirectory.appendingPathComponent("skynoob-update-report.txt")
            FileManager.default.createFile(atPath: report.path, contents: nil)
            print("install: \(copy.version) is in place · the reopened copy reports to \(report.path)")
            return Self.reopen(["-n", "-W", Self.home.path, "--stdout", report.path, "--stderr", report.path, "--args", "--update", "report"])
        }
    }
}

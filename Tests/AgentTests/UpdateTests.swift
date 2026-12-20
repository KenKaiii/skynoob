import Foundation
import Testing
@testable import Agent

@Suite struct UpdateTests {
    /// GitHub's description of a release, cut down to the fields the app reads and a few it must ignore.
    private func feed(tag: String = "v1.0.1", page: String = "https://github.com/KenKaiii/skynoob/releases/tag/v1.0.1",
                      assets: [(name: String, address: String, size: Int)]? = nil) -> Data {
        let listed = assets ?? [
            ("Skynoob.dmg", "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.dmg", 7_244_369),
            ("Skynoob.zip", "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.zip", 6_912_004)
        ]
        let root: [String: Any] = [
            "url": "https://api.github.com/repos/KenKaiii/skynoob/releases/1", "html_url": page, "tag_name": tag, "name": "Skynoob 1.0.1",
            "draft": false, "prerelease": false, "body": "Fixes.",
            "assets": listed.map { ["name": $0.name, "browser_download_url": $0.address, "size": $0.size, "content_type": "application/zip"] as [String: Any] }
        ]
        return (try? JSONSerialization.data(withJSONObject: root)) ?? Data()
    }
    private func version(_ text: String) throws -> AppVersion { try #require(AppVersion(text)) }

    @Test func versionsAreComparedNumberByNumber() throws {
        #expect(try version("1.2.10") > version("1.2.9"))
        #expect(try version("2.0") > version("1.99.99"))
        #expect(try version("v1.2.3") == version("1.2.3"))
        #expect(try version("1.0") == version("1.0.0") && version(" 1.0.0\n").description == "1.0.0")
        #expect(try !(version("1.0.0") < version("1.0")) && version("1.0.1") > version("1.0"))
        for bad in ["", "v", "1..2", "1.2-beta", "latest", "1.2.3.4.5", "１.２", "-1", "1.2.", "1,2", "1.0 (2)", "1234567890"] {
            #expect(AppVersion(bad) == nil, "\(bad)")
        }
    }

    @Test func aReleaseIsReadFromGitHubsDescriptionOfIt() throws {
        let release = try UpdateFeed.release(from: feed())
        #expect(try release.version == version("1.0.1"))
        #expect(release.page.absoluteString == "https://github.com/KenKaiii/skynoob/releases/tag/v1.0.1")
        #expect(release.archive.absoluteString == "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.zip")
        #expect(release.size == 6_912_004)
        #expect(throws: UpdateFault.unreadable) { try UpdateFeed.release(from: Data("<html>rate limited</html>".utf8)) }
        #expect(throws: UpdateFault.unreadable) { try UpdateFeed.release(from: feed(tag: "nightly")) }
    }

    @Test func anArchiveOutsideThisProjectsReleasesIsRefused() {
        let elsewhere = [
            "https://example.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.zip",
            "https://github.com.example.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.zip",
            "http://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.zip",
            "https://github.com/Someone/skynoob/releases/download/v1.0.1/Skynoob.zip",
            "https://github.com/KenKaiii/skynoob/releases/download/../../../../Someone/else/releases/download/v1/Skynoob.zip",
            "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.zip?next=https://example.com",
            "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/extra/Skynoob.zip",
            "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Other.zip"
        ]
        for address in elsewhere {
            #expect(throws: UpdateFault.elsewhere, "\(address)") { try UpdateFeed.release(from: feed(assets: [("Skynoob.zip", address, 10)])) }
        }
        #expect(throws: UpdateFault.elsewhere) { try UpdateFeed.release(from: feed(page: "https://example.com/KenKaiii/skynoob/releases/tag/v1.0.1")) }
    }

    @Test func aReleaseWithoutTheArchiveOrWithAnAbsurdOneIsRefused() {
        let disk = ("Skynoob.dmg", "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.dmg", 7_244_369)
        #expect(throws: UpdateFault.noArchive) { try UpdateFeed.release(from: feed(assets: [disk])) }
        #expect(throws: UpdateFault.noArchive) { try UpdateFeed.release(from: feed(assets: [])) }
        let address = "https://github.com/KenKaiii/skynoob/releases/download/v1.0.1/Skynoob.zip"
        for size in [0, -1, UpdateFeed.limit + 1] {
            #expect(throws: UpdateFault.unreadable) { try UpdateFeed.release(from: feed(assets: [("Skynoob.zip", address, size)])) }
        }
    }

    @Test func onlyAVersionAheadOfTheRunningOneIsOffered() throws {
        let release = try UpdateFeed.release(from: feed())
        #expect(try UpdateFeed.newer(release, than: version("1.0.0")) && UpdateFeed.newer(release, than: version("0.9")))
        #expect(try !UpdateFeed.newer(release, than: version("1.0.1")) && !UpdateFeed.newer(release, than: version("1.1")))
        // What was downloaded must be the announced version, and never a step back.
        #expect(try UpdateFeed.accepts(inside: version("1.0.1"), announced: version("1.0.1"), running: version("1.0.0")))
        #expect(try !UpdateFeed.accepts(inside: version("1.0.0"), announced: version("1.0.1"), running: version("0.9")))
        #expect(try !UpdateFeed.accepts(inside: version("1.0.1"), announced: version("1.0.1"), running: version("1.0.1")))
        #expect(try !UpdateFeed.accepts(inside: nil, announced: version("1.0.1"), running: version("1.0.0")))
    }

    @Test func theFeedIsAskedOnceADay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(UpdateFeed.due(last: nil, now: now))
        #expect(!UpdateFeed.due(last: now.addingTimeInterval(-23 * 3600), now: now))
        #expect(UpdateFeed.due(last: now.addingTimeInterval(-25 * 3600), now: now))
        #expect(UpdateFeed.due(last: now.addingTimeInterval(3600), now: now))
        #expect(UpdateFeed.tagged("v1.0.0") == "https://api.github.com/repos/KenKaiii/skynoob/releases/tags/v1.0.0" && UpdateFeed.tagged("../x") == nil)
    }

    @Test func aCopyThatCannotReplaceItselfSaysWhy() {
        let home = "/Applications/Skynoob.app"
        #expect(UpdateStanding.judge(developerID: true, path: home, readOnly: false, writable: true) == .ready)
        #expect(UpdateStanding.judge(developerID: false, path: home, readOnly: false, writable: true).reason == "Built from source")
        let moved = "/private/var/folders/ab/T/AppTranslocation/1F2E/d/Skynoob.app"
        #expect(UpdateStanding.judge(developerID: true, path: moved, readOnly: false, writable: true) == .unmoved)
        let onDisk = UpdateStanding.judge(developerID: true, path: "/Volumes/Skynoob/Skynoob.app", readOnly: true, writable: false)
        #expect(onDisk.reason == "Move Skynoob to Applications to get updates")
        #expect(UpdateStanding.judge(developerID: true, path: home, readOnly: false, writable: false) == .locked)
        #expect(UpdateStanding.ready.reason == nil)
    }
}

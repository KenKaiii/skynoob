import Foundation
import Testing
@testable import Agent

@Suite struct LinkTests {
    @Test func requestsWithKeysNeverReachADiskCache() {
        #expect(Link.configuration.urlCache == nil)
    }

    @Test func onlyTheOldCacheIsRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), manager = FileManager.default
        defer { try? manager.removeItem(at: folder) }
        for inner in ["fsCachedData", "Update"] {
            try manager.createDirectory(at: folder.appendingPathComponent(inner), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent(inner + "/file"))
        }
        for file in ["Cache.db", "Cache.db-shm", "Cache.db-wal", "other.db"] { try Data("x".utf8).write(to: folder.appendingPathComponent(file)) }
        Link.removeOldCache(in: folder)
        #expect(try manager.contentsOfDirectory(atPath: folder.path).sorted() == ["Update", "other.db"])
        #expect(manager.fileExists(atPath: folder.appendingPathComponent("Update/file").path))
        // Nothing there to remove is not a failure.
        Link.removeOldCache(in: folder)
    }

    @Test func aReportCarriesTheVersionsAndNothingElse() throws {
        let page = try #require(URLComponents(string: Doors.report(version: "1.0.0", system: "27.2.1")))
        #expect(page.host == "github.com" && page.path == "/KenKaiii/skynoob/issues/new" && page.queryItems?.count == 1)
        #expect(page.queryItems?.first?.value?.hasSuffix("Skynoob 1.0.0 · macOS 27.2.1") == true)
    }
}

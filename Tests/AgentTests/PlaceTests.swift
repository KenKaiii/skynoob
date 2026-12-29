import Foundation
import Testing
@testable import Agent

@Suite struct PlaceTests {
    @Test func theReleasedAppKeepsTheLoginsAndSessionsItAlwaysHad() {
        #expect(Place.id(of: "local.skynoob.mac") == "local.skynoob.mac")
        #expect(Place.folder(for: "local.skynoob.mac").path == URL.homeDirectory.path + "/Library/Application Support/Skynoob")
        #expect(Place.updates(for: "local.skynoob.mac").path == URL.homeDirectory.path + "/Library/Caches/local.skynoob.mac/Update")
    }
    @Test func anyOtherCopyKeepsItsOwnApart() {
        for bundle in ["local.skynoob.dev", "local.skynoob.mac.practice", "com.apple.dt.xctest.tool", nil] {
            #expect(Place.id(of: bundle) == Place.built)
        }
        #expect(Place.folder(for: Place.built).path != Place.folder(for: Place.released).path)
        #expect(Place.updates(for: Place.built).path != Place.updates(for: Place.released).path)
        #expect(Place.id == Place.built, "the tests themselves must never reach the owner's data")
    }
}

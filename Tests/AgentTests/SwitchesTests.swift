import Foundation
import Testing
@testable import Agent

struct SwitchesTests {
    @Test func aHandedOutCopyTakesOnlyWhatItStartsItselfWith() {
        func kept(_ words: String...) -> [String] { Array(Switches.kept(["app"] + words, published: true).dropFirst()) }
        #expect(kept("--say", "open Notes").isEmpty)
        #expect(kept("--do", "click 1,2", "--setup", "model", "--listen", "--tune", "keys=2") == ["--setup", "model"])
        #expect(kept("--practice", "10", "20") == ["--practice", "10", "20"])
        #expect(kept("--allowed", "--say", "open Notes") == ["--allowed"])
        #expect(kept("--update", "install", "--tag", "v1.2.0") == ["--update", "install", "--tag", "v1.2.0"])
        #expect(kept("--update", "stage", "--from", "/tmp/a.zip", "--keep", "/tmp") == ["--update", "stage", "--from", "/tmp/a.zip"])
        #expect(kept("--tag", "--say", "open Notes") == ["--tag"])
    }
    @Test func theOwnersOwnBuildTakesThemAllAndAPlainLaunchChecksNoSignature() {
        let words = ["app", "--say", "open Notes", "--tune", "keys=2"]
        #expect(Switches.kept(words, published: false) == words)
        var asked = false
        func published() -> Bool { asked = true; return true }
        #expect(Switches.kept(["app"], published: published()) == ["app"] && !asked)
    }
}

struct ModelListTests {
    @Test func aListThatCannotBeReadIsPutAsideAndNotWrittenOver() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "models.json"), broken = Data(#"[{"name":"mine","address""#.utf8)
        try broken.write(to: file)
        let model = ModelChoice(name: "new", address: "http://localhost:1/v1", model: "m")
        #expect(ModelStore.save([model], to: file) && ModelStore.save([model, model], to: file))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path), aside = try #require(names.first { $0.hasPrefix("models-unreadable") })
        #expect(names.count == 2)
        #expect(try Data(contentsOf: folder.appending(path: aside)) == broken)
        #expect(try JSONDecoder().decode([ModelChoice].self, from: Data(contentsOf: file)).count == 2)
    }
}

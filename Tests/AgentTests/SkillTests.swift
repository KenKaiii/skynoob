import Foundation
import Testing
@testable import Agent

@MainActor @Suite struct SkillTests {
    @Test func discoverEnableAndLoadOnlyRequestedText() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let dir = folder.appending(path: "draft", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "SKILL.md")
        let metadata = "---\nname: draft\ndescription: Check structure\n---\n"
        try (metadata + "Use headings").write(to: file, atomically: true, encoding: .utf8)
        try "Unused script".write(to: dir.appending(path: "script.sh"), atomically: true, encoding: .utf8)
        let tools = DesktopTools()
        try tools.addSkills(folder)
        let skill = try #require(tools.skills.first)
        #expect(!skill.enabled && tools.catalog.isEmpty)
        let call = ToolCall("skill", ["name": "draft"], shot: Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero))
        await #expect(throws: Issue.self) { try await tools.run(call) }
        try tools.setSkill(skill.id, enabled: true)
        #expect(tools.catalog.contains("Check structure") && !tools.catalog.contains("headings"))
        try (metadata + "Revised workflow").write(to: file, atomically: true, encoding: .utf8)
        #expect(try await tools.run(call) == "Revised workflow")
        try tools.setSkill(skill.id, enabled: false)
        #expect(tools.catalog.isEmpty)
    }
}

extension SkillTests {
    private func command(_ args: [String: Any]) -> ToolCall {
        ToolCall("skills", args, shot: Shot(jpeg: Data(), width: 1, height: 1, bounds: .zero))
    }
    @Test func workflowPersistsPrivatelyAndCannotOverwriteOrEscape() async throws {
        let id = UUID().uuidString, folder = URL.temporaryDirectory.appending(path: id)
        let defaults = try #require(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id); try? FileManager.default.removeItem(at: folder) }
        let first = DesktopTools(defaults: defaults, folder: folder)
        let create = command(["op": "create", "name": "compare", "description": "Compare two documents", "instructions": "Check headings.\nCompare totals."])
        _ = try await first.run(create)
        let saved = try #require(first.skills.first)
        #expect(saved.enabled && saved.id.lastPathComponent == "SKILL.md")
        #expect(try String(contentsOf: saved.id, encoding: .utf8).contains("Compare totals."))
        #expect(first.catalog.contains("Compare two documents") && !first.catalog.contains("Compare totals."))
        let reloaded = DesktopTools(defaults: defaults, folder: folder)
        #expect(try reloaded.skills.first?.instructions() == "Check headings.\nCompare totals.")
        await #expect(throws: Issue.self) { try await reloaded.run(create) }
        for (name, detail) in [("../../sneak", "normal"), ("more", "description\n---\nextra"), ("empty", "")] {
            let invalid = command(["op": "create", "name": name, "description": detail, "instructions": "sample"])
            await #expect(throws: Issue.self) { try await reloaded.run(invalid) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
        let transient = DesktopTools(defaults: defaults, temporary: true, folder: folder)
        _ = try await transient.run(command(["op": "create", "name": "temp", "description": "Sort a list", "instructions": "Verify the order."]))
        let temporary = try #require(transient.skills.last)
        #expect(!FileManager.default.fileExists(atPath: temporary.id.path))
        #expect(try temporary.instructions() == "Verify the order.")
        #expect(DesktopTools(defaults: defaults, folder: folder).skills.map(\.name) == ["compare"])
    }
    @Test func importRequiresValidWorkflowAndDoesNotReenableDisabledSkill() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "SKILL.md")
        try "---\nname: tidy\ndescription: Clean up a list\n---\nSort by label.".write(to: file, atomically: true, encoding: .utf8)
        let tools = DesktopTools(), add = command(["op": "import", "path": file.path])
        _ = try await tools.run(add)
        let saved = try #require(tools.skills.first)
        #expect(saved.enabled && tools.catalog.contains("tidy"))
        try tools.setSkill(saved.id, enabled: false)
        await #expect(throws: Issue.self) { try await tools.run(add) }
        #expect(tools.catalog.isEmpty)
    }
}

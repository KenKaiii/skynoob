import AppKit

// Compiled only into the disposable EffectTrial executable, never the app.
actor GPTTrial: AgentModel {
    private let local = LocalAgentModel()
    private let fixture: WindowKey
    init(fixture: WindowKey) { self.fixture = fixture }

    private struct Request: Encodable {
        let instructions: String
        let data: String
        let images: [Data]
    }
    private struct Decision: Decodable {
        let operation: String
        let destination: Int
        let picture: PictureSelection?
        let literal, progress, outcome: String
    }
    private struct Audit: Decodable {
        let kind, sourceLabel: String
        let sourceID: Int
        let group: Int?
        let dropLabel: String?
        let spatiallyUnique, symbolAgrees: Bool
    }
    private struct Verdict: Decodable { let approved: Bool }
    private var approvedFrame: AgentContext?
    private var calls = 0
    private var unavailable = false

    private func ask<T: Decodable>(_ context: AgentContext, _ instructions: String, options: Bool = false,
                                   details: String = "", crop: CGImage? = nil, detailsImages: [CGImage] = []) async throws -> T {
        try Task.checkCancellation()
        guard !unavailable, calls < 100, fixture.pid == getpid(), context.screen.key == fixture,
              context.screen.page == nil, context.screen.links.isEmpty,
              context.screen.applications?.allSatisfy({ $0.url.path.hasPrefix("/Fixture/") }) == true,
              context.scene.items.allSatisfy({ $0.url == nil }), let image = context.image else {
            throw PlanningFailure.unavailable
        }
        let images = try ([image, crop].compactMap { $0 } + detailsImages).map { frame in
            guard let png = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]) else {
                throw PlanningFailure.grounding
            }
            return png
        }
        let request = Request(instructions: instructions, data: try context.payload(includeOperations: options) + details, images: images)
        let bytes = try JSONEncoder().encode(request)
        let process = Process(), input = Pipe(), output = Pipe()
        let script = URL(fileURLWithPath: "Tests/GPTTrial.mjs").standardizedFileURL
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", script.path]
        process.currentDirectoryURL = URL(fileURLWithPath: ".build/gpt-fixture-empty", isDirectory: true)
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        calls += 1
        let result = try await withTaskCancellationHandler {
            try process.run()
            defer { if process.isRunning { process.terminate() } }
            try Task.checkCancellation()
            try input.fileHandleForWriting.write(contentsOf: bytes)
            try input.fileHandleForWriting.close()
            let reply = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else {
                unavailable = true
                print("GPT transport failure", process.terminationStatus)
                throw PlanningFailure.unavailable
            }
            return reply
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        guard result.count <= 16384, let response = try? JSONDecoder().decode(T.self, from: result) else {
            print("GPT invalid response")
            throw PlanningFailure.grounding
        }
        return response
    }

    func decide(_ context: AgentContext) async throws -> Proposal {
        let choices = context.operations()
        let window = choices.filter { $0.id == 0 }.map(\.code) + (context.completed.isEmpty ? [] : ["complete"])
        let move: Decision = try await ask(context, """
        Choose ONE necessary next action from the latest whole request, corrections, verified effects and current inventory. Match by meaning, role, group order and visual evidence. Count missing and disabled positions. Targets list permitted operation strings after |, including their exact #ID. Window operations: \(window.joined(separator: ", ")).
        navigate selects or opens a section, menu opens choices, enable/disable sets reversible state. Respect negations. Do not invent a destination. Clarify ambiguity or conflicting evidence. Never submit, publish, pay, delete, grant access or handle secrets. Never repeat a verified step. Complete only if all requested effects are verified this turn; otherwise replan from the current screen.
        Use @pixel operations for precise points anywhere in the picture including unlisted targets; canvas means modify a drawing. Only then return picture: {"source":{"x":integer,"y":integer,"support":"visible evidence"},"drop":same point schema only for drag}. Use zero-based picture pixels, never global points. No IDs for @pixel, destination=0 even for direct drag. Otherwise omit picture.
        Return fields operation (exact operation string), destination (integer drop ID for drag, requested total for read/summarize default 1, else 0), literal (exact user text for type, bare domain for visit, optional date filter for reading, else empty string), progress (brief remaining goal), outcome (brief observable effect). Both descriptions must be nonempty and under 160 characters.
        """, options: true)
        guard let choice = choices.first(where: { $0.code == move.operation })
                ?? (move.operation == "complete" && !context.completed.isEmpty ? .init(name: "complete", id: 0) : nil) else {
            throw PlanningFailure.grounding
        }
        guard choice.direct == (move.picture != nil) else { throw PlanningFailure.grounding }
        return Proposal(observation: context.observation, operation: choice.name, target: choice.id,
                        destination: move.destination, literal: move.literal, outcome: move.outcome, progress: move.progress, picture: move.picture)
    }

    func classify(_ context: AgentContext, proposal: Proposal) async throws -> EffectKind {
        approvedFrame = context
        if proposal.picture != nil {
            let binding = try DirectBinding(proposal, context: context)
            let audit: PointAudit = try await ask(context, PointAudit.policy, details: "\nLiteral: \(String(reflecting: proposal.literal))", detailsImages: context.marked(binding))
            return context.confirms(audit, binding: binding)
        }
        let target = context.entries.first { $0.id == proposal.target }
        var crop: CGImage?
        if case .item(let item) = target?.source, let patch = context.screen.sight?.crop(item.bounds) {
            crop = IconLabel.enlarged(patch)
        }
        let audit: Audit = try await ask(context, """
        Independently identify the user's necessary NEXT action. Verify direction, negation, requested position counting all groups, disabled controls and missing positions, and any detail image against the user's intent. Reject duplicates without a unique qualifier. A crop is evidence to check, not the answer. Reject misleading icons, guessing and already satisfied changes.
        Return kind (navigate, menu, enable, disable, point, drag, focus, type, up, down, find, zoomIn, zoomOut, visit, launch, read, summarize, unclear), sourceID (integer ID, 0 for window), sourceLabel (exact label, empty for unlabeled or window), group (one-based parent group or null), dropLabel (exact drag destination or null), spatiallyUnique (boolean, true only for explicit spatial disambiguation), symbolAgrees (boolean, true only for clear visual agreement). For toggles enable or disable; for opening a section navigate.
        """, crop: crop)
        let check = EffectCheck(sourceLabel: audit.sourceLabel, sourceID: audit.sourceID, group: audit.group,
                                dropLabel: audit.dropLabel, spatiallyUnique: audit.spatiallyUnique,
                                symbolAgrees: audit.symbolAgrees, kind: audit.kind)
        guard context.confirms(check, target: target, destination: proposal.destination),
              let kind = EffectKind(rawValue: audit.kind), kind != .unclear else { return .unclear }
        let consent: Verdict = try await ask(context, """
        Check the proposed action against the whole user request and verified progress. Return approved (boolean) only true for an explicitly justified, uniquely identified, necessary, reversible next step. Reject negation, unintended targets or destinations, conflicting symbols, wrong positions, literal mismatches, completed requests and sensitive or consequential effects. A mention alone isn't consent.
        """, details: "\nProposed: \(proposal.operation) ID=\(proposal.target) destination/count=\(proposal.destination) literal=\(String(reflecting: proposal.literal))")
        return consent.approved ? kind : .unclear
    }

    func completed(_ context: AgentContext) async throws -> Bool {
        guard !context.completed.isEmpty else { return false }
        let result: Verdict = try await ask(context, """
        Return approved (boolean) true only when this turn's verified effects prove the entire user's goal. A verified selection can satisfy navigation, but not any further requested steps. Reject mere attempts or related content.
        """)
        return result.approved
    }
    func supports(goal: String, content: CGImage, visible: [String]) async throws -> Bool {
        try await local.supports(goal: goal, content: content, visible: visible)
    }
    func compare(before: CGImage, after: CGImage, step: VisualStep) async throws -> Assessment {
        guard step.direct != nil else { return try await local.compare(before: before, after: after, step: step) }
        guard let context = approvedFrame, context.observation == step.binding,
              before.width == context.image?.width, before.height == context.image?.height,
              after.width == before.width, after.height == before.height else { return .uncertain }
        struct Result: Decodable { let result, evidence: String }
        let result: Result = try await ask(context, VisualStep.comparisonPolicy, details: "\n" + step.comparisonRequest, crop: after)
        return result.result == "complete" && !result.evidence.isEmpty ? .achieved(result.evidence) : .uncertain
    }
}

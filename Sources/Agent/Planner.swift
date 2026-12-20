import Foundation
import FoundationModels

package struct Issue: LocalizedError, Sendable {
    let message: String
    package init(_ message: String) { self.message = message }
    package var errorDescription: String? { message }
}

package struct Control: Codable, Equatable, Sendable {
    package let id: Int
    package let role: String
    package let label: String
    package init(_ id: Int, _ role: String, _ label: String) {
        self.id = id
        self.role = role
        self.label = label
    }
}

package struct Screen: Equatable, Sendable {
    var authorized: Action?
    var applications: [InstalledApp]?
    var observation = UUID()
    var atBottom = false
    var page: URL?
    var verifiedVisit: URL?
    var links: [Int: URL] = [:]
    var viewport: CGRect?
    var key: WindowKey?
    var blocks: [Block] = []
    var pixels: [Int: Block] = [:]
    var memory = AgentMemory()
    var activeGoal: String?
    var sight: Sight?
    var frameTime: Double?
    var scale: CGFloat?
    package static func == (lhs: Screen, rhs: Screen) -> Bool {
        lhs.atBottom == rhs.atBottom && lhs.page == rhs.page && lhs.links == rhs.links &&
            lhs.viewport == rhs.viewport && lhs.revision == rhs.revision && lhs.window == rhs.window &&
            lhs.key == rhs.key && lhs.controls == rhs.controls && lhs.blocks == rhs.blocks &&
            lhs.pixels == rhs.pixels
    }
    let revision: UInt64
    package let window: String
    package let controls: [Control]
    package init(_ window: String, _ controls: [Control], revision: UInt64 = 0) {
        self.revision = revision
        self.window = window
        self.controls = controls
    }
}

package enum Action: Sendable, Equatable {
    case visit(URL, fromLink: Bool = false)
    case search(Int, URL, String)
    case visual(Int)
    case interact(VisualStep)
    case launch(String)
    case inspect
    case read(Int, String?, Bool, Int)
    case unsupported
    case open(Int)
    case press(Int)
    case focus(Int)
    case type(Int, String)
    case shortcut(String)
    case scroll(Int, String)
    case clarify
    case done
}

extension Planner {
    func infer(_ context: AgentContext, trace: TurnTrace) async throws -> Proposal {
        trace.emit(.model)
        do {
            let proposal = try await visualModel.decide(context)
            try Task.checkCancellation()
            trace.binding.value.withLock { $0 = proposal.picture == nil ? proposal.target : -1 }
            trace.emit(.result)
            return proposal
        } catch {
            trace.emit(.failure)
            throw error
        }
    }
}

package actor Planner {
    nonisolated let visualModel: any AgentModel
    private let inventory: ControlScene.Read
    package init() { visualModel = LocalAgentModel(); inventory = VisibleControls.inventory }
    init(model: any AgentModel, inventory: @escaping ControlScene.Read = VisibleControls.inventory) {
        visualModel = model; self.inventory = inventory
    }
    package func prepare() async throws {
        if visualModel is JevModel { return }
        guard case .available = SystemLanguageModel.default.availability else { throw Issue("Local model unavailable. Check Apple Intelligence settings.") }
        if let local = visualModel as? LocalAgentModel { await local.prepare() }
    }
    package func next(_ speech: String, screen: Screen, completed: [String] = [], earlier: String? = nil, final: Bool = true) async throws -> [Action] {
        try Task.checkCancellation()
        guard final, !speech.isEmpty else { return [.clarify] }
        var observed = screen
        if let earlier, earlier != speech, observed.memory.turns.last != earlier { observed.memory.turns.append(earlier) }
        var scene = ControlScene()
        if let view = screen.sight {
            scene = try inventory(view)
            try scene.augment(view)
        }
        let context = try AgentContext(goal: speech, screen: observed, scene: scene, completed: completed)
        let trace = TurnTrace.current ?? TurnTrace(version: screen.memory.revision, observation: screen.observation, start: ProcessInfo.processInfo.systemUptime)
        do {
            let proposal = try await infer(context, trace: trace)
            return try await validate(proposal, context: context)
        }
        catch Authorization.Reason.target {
            trace.emit(.policy, .target)
            return [.clarify]
        } catch {
            trace.emit(.policy, error as? Authorization.Reason ?? .target)
            throw error
        }
    }
    private func validate(_ proposal: Proposal, context: AgentContext) async throws -> [Action] {
        let action = try VisualPlanner.resolve(proposal, in: context)
        switch action {
        case .clarify, .inspect, .unsupported: return [action]
        case .done:
            guard try await visualModel.completed(context) else { throw AgentFailure.verification }
            try Task.checkCancellation()
            return [action]
        case .interact(let step) where step.input == .submit: throw Authorization.Reason.submission
        default: break
        }
        let effect = try await visualModel.classify(context, proposal: proposal)
        try Task.checkCancellation()
        guard effect != .unclear, effect.rawValue == (proposal.operation == "hover" ? "point" : proposal.operation) else { throw Authorization.Reason.target }
        if case .interact(var step) = action {
            step.assessed = effect
            if step.direct != nil && step.referenceHit == nil && step.destinationHit == nil {
                TurnTrace.current?.binding.value.withLock { $0 = -2 }
            }
            return [.interact(step)]
        }
        return [action]
    }
}

import Agent
import AppKit

@MainActor final class ModelMenu: NSObject {
    private var writers = [ModelRankings.Entry](), decisions = [ModelRankings.Entry]()
    private var refresh: Task<Void, Never>?
    private var missing = Set<ModelRankings.Role>()
    private var selection: MicItem?
    private var lastFetch: Date?
    private var showing: ModelRankings.Role?
    private weak var dropdown: NSMenu?

    func update() {
        guard refresh == nil else { return }
        refresh = Task { [weak self] in
            let result = await ModelRankings.fetch()
            guard let self else { return }
            refresh = nil; lastFetch = Date(); missing.removeAll()
            if result.writers.isEmpty { missing.insert(.main) } else { writers = result.writers }
            if result.decisions.isEmpty { missing.insert(.decision) } else { decisions = result.decisions }
            if let dropdown, let showing, let note = dropdown.items.first(where: { $0.tag == 1 }) {
                note.title = info(for: showing) ?? "Updated · Reopen for latest rankings"
            }
        }
    }
    private func info(for role: ModelRankings.Role) -> String? {
        if refresh != nil { return "Refreshing rankings…" }
        return missing.contains(role) ? "Couldn’t refresh rankings" : nil
    }
    func title(_ model: DecisionModel) -> String { decisions.first { $0.id == model.id }?.name ?? model.title }

    func pick(_ role: ModelRankings.Role, owner: App, at button: MenuButton) -> MicItem? {
        if lastFetch == nil || missing.contains(role) || (lastFetch?.timeIntervalSinceNow ?? 0) < -300 { update() }
        let menu = NSMenu(title: button.item.title)
        menu.autoenablesItems = false
        menu.minimumWidth = button.bounds.width - 20
        let choices = role == .main ? mainChoices(owner) : decisionChoices(owner)
        for choice in choices {
            if case .separator = choice.kind { menu.addItem(.separator()); continue }
            if choice.isHeading { menu.addItem(.sectionHeader(title: choice.title)); continue }
            let item = NSMenuItem(title: choice.title, action: #selector(choose), keyEquivalent: "")
            item.target = self; item.representedObject = choice; item.isEnabled = choice.enabled
            if choice.title == info(for: role), refresh != nil { item.tag = 1 }
            if case .check(true) = choice.kind { item.state = .on }
            menu.addItem(item)
        }
        selection = nil; dropdown = menu; showing = role
        defer { selection = nil; dropdown = nil; showing = nil }
        menu.popUp(positioning: nil, at: CGPoint(x: 10, y: button.bounds.height - 2), in: button)
        return selection
    }
    @objc private func choose(_ item: NSMenuItem) { selection = item.representedObject as? MicItem }

    private func mainChoices(_ owner: App) -> [MicItem] {
        let signedIn = owner.menuSignedIn, custom = owner.chosen, keyed = owner.openRouterKey != nil
        let route = owner.route(signedIn: signedIn), saved = ModelStore.load()
        let plan = signedIn ? "GPT-6.1 Terra · Your plan" : "GPT-6.1 Terra · Login required"
        var items = [MicItem(plan, .check(route == .login), enabled: signedIn, stay: true) { $0.useGPT() }]
        if !saved.isEmpty { items.append(MicItem("Your models", .heading)) }
        for choice in saved {
            let label = choice.throughOpenRouter ? choice.name + " · OpenRouter" : choice.name
            items.append(MicItem(label, .check(choice == custom), stay: true) { $0.useModel(choice.name) })
        }
        items.append(MicItem("OpenRouter · Pay per request", .heading))
        if !signedIn {
            items.append(MicItem("GPT-6.1 Terra", .check(route == .openRouter), enabled: keyed, stay: true) { $0.useOpenRouter() })
        }
        if !keyed { items.append(MicItem("Add OpenRouter key…") { $0.setKey() }) }
        let suggested = writers.filter { entry in !saved.contains { $0.throughOpenRouter && $0.model == entry.id } }
        if !suggested.isEmpty { items.append(MicItem("Computer use · OSWorld 2", .heading)) }
        for entry in suggested {
            items.append(MicItem(entry.name, enabled: keyed) { $0.addRanked(entry) })
        }
        if let info = info(for: .main) { items.append(MicItem(info, enabled: false)) }
        items.append(.divider)
        items.append(MicItem("Add a model…") { $0.addModel() })
        if let custom { items.append(MicItem("Remove " + custom.name) { $0.removeModel() }) }
        return items
    }
    private func decisionChoices(_ owner: App) -> [MicItem] {
        let signedIn = owner.menuSignedIn, keyed = owner.openRouterKey != nil
        let picker = DecisionModel.configured(owner.pick, picker: owner.picker, signedIn: signedIn)
        let required = owner.pick == ModelRoute.paid && !signedIn
        var items = [MicItem(required ? "Required for OpenRouter GPT" : "Off", .check(picker == nil), enabled: !required, stay: true) { $0.usePicker(nil) }]
        if !keyed { items.append(MicItem("Add OpenRouter key…") { $0.setKey() }) }
        func option(_ model: DecisionModel) -> MicItem {
            MicItem(title(model), .check(model == picker), enabled: keyed, stay: true) { if model != picker { $0.usePicker(model) } }
        }
        let ranked = decisions.compactMap { DecisionModel(rawValue: $0.id) }
        if !ranked.isEmpty {
            items.append(MicItem("OpenRouter · AA Decision Index", .heading))
            items += ranked.map(option)
        }
        if let info = info(for: .decision) { items.append(MicItem(info, enabled: false)) }
        var others = DecisionModel.allCases.filter { !ranked.contains($0) }
        if let picker, !others.contains(picker), !ranked.contains(picker) { others.append(picker) }
        if !others.isEmpty {
            items.append(MicItem("Other options", .heading))
            items += others.map(option)
        }
        items.append(.divider)
        items.append(MicItem("Other decision model…", enabled: keyed) { $0.otherDecisionModel() })
        return items
    }
}

import AppKit

struct ControlScene: Sendable {
    typealias Item = VisibleReference.Candidate
    typealias Read = @Sendable (Sight) throws -> ControlScene
    var items = [Item]()
    var cards = [CGRect]()
    var checkPoint: @Sendable (CGPoint, Item?) throws -> Void = { _, _ in }
    var sourcePage: @Sendable (CGPoint) -> URL? = { _ in nil }

    mutating func addLabels(from view: Sight) {
        guard let window = view.frontWindow else { return }
        for row in view.blocks where row.kind != .icon && row.confidence >= 0.8 && window.bounds.contains(row.bounds) &&
            !row.text.tokens.isEmpty && row.text.count <= 56 && !row.text.contains(where: \.isNewline) {
            // Group captions are reading evidence, not independent controls.
            guard !cards.contains(where: { $0.intersects(row.bounds) }),
                  !items.contains(where: { $0.bounds.contains(row.center) }) else { continue }
            items.append(Item(role: "visualLabel", name: row.text, bounds: row.bounds, toolbar: view.toolbar(row)))
        }
    }

    mutating func bindRepeatedGroups(_ groups: [[CGRect]]) {
        let sets = groups.filter { boxes in
            ControlScene(cards: boxes).orderedCards() != nil
        }
        guard sets.count == 1, let boxes = sets.first else { return }
        cards = boxes
        for i in items.indices where items[i].card == nil {
            items[i].card = boxes.first { $0.contains(items[i].bounds) }
        }
    }

    // Rank the containers, never the subset that happens to contain an enabled match.
    func orderedCards() -> [CGRect]? {
        var rest = cards
        guard let first = rest.first, (2...40).contains(rest.count), rest.allSatisfy({ rect in
            rect.width >= 100 && rect.height >= 48 && abs(rect.width-first.width) <= first.width * 0.25 &&
                rest.filter { $0.intersects(rect) }.count == 1
        }) else { return nil }
        var result = [CGRect]()
        while let y = rest.map(\.minY).min() {
            let row = rest.filter { $0.minY <= y + 8 }.sorted { $0.minX < $1.minX }
            if let left = result.first, abs(row[0].minX - left.minX) > 12 { return nil }
            result += row
            rest.removeAll { $0.minY <= y + 8 }
        }
        return result
    }

    func peers(of item: Item) -> [Item] {
        items.filter { $0.card == item.card && $0.name.caseInsensitiveCompare(item.name) == .orderedSame }
    }
    func exposes(_ item: Item, in view: Sight) -> Bool {
        guard let window = view.frontWindow, !view.obstructed, item.enabled, item.state != .unknown,
              items.filter({ $0.bounds.contains(item.center) }).count == 1, items.contains(item),
              view.key.bounds.contains(item.bounds), window.exposed(item.bounds, in: view.windows),
              view.owner(at: item.center) == window else { return false }
        if let card = item.card {
            guard let ordered = orderedCards(), ordered.contains(card), card.contains(item.center),
                  window.exposed(card, in: view.windows) else { return false }
        }
        return true
    }
}

extension ControlScene {
    mutating func augment(_ view: Sight) throws {
        if self.items.isEmpty {
            self.items = try Perception.pictureCards(in: view)
            self.cards = self.items.compactMap(\.card)
            if self.items.isEmpty, let image = view.crop(view.activeRegion) {
                let objects = try Perception.objects(in: image, area: view.activeRegion)
                for box in objects where !view.blocks.contains(where: { $0.bounds.intersects(box) }) {
                    self.items.append(.init(role: "visualObject", name: "", bounds: box, symbol: box))
                }
            }
        }
        self.addLabels(from: view)
    }
}

extension ControlScene {
    func endpoint(_ point: CGPoint, in view: Sight) throws -> ReferenceHit? {
        guard let window = view.frontWindow, !view.obstructed, view.owner(at: point) == window,
              window.exposed(view.region(point, radius: 4).intersection(window.bounds), in: view.windows) else { throw Authorization.Reason.window }
        let matches = items.filter { $0.bounds.contains(point) }
        guard matches.count <= 1 else { throw Authorization.Reason.target }
        let item = matches.first
        try checkPoint(point, item)
        if let card = cards.first(where: { $0.contains(point) }) {
            guard orderedCards() != nil, window.exposed(card, in: view.windows), item?.card == card else { throw Authorization.Reason.target }
        }
        guard let item else { return nil }
        guard exposes(item, in: view), item.card?.contains(point) != false,
              item.name.isEmpty || peers(of: item).count == 1 else { throw Authorization.Reason.target }
        return ReferenceHit(target: item, point: point, window: window, sourcePage: sourcePage(point), groups: cards, peers: peers(of: item))
    }
}

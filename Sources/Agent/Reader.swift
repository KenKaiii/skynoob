import Foundation

struct ReadRequest: Equatable, Sendable {
    let count: Int
    let filter: String?
    let summarize: Bool
}

struct Reader: Sendable {
    struct Source: Equatable, Sendable {
        let id: String
        let text: String
        let link: URL?
        let window: String
        let date: Date?
    }
    struct Answer: Equatable, Sendable {
        let text: String
        let excerpts: [Source]
        let total: Int
        let missingDates: Int
        var spoken: String {
            guard let first = excerpts.first else { return "No matching items found." }
            let words = first.text.split(whereSeparator: \.isWhitespace).prefix(10)
            let excerpt = words.joined(separator: " ")
            guard excerpt.count <= 100 else { return "The answer is on screen." }
            return excerpt
        }
    }
    private(set) var items = [Source]()
    private var seen = Set<String>()
    private var links = Set<String>()
    private(set) var stalled = 0
    private(set) var missingDates = 0
    private(set) var examined = 0
    private(set) var firstWindow: String?
    private(set) var key: WindowKey?
    private(set) var page: URL?
    private static func timestamp(_ text: String, now: Date) -> Date? {
        let lower = text.lowercased()
        if let stamp = lower.firstMatch(of: /\b\d{4}-\d{2}-\d{2}\b/) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: String(stamp.0))
        }
        if let match = lower.firstMatch(of: /\b(\d{1,3})\s*(minutes?|mins?|hours?|days?|[mhd]) ago\b/), let n = Double(match.1) {
            return now.addingTimeInterval(-n * (match.2.first == "d" ? 86400 : match.2.first == "h" ? 3600 : 60))
        }
        if lower.hasPrefix("today ") { return now }
        if lower.hasPrefix("yesterday ") { return Calendar.current.date(byAdding: .day, value: -1, to: now) }
        return nil
    }
    private static func eligible(_ date: Date, filter: String, now: Date) -> Bool {
        let calendar = Calendar.current
        if filter.hasPrefix("today") { return calendar.isDate(date, inSameDayAs: now) }
        if filter.hasPrefix("yesterday"), let yesterday = calendar.date(byAdding: .day, value: -1, to: now) {
            return calendar.isDate(date, inSameDayAs: yesterday)
        }
        if let match = filter.firstMatch(of: /^(?:past|within|last) (\d+) (hours?|days?)/), let n = Double(match.1) {
            return date <= now && now.timeIntervalSince(date) <= n * (match.2.first == "d" ? 86400 : 3600)
        }
        return false
    }
    private static func candidates(_ screen: Screen) -> [Block] {
        let visible = screen.blocks.filter { line in
            let words = line.text.tokens
            return line.kind != .reply && line.kind != .icon && line.kind != .heading && words.count >= 2 &&
                !(words.first.map { ["reply", "replies", "sponsored", "advertisement", "promoted", "results"].contains($0) } ?? true) &&
                (screen.viewport?.contains(CGPoint(x: line.bounds.midX, y: line.bounds.midY)) ?? true)
        }.sorted { ($0.bounds.minY, $0.bounds.minX) < ($1.bounds.minY, $1.bounds.minX) }
        let articles = visible.filter { $0.kind == .article }
        if !articles.isEmpty { return articles }
        let linked = visible.filter { $0.kind == .link && $0.url != nil }
        if !linked.isEmpty { return linked }
        let rows = visible.filter { $0.kind == .text || ($0.kind == .pixel && $0.confidence >= 0.8) }
        guard let left = rows.map(\.bounds.minX).min() else { return [] }
        return rows.filter { $0.bounds.minX <= left + max(15, $0.bounds.height) }
    }
    mutating func collect(_ screen: Screen, request: ReadRequest, selected: Block? = nil, now: Date = .now) {
        if firstWindow == nil { firstWindow = screen.window; key = screen.key; page = screen.page }
        let before = examined
        guard (1...100).contains(request.count), screen.key == key, screen.page == page else { return }
        let blocks = selected.map { [$0] } ?? Self.candidates(screen)
        for block in blocks where screen.blocks.contains(block) && block.confidence >= 0.8 && block.kind != .icon {
            guard items.count < request.count, examined < 500 else { break }
            let normalized = block.text.tokens.joined(separator: " ")
            let url = block.url?.absoluteString
            guard !seen.contains(normalized), url.map({ !links.contains($0) }) ?? true else { continue }
            seen.insert(normalized)
            if let url { links.insert(url) }
            examined += 1
            let date = Self.timestamp(block.text, now: now)
            if date == nil { missingDates += 1 }
            if let filter = request.filter {
                guard let date, Self.eligible(date, filter: filter, now: now) else { continue }
            }
            items.append(Source(id: "S\(items.count + 1)", text: block.text, link: block.url, window: screen.window, date: date))
        }
        stalled = before == examined ? stalled + 1 : 0
    }
    func summarize(_ request: ReadRequest) -> Answer {
        let sample: [Source]
        if request.summarize && items.count > 3 {
            let common: Set<String> = ["this", "with", "from", "that", "your", "have", "about", "today", "hours", "days"]
            let terms = items.map { Set($0.text.tokens.filter { $0.count >= 4 && !common.contains($0) }) }
            var frequencies = [String: Int]()
            for set in terms { for word in set { frequencies[word, default: 0] += 1 } }
            let scores = terms.map { $0.reduce(0) { $0 + (frequencies[$1] ?? 0) } }
            let ranked = items.indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
            sample = ranked.prefix(3).sorted().map { items[$0] }
        } else { sample = items }
        var parts = ["Found \(items.count) of \(request.count) requested items in the views I read."]
        if missingDates > 0 { parts.append("\(missingDates) lacked a usable timestamp.") }
        if request.filter != nil { parts.append("Only dates I could verify were included.") }
        if !sample.isEmpty {
            parts.append(request.summarize ? "Selected excerpts:" : "Observed text:")
            parts += sample.map { "\($0.id): \($0.text.prefix(request.summarize ? 160 : 600))" }
        }
        return Answer(text: parts.joined(separator: " "), excerpts: sample, total: items.count, missingDates: missingDates)
    }
}

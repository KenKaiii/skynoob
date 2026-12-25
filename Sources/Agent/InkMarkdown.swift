import AppKit

@MainActor enum InkMarkdown {
    private static let codeFill = NSColor.black.withAlphaComponent(0.23)

    static func render(_ source: String, font: NSFont, streaming: Bool = false) -> NSAttributedString {
        let markdown = streaming ? preview(source) : source
        let plain = NSAttributedString(string: markdown, attributes: [.font: font, .foregroundColor: InkStyle.text])
        guard let parsed = try? AttributedString(markdown: markdown), !parsed.characters.isEmpty else { return plain }
        let output = NSMutableAttributedString()
        var block = Block()
        var seen = false
        for run in parsed.runs {
            let intents = run.presentationIntent?.components ?? []
            let inline = run.inlinePresentationIntent ?? []
            if !seen || block.id != intents.first?.identity {
                let next = Block(intents, font: font, previousItem: block.item)
                if seen {
                    let divider = next.row != nil && next.row == block.row ? "   ·   " : "\n"
                    output.append(NSAttributedString(string: divider, attributes: block.style(font, [])))
                }
                block = next
                seen = true
                if !block.marker.isEmpty {
                    output.append(NSAttributedString(string: block.marker, attributes: block.style(font, [])))
                }
            }
            var words = String(parsed[run.range].characters)
            if inline.contains(.softBreak) || inline.contains(.lineBreak) { words = "\n" }
            if block.code, words.last == "\n" { words.removeLast() }
            var style = block.style(font, inline)
            if run.link != nil { style[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            // Copy only the text and local styles, never attachments, URLs or executable markup.
            output.append(NSAttributedString(string: words, attributes: style))
        }
        return output.length > 0 ? output : plain
    }

    // Complete open emphasis only for the in-flight line. The final answer always uses the original bytes.
    private static func preview(_ written: String) -> String {
        guard let source = certain(written) else { return written }
        let line = source.suffix(from: source.lastIndex(of: "\n") ?? source.startIndex)
        guard !line.contains("\\") else { return source }
        for token in ["`", "**", "__", "~~"] where line.contains(token) {
            let parts = line.components(separatedBy: token)
            guard parts.count.isMultiple(of: 2), let tail = parts.last else { continue }
            if tail.isEmpty { return String(source.dropLast(token.count)) }
            if tail.first?.isWhitespace == false {
                let suffix = token.count == 2 && tail.last == token.first ? String(token.prefix(1)) : token
                return source.trimmingCharacters(in: .whitespaces) + suffix
            }
        }
        return line.contains(/(?:^|[\s(“"])\*[^\s*][^*]*$/) ? source.trimmingCharacters(in: .whitespaces) + "*" : source
    }

    /// Without the end that only the words still to come can explain, so that nothing shown changes its look or place later. A dash alone under
    /// a line makes that line a heading until its item has a word; a link and a table are plain text until they are complete. Nil inside code.
    private static func certain(_ source: String) -> String? {
        var lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let fences = lines.count { line in ["```", "~~~"].contains { line.drop(while: \.isWhitespace).hasPrefix($0) } }
        guard fences.isMultiple(of: 2) else { return nil }
        if let last = lines.last, let open = last.lastIndex(of: "["), !last[open...].contains("]") {
            lines[lines.count - 1] = last[..<open].hasSuffix("!") ? last[..<open].dropLast() : last[..<open]
        }
        if let last = lines.last, last.wholeMatch(of: /[\s>]*(?:[-*+=#_~`|:\s]*|\d{1,9}[.)]\s*)/) != nil { lines.removeLast() }
        let table = lines.reversed().prefix { $0.drop(while: \.isWhitespace).hasPrefix("|") }.count
        if (1...2).contains(table) { lines.removeLast(table) }
        return lines.joined(separator: "\n")
    }

    private struct Block {
        var id: Int?, item: Int?, row: Int?
        var marker = "", code = false, quote = false, heading = 0
        let paragraph = NSMutableParagraphStyle()

        init() {}
        init(_ intents: [PresentationIntent.IntentType], font: NSFont, previousItem: Int?) {
            id = intents.first?.identity
            var depth = 0, number: Int?, ordered = false
            for intent in intents {
                switch intent.kind {
                case .header(let level): heading = level
                case .codeBlock: code = true
                case .blockQuote: quote = true
                case .listItem(let ordinal):
                    if item == nil { item = intent.identity; number = ordinal }
                case .orderedList, .unorderedList:
                    if depth == 0 { ordered = intent.kind == .orderedList }
                    depth += 1
                case .tableHeaderRow: row = intent.identity; heading = 4
                case .tableRow: row = intent.identity
                default: break
                }
            }
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = 1.5
            paragraph.paragraphSpacing = item != nil ? 6 : 8
            if let number {
                let symbol = ordered ? "\(number)." : "•"
                let width = max(17, ceil((symbol as NSString).size(withAttributes: [.font: font]).width) + 7)
                let indent = CGFloat(min(5, max(0, depth - 1))) * 17
                paragraph.headIndent = indent + width
                paragraph.firstLineHeadIndent = item == previousItem ? paragraph.headIndent : indent
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
                if item != previousItem { marker = symbol + "\t" }
            } else if quote || code {
                paragraph.firstLineHeadIndent = 12
                paragraph.headIndent = 12
            }
        }

        @MainActor func style(_ base: NSFont, _ inline: InlinePresentationIntent) -> [NSAttributedString.Key: Any] {
            let bold = inline.contains(.stronglyEmphasized) || heading > 0
            let mono = inline.contains(.code) || code
            var font = base
            if mono { font = .monospacedSystemFont(ofSize: base.pointSize - 1, weight: bold ? .bold : .regular) }
            else if bold { font = .systemFont(ofSize: base.pointSize + (heading == 0 ? 0 : CGFloat(max(0, 7 - 2 * heading))), weight: .bold) }
            if inline.contains(.emphasized) || quote { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: InkStyle.text, .paragraphStyle: paragraph]
            if mono { attributes[.backgroundColor] = codeFill }
            if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            return attributes
        }
    }
}

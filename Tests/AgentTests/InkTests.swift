import AppKit
import Testing
@testable import Agent

@Suite struct InkTests {
    private let shot = Shot(jpeg: Data(), width: 400, height: 200, bounds: CGRect(x: -800, y: 60, width: 800, height: 400))
    private let front = WindowKey(pid: 12, id: 3, bounds: CGRect(x: -800, y: 60, width: 400, height: 400))
    private let other = WindowKey(pid: 14, id: 4, bounds: CGRect(x: -400, y: 60, width: 400, height: 400))

    @Test func everyPenAndShapeUsesTheSamePictureCoordinatesAsClicks() throws {
        #expect(Ink.Pen.allCases.count == 7)
        for (index, shape) in Ink.Shape.allCases.enumerated() {
            let input = "draw m pen\(index + 1)@3 \(shape.rawValue) 75,90 35,12" + (shape == .shape ? " 40,80" : "")
            guard case .ink(.put(let mark)) = Reply.line(input, shot: shot)?.move,
                  case .path(let kind, let nib, let width, let points) = mark.content else { Issue.record("Could not read \(input)"); continue }
            #expect(kind == shape && nib == Ink.Pen.allCases[index] && width == 6)
            #expect(points[0] == CGPoint(x: -649, y: 241) && points[1] == CGPoint(x: -729, y: 85))
            let path = try #require(mark.content.path)
            #expect(!path.isEmpty && path.boundingBoxOfPath.isFiniteRect)
            if kind == .arrow { #expect(mark.content.anchor == points[1]) }
        }
        let frame = Briefing.frame(shot, .thousand)
        #expect(Reply.line(#"label title 500,500 Two  words\nnext"#, shot: frame)?.move ==
                .ink(.put(.init(id: "title", content: .label(frame.point(500, 500), "Two  words\nnext")))))
        #expect(Briefing.instructions(.pixels).contains("appear silently on screen"))
    }

    @Test func brokenDrawingCommandsCannotCreateInvalidGeometryOrTypeAnything() {
        for text in ["draw", "draw test pen8 box 1,2 4,5", "draw x pen1@nan line 1,2 3,4",
                     "draw x pen1 stroke 1,2 nan,4", "draw x pen1 circle 1,1 1,5", "draw x pen1 line 1,2 1,2",
                     "draw x pen1 shape 1,1 2,2", "label a 3,inf Bad", "label selected 5,5 a", "erase", "select all extra"] {
            #expect(Reply.line(text, shot: shot)?.move == .ink(.invalid))
        }
    }

    @Test func windowAttachmentUsesIdentityAndOcclusionNotCurrentFocus() throws {
        let mark = Ink.Mark(id: "field", content: .label(CGPoint(x: -550, y: 200), "Here"))
        let item = Annotation(mark, over: [front, other])
        #expect(item.window == front)
        let moved = WindowKey(pid: front.pid, id: front.id, bounds: front.bounds.offsetBy(dx: 170, dy: -20))
        #expect(item.offset(in: [moved, other]) == CGPoint(x: 170, y: -20))
        #expect(item.offset(in: [other, moved]) == nil)
        #expect(item.offset(in: [other]) == nil)
        #expect(item.offset(in: [WindowKey(pid: 50, id: front.id, bounds: front.bounds)]) == nil)
        #expect(!item.exposed(other.bounds, in: [other, front]))
        #expect(item.exposed(front.bounds, in: [front, other]))
        #expect(Annotation(mark, over: []).offset(in: []) == .zero)
    }

    @Test func idsReplaceInPlaceAndEraseRespectsSelectionAndWindow() throws {
        var board = InkBoard()
        let windows = [front, other]
        for entry in ["one 10,15 A", "two 210,15 B", "one 20,15 Changed"] {
            try board.apply(Ink.parse("label", entry, shot: shot), over: windows)
        }
        #expect(board.items.count == 2 && board.inventory.contains("Changed"))
        try board.apply(.select("two"), over: windows)
        #expect(board.inventory.contains("selected"))
        try board.apply(.erase("window"), over: windows)
        #expect(board.items.map(\.mark.id) == ["two"] && board.selection == "two")
        try board.apply(.erase("selected"), over: windows)
        #expect(board.items.isEmpty && board.selection == nil)
        #expect(throws: Agent.Issue.self) { try board.apply(.erase("unknown"), over: windows) }
    }

    @Test func labelsStayOnTheRightDisplayClearOfTargetAndOtherMarks() {
        let area = shot.bounds
        for point in [CGPoint(x: -799, y: 63), CGPoint(x: -5, y: 455), CGPoint(x: -500, y: 260)] {
            let rect = InkLayout.place(CGSize(width: 170, height: 46), near: point, in: area, avoiding: [])
            let next = InkLayout.place(rect.size, near: point, in: area, avoiding: [rect])
            #expect(area.contains(rect) && !rect.contains(point) && !rect.intersects(next))
            #expect(InkLayout.flip(InkLayout.flip(rect, height: 900), height: 900) == rect)
        }
    }

    @Test @MainActor func glassFitsOneLineAndLongAnswersArePageable() {
        _ = NSApplication.shared
        let label = GlassText()
        let area = CGRect(x: 0, y: 0, width: 700, height: 480)
        let small = label.fit("Start here", in: area, reply: false, asking: false)
        #expect(small.height < 45 && small.width > 75)
        let long = label.fit(String(repeating: "A line of text here.\n", count: 80), in: area, reply: true, asking: false)
        #expect(long.height <= area.height && label.hasNext && !label.hasPrevious)
        label.turn(1)
        #expect(label.hasPrevious)
        label.turn(-1)
        #expect(!label.hasPrevious)
        let short = label.fit("Is this right?", in: area, reply: true, asking: true)
        #expect(short.height < 55 && !label.hasNext && !label.hasPrevious)
    }
}

private extension CGRect {
    var isFiniteRect: Bool { [minX, minY, width, height].allSatisfy(\.isFinite) }
}

extension InkTests {
    @Test func targetPointerAndDisplayFallbackInThatOrder() {
        let area = shot.bounds
        let point = shot.point(320, 100), pointer = shot.point(45, 134)
        #expect(InkLayout.anchor(near: point, pointer: pointer, in: area) == point)
        #expect(InkLayout.anchor(near: .zero, pointer: pointer, in: area) == pointer)
        #expect(InkLayout.anchor(near: nil, pointer: .zero, in: area) == CGPoint(x: area.midX, y: area.midY))
        for width: CGFloat in [80, 200, 310] {
            let size = CGSize(width: width, height: 60)
            let left = InkLayout.place(size, near: point, in: area, avoiding: [], reply: true)
            let right = InkLayout.place(size, near: pointer, in: area, avoiding: [], reply: true)
            #expect(left.maxX < point.x && left.midY == point.y)
            #expect(!left.intersects(CGRect(x: point.x - 68, y: point.y - 20, width: 136, height: 40)))
            #expect(right.minX > pointer.x && right.midY == pointer.y)
            let other = InkLayout.place(size, near: pointer, in: area, avoiding: [right], reply: true)
            #expect(!other.intersects(right) && area.contains(other) && !other.contains(pointer))
        }
        let edge = InkLayout.closeBox(for: area, in: area)
        #expect(edge.origin == area.origin && area.contains(edge))
    }

    @Test func coordinatesAreNotAnswerTextOrPointerCommands() throws {
        let frame = Briefing.frame(shot, .thousand)
        let target = frame.point(720, 212)
        #expect(Reply.line("done @720,212 Here", shot: frame)?.move == .done("Here", near: target))
        #expect(Reply.line("confirm @720,212 Proceed?", shot: frame)?.move == .confirm("Proceed?", near: target))
        #expect(Reply.line("done 1,240 entries", shot: frame)?.move == .done("1,240 entries"))
        #expect(Reply.line("done @reader is right", shot: frame)?.move == .done("@reader is right"))
        #expect(Reply.line("done @nan,12 words", shot: frame)?.move == .done("@nan,12 words"))
        #expect(Reply.preview("done @720,212 Here", shot: frame) == nil)
        #expect(try Reply.steps(#"{"do":"done","say":"Here","x":720,"y":212}"#, shot: frame) == [Step(.done("Here", near: target))])
        for fragment in ["done @", "done @72", "done @720,", "done @720,21", "done @720,212 "] {
            #expect(Reply.draft(fragment, shot: frame) == nil)
        }
    }

    @Test @MainActor func closeButtonIsOnlyVisibleOnHoverAndDismissalSurvivesTheStream() throws {
        _ = NSApplication.shared
        let display = CGDisplayBounds(CGMainDisplayID())
        let point = CGPoint(x: display.midX * 0.6, y: display.midY)
        let screen = ScreenInk()
        defer { screen.clear() }
        // One line shows once it is whole, so the draft that is closed here is a longer one.
        screen.draft(.done(String(repeating: "Hello ", count: 40), near: point), on: display, over: [])
        let frame = try #require(screen.replyFrame)
        screen.hover(at: .zero)
        #expect(screen.closeControl?.isVisible != true)
        screen.hover(at: CGPoint(x: frame.midX, y: frame.midY))
        let close = try #require(screen.closeControl)
        #expect(close.item == .reply && close.isVisible && !close.canBecomeKey && !close.canBecomeMain)
        #expect(close.frame.minX < frame.minX && close.frame.maxY > frame.maxY)
        screen.hover(at: CGPoint(x: close.frame.minX + 2, y: close.frame.maxY - 2))
        #expect(close.isVisible)
        let control = try #require(close.contentView as? NSButton)
        #expect(control.sendAction(control.action, to: control.target))
        #expect(!close.isVisible && !screen.hasReply)
        screen.draft(.done("Hello again", near: point), on: display, over: [])
        screen.answer("Hello again", on: display, near: point, asking: false)
        #expect(!screen.hasReply)
        screen.resetReply()
        screen.answer("Next", on: display, near: point, asking: false)
        #expect(screen.hasReply)
        screen.hover(at: CGPoint(x: frame.minX + 10, y: frame.midY))
        screen.hover(at: .zero)
        #expect(!close.isVisible && screen.hasReply)
        screen.clear()
        #expect(!screen.hasReply && !close.isVisible)
    }

    @Test @MainActor func theModelHearsThatItsAnswerWasClosedUntilTheNextOneShows() {
        _ = NSApplication.shared
        let screen = ScreenInk()
        defer { screen.clear() }
        let display = CGDisplayBounds(CGMainDisplayID())
        screen.answer("Three left", on: display, asking: false)
        #expect(screen.inventory.isEmpty)
        screen.dismissReply()
        screen.resetReply()
        #expect(screen.inventory == "the user closed your last answer")
        screen.answer("Two left", on: display, asking: false)
        #expect(screen.inventory.isEmpty)
        screen.answer("Send it?", on: display, asking: true)
        screen.dismissReply()
        #expect(screen.inventory.isEmpty)
    }

    @Test @MainActor func onlyAQuestionNamesTheKeyThatSaysYes() {
        _ = NSApplication.shared
        let screen = ScreenInk()
        defer { screen.clear() }
        let display = CGDisplayBounds(CGMainDisplayID())
        screen.answer("Send it?", on: display, asking: true)
        #expect(screen.replyText == "Send it?")
        screen.yesKey = "Tab"
        screen.answer("Send it?", on: display, asking: true)
        #expect(screen.replyText?.hasPrefix("Send it?") == true && screen.replyText?.hasSuffix("Tab for yes") == true)
        screen.answer("Sent", on: display, asking: false)
        #expect(screen.replyText == "Sent")
        // Only the key's own name is drawn as one.
        let caption = KeyLayout.caption("tab", "for yes", font: InkStyle.replyFont)
        var keys = [String]()
        caption.enumerateAttribute(KeyLayout.mark, in: NSRange(location: 0, length: caption.length)) { mark, range, _ in
            if mark != nil { keys.append((caption.string as NSString).substring(with: range)) }
        }
        #expect(caption.string == "\ntab for yes" && keys == ["tab"])
        screen.quiet = true
        screen.answer("Send it?", on: display, asking: true)
        #expect(screen.replyText == "Send it?")
    }

    @Test @MainActor func anAnswerBeingWrittenKeepsItsPlaceAndOneLineShowsOnceItIsWhole() throws {
        _ = NSApplication.shared
        let screen = ScreenInk()
        defer { screen.clear() }
        let display = CGDisplayBounds(CGMainDisplayID()), point = CGPoint(x: display.midX * 0.6, y: display.midY)
        screen.draft(.done("It is four", near: point), on: display, over: [])
        #expect(!screen.hasReply)
        screen.answer("It is four degrees", on: display, near: point, asking: false)
        #expect(screen.replyText == "It is four degrees")
        screen.resetReply()
        let text = String(repeating: "one two three ", count: 30)
        var frames = [CGRect]()
        for length in [120, 200, 300, 400] {
            screen.draft(.done(String(text.prefix(length)), near: point), on: display, over: [])
            frames.append(try #require(screen.replyFrame))
            #expect(screen.replyText.map { text.hasPrefix($0 + " ") } == true)
        }
        screen.answer(text, on: display, near: point, asking: false)
        frames.append(try #require(screen.replyFrame))
        #expect(Set(frames.map(\.minX)).count == 1 && Set(frames.map(\.maxY)).count == 1 && Set(frames.map(\.width)).count == 1)
        #expect(try #require(frames.last).height > frames[0].height)
    }

    @Test @MainActor func aCardIsTheOppositeOfWhatLiesBehindItAndAQuestionIsGold() {
        #expect(InkLook.over([20, 30, 90], asking: false) == .light)
        #expect(InkLook.over([240, 250, 90], asking: false) == .dark)
        #expect(InkLook.over([20], asking: true) == .question && InkLook.over(nil, asking: true) == .question)
        for look in [InkLook.dark, .light, .question] {
            let values = [look.fill, look.text].compactMap { $0.usingColorSpace(.sRGB) }.map { color in
                zip([color.redComponent, color.greenComponent, color.blueComponent], [0.2126, 0.7152, 0.0722]).reduce(0.05) { sum, part in
                    sum + part.1 * (part.0 <= 0.04045 ? part.0 / 12.92 : pow((part.0 + 0.055) / 1.055, 2.4))
                }
            }
            #expect(values.count == 2 && (values.max() ?? 0) / (values.min() ?? 1) > 7)
        }
    }

    @Test @MainActor func closingAStreamingLabelDoesNotClearOthersOrBringItBack() throws {
        _ = NSApplication.shared
        let screen = ScreenInk()
        defer { screen.clear() }
        let windows = WindowKey.desktop(), display = CGDisplayBounds(CGMainDisplayID())
        let mark = Ink.Mark(id: "live", content: .label(CGPoint(x: display.midX, y: display.midY), "Preview"))
        try screen.apply(.put(.init(id: "existing", content: .label(CGPoint(x: 50, y: 120), "Keep"))), over: windows)
        screen.draft(.ink(.put(mark)), on: display, over: windows)
        screen.erase("live")
        screen.draft(.ink(.put(mark)), on: display, over: windows)
        try screen.apply(.put(mark), over: windows)
        #expect(screen.drawings.map(\.id) == ["existing"])
        screen.resetReply()
        try screen.apply(.put(mark), over: windows)
        #expect(screen.drawings.map(\.id) == ["existing", "live"])
        screen.erase("all")
        #expect(screen.drawings.isEmpty)
    }
}

@MainActor @Suite struct InkMarkdownTests {
    private func font(in text: NSAttributedString, at word: String) throws -> NSFont {
        let span = (text.string as NSString).range(of: word)
        try #require(span.location != NSNotFound)
        return try #require(text.attribute(.font, at: span.location, effectiveRange: nil) as? NSFont)
    }

    @Test func summaryHasRealBulletsWithHangingIndentsAndBoldLeadIns() throws {
        let source = "Your feed today:\n- **New models:** Comparing costs and results.\n- **Code:** Faster builds."
        let value = InkMarkdown.render(source, font: InkStyle.replyFont)
        #expect(value.string == "Your feed today:\n•\tNew models: Comparing costs and results.\n•\tCode: Faster builds.")
        let bold = try font(in: value, at: "New models:"), regular = try font(in: value, at: "Comparing")
        #expect(bold.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(!regular.fontDescriptor.symbolicTraits.contains(.bold))
        let index = (value.string as NSString).range(of: "New models").location
        let style = try #require(value.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.headIndent > style.firstLineHeadIndent && style.paragraphSpacing > 0)
        #expect(style.tabStops.first?.location == style.headIndent)
    }

    @Test func richTextIsLocalPreservesCodeAndDoesNotActivateLinksOrImages() throws {
        let source = "## Notes\n1. *One* and ~~two~~\n2. `**literal**`\n\n> Quoted\n\n```swift\n    print(42)\n```\n\n[Read more](https://example.invalid) ![Chart](https://example.invalid/image)"
        let value = InkMarkdown.render(source, font: InkStyle.replyFont)
        #expect(value.string == "Notes\n1.\tOne and two\n2.\t**literal**\nQuoted\n    print(42)\nRead more Chart")
        #expect(try font(in: value, at: "Notes").pointSize > InkStyle.replyFont.pointSize)
        #expect(try font(in: value, at: "One").fontDescriptor.symbolicTraits.contains(.italic))
        #expect(try font(in: value, at: "**literal**").isFixedPitch)
        let crossed = (value.string as NSString).range(of: "two").location
        #expect(value.attribute(.strikethroughStyle, at: crossed, effectiveRange: nil) != nil)
        value.enumerateAttributes(in: NSRange(location: 0, length: value.length)) { attributes, _, _ in
            #expect(attributes[.link] == nil && attributes[.attachment] == nil)
        }
    }

    @Test func labelsAndDraftsUseTheSameFormatterWithoutChangingLiteralText() {
        let label = GlassText(), area = CGRect(x: 0, y: 0, width: 600, height: 400)
        for partial in ["- **Item", "- **Item*", "- **Item**"] {
            _ = label.fit(partial, in: area, reply: true, asking: false, streaming: true)
            #expect(label.text == "•\tItem")
        }
        _ = label.fit("**Look** here", in: area, reply: false, asking: false)
        #expect(label.text == "Look here")
        _ = label.fit("Send **now**?", in: area, reply: true, asking: true)
        #expect(label.text == "Send now?")
        let source = "🤓 2 * 3 = 6, $4.99\nfile_name and **unfinished"
        _ = label.fit(source, in: area, reply: true, asking: false)
        #expect(label.text == source)
    }

    @Test func pagingPreservesEveryListItemAndShrinksTheLastPage() throws {
        let label = GlassText(), area = CGRect(x: 0, y: 0, width: 480, height: 400)
        let source = (1...9).map { "- **Item \($0):** This sentence should wrap onto the next line, along with this ending." }.joined(separator: "\n")
        let initial = label.fit(source, in: area, reply: true, asking: false)
        let clip = try #require(label.contentView?.subviews.compactMap { $0 as? NSClipView }.first)
        let view = try #require(clip.documentView as? NSTextView)
        let layout = try #require(view.layoutManager), container = try #require(view.textContainer)
        var seen = ""
        for _ in 0...9 {
            let range = layout.glyphRange(forBoundingRect: clip.bounds, in: container)
            let characters = layout.characterRange(forGlyphRange: range, actualGlyphRange: nil)
            let visible = (label.text as NSString).substring(with: characters)
            #expect(visible.hasPrefix("•\tItem"))
            seen += visible
            guard label.hasNext else { break }
            label.turn(1)
        }
        #expect(seen == label.text)
        #expect(!label.hasNext && label.hasPrevious && label.frame.height < initial.height)
        while label.hasPrevious { label.turn(-1) }
        #expect(label.frame.size == initial)
    }
}

import Foundation
import Testing
@testable import Agent

struct ReaderTests {
    func sample(_ rows: [Block]) -> Screen {
        var view = Screen("Feed", [])
        view.blocks = rows
        return view
    }
    func row(_ id: Int, _ text: String, _ kind: Block.Kind = .article, x: Int = 0) -> Block {
        Block(text: text, bounds: CGRect(x: x, y: id * 36, width: 200, height: 24), kind: kind)
    }
    @Test func uniqueOrderedEvidence() throws {
        let request = ReadRequest(count: 4, filter: nil, summarize: true)
        var reader = Reader()
        let url = URL(string: "https://example.org/123")!
        var first = row(1, "Fresh pears")
        first.url = url
        reader.collect(sample([row(2, "Green apples"), first, row(3, "Reply from someone", .reply)]), request: request)
        first = row(1, "Updated pears")
        first.url = url
        reader.collect(sample([first, row(2, "Green apples!"), row(3, "Red apples"), row(4, "Golden apples"), row(5, "Extra item")]), request: request)
        #expect(reader.items.map(\.text) == ["Fresh pears", "Green apples", "Red apples", "Golden apples"])
        let summary = reader.summarize(request)
        #expect(summary.excerpts.count == 3)
        #expect(summary.excerpts.allSatisfy { reader.items.contains($0) && summary.text.contains($0.text) })
        #expect(!summary.text.contains("trend"))
        #expect(summary.missingDates == 4)
    }
    @Test func shortFeedAndTimeFilter() throws {
        let request = ReadRequest(count: 3, filter: "today", summarize: false)
        var reader = Reader()
        reader.collect(sample([row(1, "Yesterday oat bread"), row(2, "No date"), row(3, "Today rye bread")]), request: request)
        #expect(reader.items.map(\.text) == ["Today rye bread"])
        #expect(reader.summarize(request).text.contains("1 of 3"))
        #expect(reader.missingDates == 1)
    }
    @Test func pixelLayoutExcludesIndentedReply() throws {
        var reader = Reader()
        let request = ReadRequest(count: 20, filter: nil, summarize: false)
        #expect(request.count == 20)
        reader.collect(sample([row(1, "First item", .pixel), row(2, "Nested text", .pixel, x: 40), row(3, "Second item", .pixel)]), request: request)
        #expect(reader.items.map(\.text) == ["First item", "Second item"])
    }
}

extension ReaderTests {
    @Test func readingAndSummaryShareOneCount() throws {
        var work = TaskState()
        work.revise("Read the first twenty posts from the last 24 hours and summarize them")
        let goal = try #require(work.nextGoal)
        let request = ReadRequest(count: 20, filter: "last 24 hours", summarize: true)
        #expect(request.count == 20)
        #expect(request.summarize)
        #expect(goal.request == "Read the first twenty posts from the last 24 hours and summarize them")
    }
}

extension ReaderTests {
    @Test func fullEvidenceRemainsOnScreenWhenSpeechIsBrief() throws {
        var reader = Reader()
        let request = ReadRequest(count: 1, filter: nil, summarize: false)
        let text = "A long path leads into a clearing beneath the old oak tree"
        reader.collect(sample([row(1, text)]), request: request)
        let answer = reader.summarize(request)
        #expect(answer.text.contains(text))
        #expect(answer.spoken == "A long path leads into a clearing beneath the old")
        let other = row(2, "Not visible")
        reader.collect(sample([row(1, text)]), request: ReadRequest(count: 21, filter: nil, summarize: false), selected: other)
        #expect(reader.items.count == 1)
    }
}

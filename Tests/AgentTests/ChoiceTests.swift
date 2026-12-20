import Foundation
import Testing
@testable import Agent

struct ChoiceTests {
    @Test func searchBoundToVerifiedPageAndChangedResults() {
        var s = Screen("Browser", [Control(1, "search", "Query")])
        let page = URL(string: "https://example.org/")!
        s.page = page
        var results = s
        results.blocks = [Block(text: "Results for apples", bounds: .zero, kind: .heading)]
        #expect(!Navigation.results(results, after: s, query: "apples"))
        results.blocks.append(Block(text: "Orchard", bounds: .zero))
        #expect(Navigation.results(results, after: s, query: "apples"))
        #expect(!Navigation.results(results, after: results, query: "apples"))
        results.page = URL(string: "https://other.org")
        #expect(!Navigation.results(results, after: s, query: "apples"))
    }
    @Test func titleAndQueryNeedANewVisibleResultNotSuggestions() {
        var start = Screen("Store", [])
        start.page = URL(string: "https://example.org/")
        var next = Screen("blue hats — Store", [])
        next.page = URL(string: "https://example.org/catalog?terms=blue+hats")
        next.blocks = [Block(text: "blue hats for sale", bounds: .zero), Block(text: "More options", bounds: .zero)]
        #expect(!Navigation.results(next, after: start, query: "blue hats"))
        let item = URL(string: "https://example.org/shop/1")!
        next.blocks.append(Block(text: "Navigation", bounds: .zero, kind: .link, url: URL(string: "https://example.org/menu")))
        #expect(!Navigation.results(next, after: start, query: "blue hats"))
        next.blocks.append(Block(text: "Blue denim hats", bounds: .zero, kind: .link, url: item))
        #expect(Navigation.results(next, after: start, query: "blue hats"))
        start.links[1] = item
        #expect(!Navigation.results(next, after: start, query: "blue hats"))
        start.links = [:]
        next.page = URL(string: "https://example.org/catalog?terms=blue+shirts")
        #expect(!Navigation.results(next, after: start, query: "blue hats"))
    }
}

extension ChoiceTests {
    @Test func domainsNeedExactUserProvenance() {
        #expect(Navigation.destination("boats.org", from: "visit boats.org.")?.host == "boats.org")
        for input in ["boats", "notboats.org", "boats.org/submit", "boats.org@other.org", "http://boats.org"] {
            #expect(Navigation.destination("boats.org", from: input) == nil)
        }
        for input in ["user@boat.org", "127.0.0.1", "test.local", "a.org:100", "a.org/submit"] {
            #expect(Navigation.destination(input, from: input) == nil)
        }
    }
    @Test func largeInventoryCannotAliasTargets() throws {
        let controls = (0...99).map { Control(1000+$0, "button", "Same\nID: 1") }
        let context = try AgentContext(goal: "click", screen: Screen("Test", controls), scene: ControlScene(), completed: [])
        #expect(context.truncated)
        #expect(Set(context.entries.map(\.id)).count == 72)
        let payload = try JSONDecoder().decode([String: [String]].self, from: Data(context.payload().utf8))
        #expect(payload["targets"]?.count == 72)
    }
}

import Testing
@testable import Agent

@Suite struct SetupTests {
    @Test func theAgentIsToldWhichCalendarThePracticeMeans() {
        #expect(PracticePhrase.order.hasPrefix(PracticePhrase.request) && PracticePhrase.order.contains("calendar window that is open on screen"))
    }
    @Test func calendarNewsRoundTripsAndKnowsWhenPracticeIsDone() {
        let kept = PracticeNews.event(title: "Lunch with Sam", day: 4, hour: 1)
        #expect(PracticeNews(kept.line) == kept && kept.done)
        #expect(PracticeNews("draft\t4\t1") == .draft(day: 4, hour: 1))
        #expect(PracticeNews("ready") == .ready && PracticeNews("event\t4") == nil && PracticeNews("anything") == nil)
        #expect(!PracticeNews.event(title: "Lunch with Sam", day: 3, hour: 1).done)
        #expect(!PracticeNews.event(title: "Dentist", day: 4, hour: 1).done)
        #expect(PracticeNews("event\t4\t1\tLunch\twith Sam")?.done == true)
    }
    @Test func interruptedSetupResumesNoFurtherThanTheModel() {
        #expect(SetupStep.resuming(nil) == .welcome)
        #expect(SetupStep.resuming("access") == .access)
        #expect(SetupStep.resuming("practice") == .model && SetupStep.resuming("ready") == .model)
        #expect(SetupStep.welcome.next == .access && SetupStep.ready.next == nil)
    }
}

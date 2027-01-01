import Testing
@testable import Agent

@Suite struct SetupTests {
    @Test func setupDistinguishesPlanAccessFromPaidRequests() {
        #expect(SetupAccounts.plan.action == "Use my plan only")
        #expect(SetupAccounts.openRouter.action == "Use OpenRouter only")
        #expect(SetupAccounts.both.action == "Continue with both")
    }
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
    @Test func devSkipsAnUnfinishedTourButStillRecoversPermissions() {
        let dev = SetupStep.accessOnly(bundle: Place.built, onboarded: false)
        let release = SetupStep.accessOnly(bundle: Place.released, onboarded: false)
        #expect(SetupStep.opening(onboarded: dev, allowed: true, returning: false, saved: "practice") == nil)
        #expect(SetupStep.opening(onboarded: dev, allowed: false, returning: false, saved: "practice") == .access)
        #expect(SetupStep.opening(onboarded: dev, allowed: true, returning: true, saved: "access") == .access)
        #expect(SetupStep.opening(onboarded: release, allowed: true, returning: false, saved: "practice") == .model)
        #expect(SetupStep.accessOnly(bundle: Place.released, onboarded: true))
    }
    @Test func aMissingPermissionBringsBackThatOneStepAndNothingElse() {
        #expect(SetupStep.opening(onboarded: true, allowed: true, returning: false, saved: "access") == nil)
        #expect(SetupStep.opening(onboarded: true, allowed: false, returning: false, saved: nil) == .access)
        #expect(SetupStep.opening(onboarded: true, allowed: false, returning: false, saved: "ready") == .access)
        #expect(SetupStep.opening(onboarded: false, allowed: true, returning: false, saved: nil) == .welcome)
        #expect(SetupStep.opening(onboarded: false, allowed: false, returning: false, saved: "practice") == .model)
    }
    @Test func theRestartAPermissionNeedsComesBackToTheAccessStepUntilItIsLeft() {
        #expect(SetupStep.opening(onboarded: true, allowed: false, returning: true, saved: "access") == .access)
        #expect(SetupStep.opening(onboarded: true, allowed: true, returning: true, saved: "access") == .access)
        #expect(SetupStep.opening(onboarded: false, allowed: true, returning: false, saved: "access") == .access)
    }
    @Test func interruptedSetupResumesNoFurtherThanTheModel() {
        #expect(SetupStep.resuming(nil) == .welcome)
        #expect(SetupStep.resuming("access") == .access)
        #expect(SetupStep.resuming("practice") == .model && SetupStep.resuming("ready") == .model)
        #expect(SetupStep.welcome.next == .access && SetupStep.ready.next == nil)
    }
}

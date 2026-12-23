import Foundation
import Testing
@testable import Agent

struct VocabularyTests {
    @Test func namesOnTheScreenBecomeShortPhrases() {
        let got = Vocabulary.phrases(["(3) Ken Kai (@KenKaidoesai) / X", "X profile", "x profile", "Notifications (12)", "Untitled design - Canva", "Search elements",
                                      "https://x.com/home", "me@example.com", "1,204", "0:42", "Neon Blue Code Brackets Symbol and more words", "This title was cut…", "", "·", "Résumé"])
        #expect(got == ["Ken Kai", "X profile", "Notifications", "Untitled design", "Canva", "Search elements", "Résumé"])
    }
    @Test func theNewestScreenLeadsAndTheOnesBeforeStayUntilThereIsNoRoom() {
        var words = Vocabulary()
        let first = words.add(["X profile", "Bookmarks"]), second = words.add(["Brand Kit", "bookmarks"])
        #expect(first && second && words.words == ["Brand Kit", "bookmarks", "X profile"])
        // The same words in another order are nothing new.
        let same = words.add(["X profile"]), many = words.add((0..<200).map { "Name \($0)" })
        #expect(!same && many && words.words.count == Vocabulary.limit && words.words.first == "Name 0")
    }
    @Test func theOwnersPhrasesComeFirstAndTheListKeepsItsLimit() throws {
        let settings = try DictationSettings(vocabulary: "Skool\nTailscale")
        #expect(settings.hints(["tailscale", "Canva"]) == ["Skool", "Tailscale", "Canva"])
        #expect(try DictationSettings(vocabulary: "").hints(["Canva"]).isEmpty)
        #expect(settings.hints((0..<200).map { "Name \($0)" }).count == DictationSettings.limit)
        #expect(Tuning().hints && !Tuning("hints=0").hints && !Tuning.before.hints)
    }
}

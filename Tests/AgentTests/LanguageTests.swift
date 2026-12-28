@testable import Agent
import Foundation
import Speech
import Synchronization
import Testing

@Suite struct LanguageTests {
    private func locales(_ ids: String...) -> [Locale] { ids.map { Locale(identifier: $0) } }
    private func id(_ locale: Locale?) -> String? { locale?.identifier(.bcp47) }

    @Test func theMacsLanguageIsFoundUnlessAnotherIsPicked() async {
        let both = await SpeechLanguages(locales("en-US", "en-AU"), preferred: ["en-US"], region: "AU")
        #expect(id(both.locale(for: "")) == "en-AU" && both.unheard == nil)
        #expect(id(both.locale(for: "en-US")) == "en-US")
        let us = await SpeechLanguages(locales("en-US"), preferred: ["en-US"], region: "AU")
        #expect(id(us.locale(for: "")) == "en-US")
        // One that Apple does not have is never listened for.
        #expect(id(us.locale(for: "tlh-US")) == "en-US")
        #expect(await SpeechLanguages(locales("fr-CA"), preferred: ["en-US"], region: "US").detected == nil)
        #expect(await SpeechLanguages([], preferred: ["en-US"], region: "US").detected == nil)
    }

    @Test func speechAlreadyOnTheMacIsPreferredToADownload() async {
        let found = await SpeechLanguages(locales("en-US", "en-AU"), ready: ["en-US"], preferred: ["en-US"], region: "AU")
        #expect(id(found.detected) == "en-US")
    }

    @Test func theScriptCountsAndAppleSettlesTheRest() async {
        let all = locales("zh-CN", "zh-HK", "zh-TW", "es-ES", "es-MX")
        let simplified = await SpeechLanguages(all, preferred: ["zh-Hans-HK"], region: "HK") { _ in Locale(identifier: "zh-CN") }
        #expect(id(simplified.detected) == "zh-CN")
        let argentine = await SpeechLanguages(all, preferred: ["es-AR"], region: "AR") { _ in Locale(identifier: "es-MX") }
        #expect(id(argentine.detected) == "es-MX")
    }

    @Test func aLanguageAppleDoesNotHearFallsToTheNextOneAndSaysSo() async {
        let found = await SpeechLanguages(locales("da-DK", "en-GB"), preferred: ["is-IS", "da-DK"], region: "IS")
        #expect(id(found.detected) == "da-DK" && found.unheard == "Icelandic")
    }

    /// The list is Apple's, whole and with nothing added.
    @Test func everyLanguageOfferedIsOneAppleHears() async {
        let offered = Set(await SpeechLanguages.read().all.map { $0.identifier(.bcp47) })
        let words = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : [], dictated = await DictationTranscriber.supportedLocales
        let apple = Set((words + dictated).filter { $0.language.languageCode?.identifier != "mul" }.map { $0.identifier(.bcp47) })
        #expect(offered == apple)
    }

    @Test func languagesAreNamedInTheirOwnWords() async {
        let found = await SpeechLanguages(SpeechLanguages.merge(locales("fr-FR", "fr-CA", "mul-IN"), locales("fr-FR", "da-DK")), preferred: ["da"], region: "DK")
        #expect(found.all.map(found.name) == ["Dansk", "Français (Canada)", "Français (France)"])
    }

    @Test func aLoneStopWorksInEveryLanguageAppleHears() async {
        #expect(Interruption("¡Para!", in: "es") == .stop && Interruption("Arrête.", in: "fr") == .stop && Interruption("待って。", in: "ja") == .wait)
        #expect(Interruption("İptal", in: "tr") == .cancel && Interruption("Stop!", in: "ru") == .stop)
        // A word of one language is only a word in another, and inside a request it is one everywhere.
        #expect(Interruption("para") == nil && Interruption("vent", in: "fr") == nil && Interruption("para la música", in: "es") == nil)
        let codes = Set(await SpeechLanguages.read().all.compactMap { $0.language.languageCode?.identifier })
        // Kashmiri has only the English words: no reliable source for its own yet.
        #expect(codes.subtracting(Interruption.words.keys).subtracting(["en", "ks"]).isEmpty)
        for (language, words) in Interruption.words {
            #expect(Set(words.values) == [.stop, .cancel, .wait], "\(language)")
            for (word, meaning) in words { #expect(Interruption(word, in: language) == meaning, "\(language): \(word)") }
        }
    }

    @Test func onlyLanguagesNoLongerSpokenMakeWay() {
        let held = locales("en-US", "fr-FR", "de-DE", "es-ES", "it-IT")
        #expect(SpeechInput.surplus(held, for: locales("fr-FR"), limit: 5).isEmpty)
        #expect(SpeechInput.surplus(held, for: locales("nl-NL"), limit: 5) == held)
        #expect(SpeechInput.surplus(held, for: locales("nl-NL", "it-IT"), limit: 5).map { $0.identifier(.bcp47) } == ["en-US", "fr-FR", "de-DE", "es-ES"])
    }

    @Test func dictationOnItsOwnSaysWhereAPhraseEnds() {
        #expect(SpeechInput.dictationPreset(accurate: true, alone: true).reportingOptions.contains(.frequentFinalization))
        #expect(!SpeechInput.dictationPreset(accurate: true).reportingOptions.contains(.frequentFinalization))
    }

    @Test func theStarterVocabularyFollowsTheLanguage() throws {
        let defaults = try #require(UserDefaults(suiteName: "LanguageTests.\(UUID())"))
        func pick(_ language: String) {
            var settings = DictationSettings(defaults: defaults)
            settings.accent = language
            settings.save(to: defaults)
        }
        pick("en-US")
        #expect(DictationSettings(defaults: defaults).phrases.contains("right click"))
        pick("fr-FR")
        #expect(DictationSettings(defaults: defaults).phrases.isEmpty)
        pick("en-US")
        #expect(DictationSettings(defaults: defaults).phrases.contains("right click"))
        var own = try DictationSettings(vocabulary: "Ada")
        own.accent = "en-US"
        own.save(to: defaults)
        pick("fr-FR")
        #expect(DictationSettings(defaults: defaults).phrases == ["Ada"])
    }
}

@MainActor @Suite struct SpokenLanguageTests {
    @Test func stoppingInTheirOwnLanguageHaltsTheWork() async {
        for (text, language, halts) in [("Arrête", "fr", true), ("Arrête", "en", false)] {
            let brain = ScriptedBrain([[Step(.openApp("Notes")), Step(.done(""))]], hold: true), hands = RecordingHands(), log = Log()
            let agent = DirectAgent(brain: brain, hands: hands, eyes: { shot }, quiet: .milliseconds(5), lull: .milliseconds(40), status: { log.states.append($0) })
            func heard(_ text: String, _ from: Double, _ to: Double) -> Revision {
                Revision(range: from..<to, words: [], transcript: Fragment(start: from, end: to, text: text, final: false), language: language)
            }
            agent.ingest(heard("Ouvre les notes", 10, 12))
            agent.ingest(heard(text, 13, 13.5))
            await wait(40) { log.states.contains(.stopped) }
            #expect(log.states.contains(.stopped) == halts)
            await brain.release()
            agent.cancel()
        }
    }

    @Test func modelsAreToldTheLanguageOnlyWhenItIsNotEnglish() async {
        for (language, told) in [("en", false), ("nl", true)] {
            let brain = ScriptedBrain([[Step(.done("Klaar"))]]), log = Log(), agent = agent(brain, RecordingHands(), log)
            agent.standing = "Use Arc."
            agent.ingest(Revision(range: 0..<1, words: [], transcript: Fragment(start: 0, end: 1, text: "Open mijn mail", final: true), language: language))
            await wait { log.ended }
            let standing = await brain.turns.last?.source?.standing
            #expect(standing?.contains("Use Arc.") == true && standing?.contains("Dutch") == told)
        }
    }

    @Test func anotherLanguageTakesOverFromADownloadUnderWay() async throws {
        let assets = SpeechAssets(installed: { $0.identifier == "en_US" }, fetch: { _, progress in
            progress(0.4)
            try await Task.sleep(for: .seconds(30))
        })
        let first = Task { try await assets.prepare(Locale(identifier: "nl_NL")) }
        while !assets.fetching { await Task.yield() }
        try await assets.prepare(Locale(identifier: "en_US"))
        #expect(assets.state == .ready)
        await #expect(throws: (any Error).self) { try await first.value }
        #expect(assets.state == .ready)
    }

    /// Listening to the Mac's own sound gave up after three tries while the language was still on its way, and stayed off.
    @Test func aLanguageStillOnItsWayIsWaitedForNotGivenUpOn() async throws {
        let here = Mutex(false), tries = Mutex(0), nl = Locale(identifier: "nl_NL")
        let assets = SpeechAssets(installed: { _ in here.withLock { $0 } }, fetch: { _, _ in
            try await Task.sleep(for: .milliseconds(40))
            here.withLock { $0 = true }
        })
        let microphone = Task { try await assets.prepare(nl) }
        let found = try await SpeechInput.fetched(nl, by: assets) {
            tries.withLock { $0 += 1 }
            guard here.withLock({ $0 }) else { throw SpeechInput.missing }
            return "listening"
        }
        try await microphone.value
        #expect(found == "listening" && tries.withLock { $0 } == 2)
        // Anything else that is wrong is passed on, and nothing is fetched for it.
        await #expect(throws: SpeechInput.unsupported) { try await SpeechInput.fetched(nl, by: assets) { throw SpeechInput.unsupported } as String }
    }
}

import Foundation
import Speech

/// The languages Apple hears on this Mac, asked of its two speech engines each time, so the list is always macOS's own.
package struct SpeechLanguages: Sendable {
    package let all: [Locale]
    /// The Mac's own language, or the first of its other ones when Apple does not hear that. Nil when it hears none of them.
    package let detected: Locale?
    /// The Mac's own language, in English, when Apple does not hear it.
    package let unheard: String?

    package static func read() async -> SpeechLanguages {
        let live = SpeechTranscriber.isAvailable
        let words = live ? await SpeechTranscriber.supportedLocales : [], dictated = await DictationTranscriber.supportedLocales
        let wordsHere = Set((live ? await SpeechTranscriber.installedLocales : []).map { $0.identifier(.bcp47) })
        let dictatedHere = Set(await DictationTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        let needsWords = Set(words.map { $0.identifier(.bcp47) }), needsDictated = Set(dictated.map { $0.identifier(.bcp47) })
        let all = merge(words, dictated)
        let ready = all.map { $0.identifier(.bcp47) }.filter {
            (!needsWords.contains($0) || wordsHere.contains($0)) && (!needsDictated.contains($0) || dictatedHere.contains($0))
        }
        return await SpeechLanguages(all, ready: Set(ready)) { mac in
            if let match = await DictationTranscriber.supportedLocale(equivalentTo: mac) { return match }
            return live ? await SpeechTranscriber.supportedLocale(equivalentTo: mac) : nil
        }
    }

    init(_ all: [Locale], ready: Set<String> = [], preferred: [String] = Locale.preferredLanguages, region: Locale.Region? = Locale.current.region,
         equivalent: (Locale) async -> Locale? = { _ in nil }) async {
        self.all = all
        let macs = (preferred.isEmpty ? [Locale.current.identifier] : preferred).map { Locale(identifier: $0) }
        var found: (at: Int, locale: Locale)?
        for (index, mac) in macs.enumerated() where found == nil {
            if let match = await Self.match(mac, in: all, ready: ready, region: region, equivalent: equivalent) { found = (index, match) }
        }
        detected = found?.locale
        unheard = found?.at == 0 ? nil : macs.first?.language.languageCode.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.identifier) }
    }

    private static func match(_ mac: Locale, in all: [Locale], ready: Set<String>, region: Locale.Region?, equivalent: (Locale) async -> Locale?) async -> Locale? {
        let same = all.filter { $0.language.languageCode == mac.language.languageCode && $0.language.script == mac.language.script }
        // Speech that is already on the Mac comes first, so nothing is downloaded without need.
        for known in [same.filter { ready.contains($0.identifier(.bcp47)) }, same] {
            // The Mac's region can differ from the region in its preferred language.
            if let match = known.first(where: { $0.region == region }) ?? known.first(where: { $0.region == mac.language.region }) { return match }
        }
        guard let match = await equivalent(mac)?.identifier(.bcp47) else { return nil }
        return all.first { $0.identifier(.bcp47) == match }
    }

    static func merge(_ words: [Locale], _ dictated: [Locale]) -> [Locale] {
        var seen = Set<String>()
        // Apple has an entry for several languages at once, which is not one to pick.
        let all = (dictated + words).filter { $0.language.languageCode?.identifier != "mul" && seen.insert($0.identifier(.bcp47)).inserted }
        return all.map { (locale: $0, name: name($0, in: all)) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.locale)
    }

    /// The language picked, or the Mac's own when none is or Apple no longer has it.
    package func locale(for picked: String) -> Locale? { all.first { $0.identifier(.bcp47) == picked } ?? detected }

    /// In the language itself, for people who do not read English. The country is only said where there is more than one.
    package func name(_ locale: Locale) -> String { Self.name(locale, in: all) }
    private static func name(_ locale: Locale, in all: [Locale]) -> String {
        let code = locale.language.languageCode, id = locale.identifier(.bcp47)
        let alone = all.count { $0.language.languageCode == code } == 1
        let name = (alone ? code.flatMap { locale.localizedString(forLanguageCode: $0.identifier) } : nil) ?? locale.localizedString(forIdentifier: id) ?? id
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}

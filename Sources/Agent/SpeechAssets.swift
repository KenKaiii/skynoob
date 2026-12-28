import Foundation
import Speech

/// The Mac's own speech recognition for the owner's language. A new Mac may not have it yet; macOS then fetches it from Apple, once.
@MainActor package final class SpeechAssets {
    package enum State: Equatable, Sendable { case unknown, fetching(Double), ready, failed, unsupported }
    package static let shared = SpeechAssets()
    package private(set) var state = State.unknown
    package var fetching: Bool { if case .fetching = state { true } else { false } }

    /// Whether the language is on this Mac, or nil when it has no on-device speech at all.
    private let installed: (Locale) async -> Bool?
    private let fetch: (Locale, @escaping @MainActor (Double) -> Void) async throws -> Void
    private var work: (language: String, round: Int, task: Task<Void, any Error>)?
    private var round = 0

    init(installed: @escaping (Locale) async -> Bool? = SpeechAssets.onMac,
         fetch: @escaping (Locale, @escaping @MainActor (Double) -> Void) async throws -> Void = SpeechAssets.download) {
        self.installed = installed; self.fetch = fetch
    }

    /// Everyone who asks while it is being fetched waits for the same download, and stopping the microphone does not lose it.
    /// Another language takes over: from then on the state is about that one.
    package func prepare(_ asked: Locale? = nil) async throws {
        let locale = if let asked { asked } else { await SpeechLanguages.read().locale(for: DictationSettings().accent) }
        let language = locale?.identifier(.bcp47) ?? ""
        if let work, work.language == language { return try await work.task.value }
        work?.task.cancel()
        round += 1
        let mine = round, task = Task { try await run(locale, mine) }
        work = (language, mine, task)
        defer { if work?.round == mine { work = nil } }
        try await task.value
    }
    private func run(_ locale: Locale?, _ mine: Int) async throws {
        func show(_ next: State) { if round == mine { state = next } }
        guard let locale, let present = await installed(locale) else {
            show(.unsupported)
            throw SpeechInput.unsupported
        }
        if present { show(.ready); return }
        show(.fetching(0))
        do {
            try await fetch(locale) { [weak self] part in if self?.round == mine, self?.fetching == true { self?.state = .fetching(part) } }
            show(.ready)
        } catch {
            show(.failed)
            throw Issue("Speech couldn’t download", advice: "Check your internet and try again.")
        }
    }

    private static func onMac(_ locale: Locale) async -> Bool? {
        let words = await SpeechInput.transcribes(locale), dictated = await DictationTranscriber.supportedLocale(equivalentTo: locale) != nil
        guard words || dictated else { return nil }
        if words, (try? await SpeechInput.makeTranscriber(for: locale)) == nil { return false }
        if dictated, await SpeechInput.makeDictation(for: locale) == nil { return false }
        if !words, await SpeechInput.stopLocale() != nil, await SpeechInput.stopListener() == nil { return false }
        return true
    }
    private static func download(_ locale: Locale, progress: @escaping @MainActor (Double) -> Void) async throws {
        var modules = [any SpeechModule]()
        // Without a transcriber for the language, the English one is fetched to hear "stop".
        let transcribed = await SpeechInput.transcribes(locale) ? await SpeechTranscriber.supportedLocale(equivalentTo: locale) : await SpeechInput.stopLocale()
        if let words = transcribed {
            modules.append(SpeechTranscriber(locale: words, preset: .timeIndexedProgressiveTranscription))
        }
        if let words = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            modules.append(DictationTranscriber(locale: words, preset: SpeechInput.dictationPreset(accurate: true)))
        }
        await SpeechInput.makeRoom(for: [locale, transcribed].compactMap(\.self))
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: modules) else { return }
        let watch = Task {
            while !Task.isCancelled {
                progress(request.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { watch.cancel() }
        try await request.downloadAndInstall()
    }
}

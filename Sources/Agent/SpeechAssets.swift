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
    private var work: Task<Void, any Error>?

    init(installed: @escaping (Locale) async -> Bool? = SpeechAssets.onMac,
         fetch: @escaping (Locale, @escaping @MainActor (Double) -> Void) async throws -> Void = SpeechAssets.download) {
        self.installed = installed; self.fetch = fetch
    }

    /// Everyone who asks while it is being fetched waits for the same download, and stopping the microphone does not lose it.
    package func prepare(_ locale: Locale? = nil) async throws {
        if let work { return try await work.value }
        let task = Task { try await run(locale) }
        work = task
        defer { work = nil }
        try await task.value
    }
    private func run(_ asked: Locale?) async throws {
        let locale = if let asked { asked } else { DictationSettings().locale(in: await DictationSettings.installedAccents()) }
        guard let present = await installed(locale) else {
            state = .unsupported
            throw SpeechInput.unsupported
        }
        if present { state = .ready; return }
        state = .fetching(0)
        do {
            try await fetch(locale) { [weak self] part in if self?.fetching == true { self?.state = .fetching(part) } }
            state = .ready
        } catch {
            state = .failed
            throw Issue("Speech couldn’t download", advice: "Check your internet and try again.")
        }
    }

    private static func onMac(_ locale: Locale) async -> Bool? {
        guard SpeechTranscriber.isAvailable, await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else { return nil }
        guard (try? await SpeechInput.makeTranscriber(for: locale)) != nil else { return false }
        guard await DictationTranscriber.supportedLocale(equivalentTo: locale) != nil else { return true }
        return await SpeechInput.makeDictation(for: locale) != nil
    }
    private static func download(_ locale: Locale, progress: @escaping @MainActor (Double) -> Void) async throws {
        var modules = [any SpeechModule]()
        if let words = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            modules.append(SpeechTranscriber(locale: words, preset: .timeIndexedProgressiveTranscription))
        }
        if let words = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            modules.append(DictationTranscriber(locale: words, preset: SpeechInput.dictationPreset(accurate: true)))
        }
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

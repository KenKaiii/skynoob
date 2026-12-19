@preconcurrency import AVFoundation
import Speech
import Synchronization

final class SpeechGate: Sendable {
    private let interval = Mutex<ClosedRange<Double>?>(nil)
    func mute(_ muted: Bool, now: Double) {
        interval.withLock { range in
            if muted { range = (now - 0.05)...Double.infinity }
            else if let start = range?.lowerBound, start <= now { range = start...(now + 0.5) }
        }
    }
    func accepts(_ range: Range<Double>) -> Bool {
        interval.withLock { $0?.overlaps(range) != true }
    }
}

struct SpeechTimeline {
    let origin: Double
    private var offset: Double?
    init(origin: Double) { self.origin = origin }

    mutating func bounds(start: Double, end: Double, firstBuffer: Double?) -> Range<Double>? {
        guard start.isFinite, end.isFinite, start >= 0, end >= start else { return nil }
        // Capture may use host time; file and synthesized input start at zero even just after boot.
        if offset == nil {
            if let firstBuffer, firstBuffer.isFinite, abs(start - firstBuffer) < abs(start) {
                offset = abs(firstBuffer - origin) < 2 ? 0 : origin - firstBuffer
            } else { offset = origin }
        }
        let base = offset ?? origin
        return (base + start)..<(base + end)
    }
}

/// Turns voice-processed microphone buffers into what the recogniser wants. Voice processing hands over several channels; the first carries the cleaned voice.
private final class MicTap: @unchecked Sendable {
    private let mono: AVAudioFormat, target: AVAudioFormat
    private let converter: AVAudioConverter
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    init?(source: AVAudioFormat, target: AVAudioFormat, feed: AsyncStream<AnalyzerInput>.Continuation) {
        guard source.sampleRate > 0, source.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target) else { return nil }
        self.mono = mono; self.target = target; self.converter = converter; self.feed = feed
    }
    func push(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let source = buffer.floatChannelData,
              let single = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let voice = single.floatChannelData else { return }
        single.frameLength = buffer.frameLength
        voice[0].update(from: source[0], count: Int(buffer.frameLength))
        let room = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / mono.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { return }
        nonisolated(unsafe) var given = false
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return single
        }
        if failure == nil, out.frameLength > 0 { feed.yield(AnalyzerInput(buffer: out)) }
    }
    func end() { feed.finish() }
}

package actor SpeechInput {
    private var engine: AVAudioEngine?
    private var tap: MicTap?
    private let wantsEchoCancel: Bool
    /// True once the microphone is running with the Mac's own sound cancelled out of it.
    package nonisolated let cancelsEcho = Mutex(false)
    private var provider: CaptureInputSequenceProvider?
    private var analyzer: SpeechAnalyzer?
    private var stopped = false
    private let firstBuffer = Mutex<Double?>(nil)
    private(set) var recognitionResults = 0
    private(set) var rejectedRanges = 0
    private(set) var mutedResults = 0
    var power: Float? {
        provider?.captureAudioDataOutput.connections.flatMap(\.audioChannels).filter(\.isEnabled)
            .map(\.averagePowerLevel).filter(\.isFinite).max()
    }
    private nonisolated let gate = SpeechGate()
    package nonisolated func mute(_ muted: Bool) {
        gate.mute(muted, now: ProcessInfo.processInfo.systemUptime)
    }
    package init(echoCancel: Bool = true) { wantsEchoCancel = echoCancel }

    /// The microphone through the system's voice processing: whatever the Mac itself is playing (music, a video, the agent's own voice)
    /// is cancelled out of what the recogniser hears, and steady background noise is reduced.
    private func cleanVoice(for transcriber: SpeechTranscriber) async throws -> AsyncStream<AnalyzerInput> {
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Issue("No audio format for on-device speech.") }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        // Leave the user's music at its own volume while listening.
        input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        let format = input.outputFormat(forBus: 0)
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        guard let tap = MicTap(source: format, target: target, feed: feed) else { throw Issue("Microphone format is not usable.") }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in tap.push(buffer) }
        engine.prepare()
        try engine.start()
        self.engine = engine; self.tap = tap
        return stream
    }

    static func hasLocalSpeech(_ locale: Locale, status: AssetInventory.Status, installed: [Locale]) -> Bool {
        // macOS can report .supported for a transcriber whose locale is already installed.
        status == .installed || installed.contains(locale)
    }

    static func makeTranscriber(for requested: Locale) async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw Issue("On-device speech unavailable for this language.")
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        let status = await AssetInventory.status(forModules: [transcriber])
        let installed = status == .installed ? [] : await SpeechTranscriber.installedLocales
        guard hasLocalSpeech(locale, status: status, installed: installed) else {
            if status == .downloading { throw Issue("Speech is downloading. Try again shortly.") }
            throw Issue("On-device speech for \(locale.identifier) is not installed.")
        }
        return transcriber
    }

    package func start(audioDuration: (@Sendable (Double) -> Void)? = nil, ready: @MainActor @Sendable () -> Void, receive: @MainActor @Sendable (Revision) -> Void) async throws {
        let transcriber = try await Self.makeTranscriber(for: .current)
        try Task.checkCancellation()
        let allowed = await Permissions.microphone(AVCaptureDevice.authorizationStatus(for: .audio)) {
            await AVCaptureDevice.requestAccess(for: .audio)
        }
        guard allowed, let mic = AVCaptureDevice.default(for: .audio) else {
            throw Issue("Allow Microphone in Privacy & Security and connect a mic.")
        }
        try Task.checkCancellation()
        if wantsEchoCancel, let voice = try? await cleanVoice(for: transcriber) {
            let engine = SpeechAnalyzer(modules: [transcriber])
            guard !stopped else { return }
            analyzer = engine
            let origin = ProcessInfo.processInfo.systemUptime
            try await engine.start(inputSequence: voice)
            cancelsEcho.withLock { $0 = true }
            await ready()
            try await transcribe(transcriber, origin: origin, receive: receive)
            return
        }
        let capture = try await CaptureInputSequenceProvider.providerWithSession(from: mic, compatibleWith: [transcriber])
        let engine = SpeechAnalyzer(modules: [transcriber])
        try Task.checkCancellation()
        guard !stopped else { return }
        provider = capture
        analyzer = engine
        try await engine.start(inputSequence: capture.analyzerInputs.map { [weak self] input in
            self?.firstBuffer.withLock { time in
                if time == nil { time = input.bufferStartTime?.seconds ?? 0 }
            }
            audioDuration?(input.bufferDuration.seconds)
            return input
        })
        try Task.checkCancellation()
        guard !stopped else { return }
        let origin = ProcessInfo.processInfo.systemUptime
        capture.captureSession.startRunning()
        guard capture.captureSession.isRunning else { throw Issue("Microphone failed to start.") }
        await ready()
        try await transcribe(transcriber, origin: origin, receive: receive)
    }

    static func completeWords(_ words: [Fragment], transcript: Fragment) -> [Fragment] {
        // Speech may omit timing on individual runs, including a negation or interruption.
        guard !words.isEmpty, words.map(\.text).joined().tokens == transcript.text.tokens else { return [transcript] }
        return words
    }

    func transcribe(_ transcriber: SpeechTranscriber, origin: Double, receive: @MainActor @Sendable (Revision) -> Void) async throws {
        var timeline = SpeechTimeline(origin: origin)
        for try await result in transcriber.results {
            recognitionResults += 1
            try Task.checkCancellation()
            guard !stopped else { return }
            let value = result.text
            let range = result.range
            guard range.isValid, let bounds = timeline.bounds(start: range.start.seconds, end: range.end.seconds,
                                                              firstBuffer: firstBuffer.withLock({ $0 })) else {
                rejectedRanges += 1
                continue
            }
            let base = bounds.lowerBound - range.start.seconds
            let words = value.runs.compactMap { run -> Fragment? in
                guard let time = run.audioTimeRange, time.isValid, time.start.seconds.isFinite, time.end.seconds.isFinite else { return nil }
                return Fragment(start: base + time.start.seconds, end: base + time.end.seconds,
                                text: String(value[run.range].characters), final: result.isFinal)
            }
            // During playback only a standalone interruption may reach the command loop.
            if !gate.accepts(bounds) {
                guard Interruption(String(value.characters)) != nil else { mutedResults += 1; continue }
            }
            let fallback = Fragment(start: bounds.lowerBound, end: bounds.upperBound, text: String(value.characters), final: result.isFinal)
            await receive(Revision(range: bounds, words: Self.completeWords(words, transcript: fallback), transcript: fallback))
        }
    }

    package func stop() async {
        stopped = true
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            tap?.end()
            self.engine = nil; tap = nil
        }
        provider?.captureSession.stopRunning()
        provider = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
    }
}

package extension Revision {
    /// What was heard in this stretch of speech.
    var heard: String { (transcript.map { [$0] } ?? words).map(\.text).joined(separator: " ") }
    /// Whether the recogniser has settled on it.
    var settled: Bool { transcript?.final ?? words.allSatisfy(\.final) }
}

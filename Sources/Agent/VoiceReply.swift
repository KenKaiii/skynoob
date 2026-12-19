import AVFoundation

@MainActor protocol Replying: AnyObject {
    func speak(_ text: String) async -> Bool
    func interrupt()
}

@MainActor package final class VoiceReply: NSObject, Replying, AVSpeechSynthesizerDelegate {
    private lazy var engine: AVSpeechSynthesizer = {
        let engine = AVSpeechSynthesizer()
        engine.delegate = self
        return engine
    }()
    private var pending: CheckedContinuation<Bool, Never>?
    private var current: ObjectIdentifier?
    private(set) var delivered: String?
    package override init() { super.init() }
    func speak(_ text: String) async -> Bool {
        interrupt()
        guard !Task.isCancelled, !text.isEmpty, let voice = AVSpeechSynthesisVoice(language: "en-US") else { return false }
        let line = AVSpeechUtterance(string: text)
        line.voice = voice
        current = ObjectIdentifier(line)
        return await withCheckedContinuation { continuation in
            pending = continuation
            engine.speak(line)
        }
    }
    package func interrupt() {
        current = nil
        delivered = nil
        if pending != nil { engine.stopSpeaking(at: .immediate) }
        pending?.resume(returning: false)
        pending = nil
    }
    private func finish(_ id: ObjectIdentifier, text: String?) {
        guard id == current else { return }
        current = nil
        delivered = text
        pending?.resume(returning: text != nil)
        pending = nil
    }
    nonisolated package func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance), text = utterance.speechString
        Task { @MainActor in self.finish(id, text: text) }
    }
    nonisolated package func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finish(id, text: nil) }
    }
}

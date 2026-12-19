import Foundation
import Speech
import Testing
@testable import Agent

struct SpeechTests {
    @Test func installedTranscriberIsUsableDespiteSupportedInventoryStatus() {
        let us = Locale(identifier: "en_US")
        #expect(SpeechInput.hasLocalSpeech(us, status: .supported, installed: [us]))
        #expect(SpeechInput.hasLocalSpeech(us, status: .installed, installed: []))
        #expect(!SpeechInput.hasLocalSpeech(us, status: .supported, installed: [Locale(identifier: "en_GB")]))
        #expect(!SpeechInput.hasLocalSpeech(us, status: .downloading, installed: []))
    }
}

extension SpeechTests {
    @Test func relativeAudioDuringFirstHourAfterBootStaysOnUptimeClock() {
        var clock = SpeechTimeline(origin: 42)
        #expect(clock.bounds(start: 1, end: 2, firstBuffer: 0) == 43..<44)
        #expect(clock.bounds(start: 44, end: 45, firstBuffer: 0) == 86..<87)
        #expect(clock.bounds(start: 2, end: 1, firstBuffer: 0) == nil)
    }
    @Test func microphoneHostTimeIsNotAddedTwice() {
        var clock = SpeechTimeline(origin: 15000)
        #expect(clock.bounds(start: 15001, end: 15002, firstBuffer: 15000.1) == 15001..<15002)
        var relative = SpeechTimeline(origin: 15000)
        #expect(relative.bounds(start: 1, end: 2, firstBuffer: 15000.1) == 15001..<15002)
    }
}

extension SpeechTests {
    @Test func unindexedWordsCannotDisappearFromAnUtterance() {
        let indexed = Fragment(start: 0.3, end: 1, text: "select tools", final: false)
        for text in ["don't select tools", "select tools wait", "stop select tools"] {
            let full = Fragment(start: 0, end: 2, text: text, final: false)
            #expect(SpeechInput.completeWords([indexed], transcript: full).map(\.text) == [text])
        }
        let full = Fragment(start: 0, end: 2, text: "Select tools.", final: false)
        #expect(SpeechInput.completeWords([indexed], transcript: full).first?.start == 0.3)
    }
}

extension SpeechTests {
    @Test func interruptionIsASeparateChannel() {
        #expect(Interruption("WAIT!") == .wait)
        #expect(Interruption("type stop and then cancel") == nil)
        #expect(Interruption("wait for the next train") == nil)
    }
}

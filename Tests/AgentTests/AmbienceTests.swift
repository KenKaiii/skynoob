import Foundation
import Testing
@testable import Agent

@Suite struct AmbienceTests {
    /// Renders a stretch of the setup's music with no speakers and reports how loud it was.
    private func render(_ music: Ambience, seconds: Double, rate: Double = 44100) -> (rms: Double, peak: Double, clean: Bool) {
        let block = 512, total = Int(seconds * rate)
        var left = [Float](repeating: 0, count: block), right = left
        var energy = 0.0, peak = 0.0, clean = true, done = 0
        while done < total {
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    guard let lp = l.baseAddress, let rp = r.baseAddress else { return }
                    music.render(left: lp, right: rp, count: block)
                }
            }
            for index in 0..<block {
                let a = Double(left[index]), b = Double(right[index])
                if !a.isFinite || !b.isFinite { clean = false }
                energy += a * a + b * b; peak = max(peak, abs(a), abs(b))
            }
            done += block
        }
        return ((energy / Double(2 * done)).squareRoot(), peak, clean)
    }
    private func decibels(_ value: Double) -> Double { 20 * log10(max(value, 1e-9)) }

    @Test func musicStaysWarmAndNeverClips() {
        let music = Ambience(rate: 44100, seed: 7)
        _ = render(music, seconds: 6)
        var quietest = 0.0, loudest = -200.0
        for scene in [Ambience.Scene.welcome, .access, .model, .practice, .ready] {
            music.scene(scene)
            music.cue(.step); music.cue(.grant(2))
            let heard = render(music, seconds: 12)
            #expect(heard.clean)
            #expect(heard.peak < 0.9)
            quietest = min(quietest, decibels(heard.rms)); loudest = max(loudest, decibels(heard.rms))
        }
        // The setup the owner approved sat between -23 and -17 dBFS.
        #expect(quietest > -27 && loudest < -14)
        #expect(music.heard > 0)
    }

    @Test func mutedMusicIsSilentAndLaunchFadesOut() {
        let music = Ambience(rate: 44100, seed: 3)
        _ = render(music, seconds: 4)
        music.play(false)
        _ = render(music, seconds: 2)
        #expect(render(music, seconds: 2).peak < 0.001)
        music.play(true)
        _ = render(music, seconds: 4)
        music.cue(.launch); music.hush(true, slow: true)
        #expect(render(music, seconds: 2).peak > 0.02)
        _ = render(music, seconds: 14)
        #expect(render(music, seconds: 2).peak < 0.002)
    }

    @Test func sameSeedPlaysTheSameMusic() {
        let first = render(Ambience(rate: 44100, seed: 11), seconds: 8), second = render(Ambience(rate: 44100, seed: 11), seconds: 8)
        #expect(first.rms == second.rms && first.peak == second.peak)
    }
}

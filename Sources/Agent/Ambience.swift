import Foundation
import Synchronization

/// The setup's music and its sounds, made here from sine waves and noise so the app carries no sound files.
/// Warm on top and slightly wrong underneath: the chord leans out of key and back, the pitch never quite holds still,
/// something slow keeps sinking, and every sound the setup makes is thrown into a long echo that the music keeps.
package final class Ambience: @unchecked Sendable {
    package enum Scene: String, Sendable { case welcome, access, model, practice, ready }
    package enum Cue: Sendable, Equatable { case step, grant(Int), listen, done, error, tap, launch }
    private enum Order { case scene(Scene, calm: Bool), settle, cue(Cue), play(Bool), hush(Bool, slow: Bool), duck(Bool) }
    private enum Mood: Int { case home, aug, far, low }

    // One A is held underneath. The five voices above it slide a semitone at a time between these.
    private static let moods: [[Double]] = [
        [164.81, 220, 277.18, 329.63, 493.88], // A, open and warm
        [174.61, 220, 277.18, 349.23, 440], // the fifth has crept up
        [174.61, 220, 261.63, 349.23, 440], // the same notes, now in another key
        [164.81, 220, 261.63, 329.63, 493.88] // the third has sagged to minor
    ]
    // Each step leans its own way, drifts to a second lean and back, and comes home when what it asks for is done.
    private static let scenes: [Scene: (Mood, Mood)] = [.welcome: (.home, .aug), .access: (.aug, .far), .model: (.far, .low), .practice: (.low, .aug), .ready: (.home, .home)]
    private static let bells: [[Double]] = [
        [440, 493.88, 554.37, 659.25, 739.99, 880], [440, 493.88, 554.37, 698.46, 880],
        [440, 523.25, 587.33, 698.46, 783.99, 880], [440, 493.88, 523.25, 659.25, 783.99, 880]
    ]
    private static let triads: [[Double]] = [[554.37, 659.25, 880], [554.37, 698.46, 880], [523.25, 698.46, 880], [523.25, 659.25, 880]]
    private static let steps: [[Double]] = [[659.25, 880], [554.37, 698.46], [523.25, 698.46], [659.25, 523.25]]
    private static let level = 0.5, high = 1568.0, low = 98.0, span = 280.0

    private let orders = Mutex<[Order]>([])
    private let meter = Mutex<Float>(0)
    private let rate: Double
    private var chance: Chance
    /// How far off things are allowed to drift. The owner settled on the middle of three.
    private let amount = 1.0
    private var clock = 0.0, nextBeat = 0.0
    private var playing = true, hushed = false
    private var mood = Mood.home, pair = (Mood.home, Mood.aug), shade = 0, side = 1.0
    private struct Due { var lean = 0.0, bell = 0.0, air = 0.0, whisper = 0.0, thud = 0.0 }
    private var due = Due()

    private var volume = Glide(0), duck = Glide(1), pad = Glide(1), airGain = Glide(0), airBand = Glide(400)
    private var airPan = (from: 0.0, to: 0.0, start: 0.0, length: 1.0)
    private var voices = [Voice]()
    private var notes = [Note](repeating: Note(), count: 40)
    private var fallPhase = [0.0, 0.0, 0.0, 0.0]
    private var noise: UInt64 = 0x9E37_79B9_7F4A_7C15
    private var padFilter = [Biquad(), Biquad()], airFilters = [Biquad(), Biquad()], sinkFilter = Biquad(), thudFilter = Biquad()
    private var echo: [Echo]
    private var feedback = 0.62
    private var room: Room
    private var squeeze = 1.0

    package init(rate: Double, seed: UInt64 = UInt64.random(in: 1...UInt64.max)) {
        self.rate = rate
        chance = Chance(seed)
        room = Room(rate: rate)
        echo = [Echo(seconds: 0.61, pan: -0.55, sway: 0.11, depth: 0.003, rate: rate), Echo(seconds: 0.87, pan: 0.55, sway: 0.17, depth: 0.004, rate: rate)]
        voices.append(Voice(110, gain: 0.07, swell: 0.031, chance: &chance))
        for (index, pitch) in Self.moods[0].enumerated() {
            voices.append(Voice(pitch, gain: index == 0 ? 0.05 : 0.034, swell: 0.043 + Double(index) * 0.0115, chance: &chance))
        }
        sinkFilter.lowpass(600, q: 0.708, rate: rate); thudFilter.lowpass(320, q: 0.708, rate: rate)
        airFilters[1].lowpass(1100, q: 0.708, rate: rate)
        due = Due(lean: chance.between(10, 15), bell: 3, air: chance.between(4, 8), whisper: chance.between(6, 11), thud: chance.between(16, 34))
        airGain.go(0.03 * amount, at: 0, tau: 0.4)
        volume.go(Self.level, at: 0, tau: 1.6)
    }

    // MARK: What the setup asks for. Safe from any thread; each takes effect at the next stretch of sound.

    package func scene(_ scene: Scene, calm: Bool = false) { send(.scene(scene, calm: calm)) }
    /// What was pending is done: the chord comes home, and the room keeps the note.
    package func settle() { send(.settle) }
    package func cue(_ cue: Cue) { send(.cue(cue)) }
    package func play(_ on: Bool) { send(.play(on)) }
    package func hush(_ quiet: Bool, slow: Bool = false) { send(.hush(quiet, slow: slow)) }
    /// Lower while the microphone is open, so the music does not talk over the owner.
    package func duck(_ low: Bool) { send(.duck(low)) }
    /// How loud the music is right now, 0 to 1, for the mark to move with.
    package var heard: Double { Double(meter.withLock { $0 }) }
    private func send(_ order: Order) { orders.withLock { $0.append(order) } }

    // MARK: Sound

    /// Fills both channels with the next `count` samples. Called on the sound thread, or directly when measuring.
    package func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        let pending = orders.withLock { waiting in
            let taken = waiting
            waiting.removeAll(keepingCapacity: true)
            return taken
        }
        for order in pending { obey(order) }
        var done = 0, energy = 0.0
        while done < count {
            if clock >= nextBeat { beat(); nextBeat = clock + 0.5 }
            let block = min(32, count - done)
            prepare(Double(block) / rate)
            for index in done..<(done + block) {
                let out = sample()
                left[index] = Float(out.0); right[index] = Float(out.1)
                energy += out.0 * out.0 + out.1 * out.1
            }
            done += block
        }
        let loud = Float(min(1, (energy / Double(max(1, 2 * count))).squareRoot() * 6))
        meter.withLock { $0 = loud }
    }

    private var target: Double { playing && !hushed ? Self.level : 0 }
    private var wow = 0.0, wowDepth = Glide(0), slipDepth = Glide(0), sinkGain = Glide(0), swayDepth = Glide(0)
    private var sweep = 0.0, pan = 0.0, fallGain = [0.0, 0.0, 0.0, 0.0], fallStep = [0.0, 0.0, 0.0, 0.0]
    private var started = false

    /// Everything that moves slowly is worked out once per short block.
    private func prepare(_ span: Double) {
        if !started {
            started = true
            wowDepth.go(6 * amount, at: 0, tau: 0.4); slipDepth.go(3.5 * amount, at: 0, tau: 0.4)
            sinkGain.go(0.0035 * amount, at: 0, tau: 0.4); swayDepth.go(amount, at: 0, tau: 0.4)
        }
        let now = clock
        volume.step(now, span); duck.step(now, span); pad.step(now, span); airGain.step(now, span); airBand.step(now, span)
        wowDepth.step(now, span); slipDepth.step(now, span); sinkGain.step(now, span); swayDepth.step(now, span)
        // The tape every voice is on: two slow wobbles that never line up.
        wow = wowDepth.value * (0.45 * sin(2 * .pi * 0.29 * now) + sin(2 * .pi * 0.071 * now))
        for index in voices.indices { voices[index].prepare(now, span, wow: wow, slip: slipDepth.value, rate: rate) }
        sweep = 1100 + 420 * sin(2 * .pi * 0.021 * now)
        for index in padFilter.indices { padFilter[index].lowpass(sweep, q: 1.047, rate: rate) }
        airFilters[0].bandpass(airBand.value, q: 0.9, rate: rate)
        pan = airPan.from + (airPan.to - airPan.from) * min(1, max(0, (now - airPan.start) / airPan.length))
        // Four faint tones an octave apart, always falling and never arriving.
        for index in 0..<4 {
            let part = (now / Self.span + Double(index) / 4).truncatingRemainder(dividingBy: 1)
            fallStep[index] = Self.high * pow(Self.low / Self.high, part) * pow(2, wow / 1200) / rate
            fallGain[index] = pow(sin(.pi * part), 2)
        }
        for index in echo.indices { echo[index].prepare(now, sway: swayDepth.value, rate: rate) }
        for index in notes.indices where notes[index].live { notes[index].prepare(now, wow: wow, rate: rate) }
    }

    private func sample() -> (Double, Double) {
        var padL = 0.0, padR = 0.0, bellL = 0.0, bellR = 0.0, cueL = 0.0, cueR = 0.0, thud = 0.0
        var held = 0.0
        for index in voices.indices { held += voices[index].next() }
        padL = held; padR = held
        var sink = 0.0
        for index in 0..<4 {
            fallPhase[index] += fallStep[index]
            if fallPhase[index] >= 1 { fallPhase[index] -= 1 }
            sink += sin(2 * .pi * fallPhase[index]) * fallGain[index]
        }
        sink = sinkFilter.run(sink * sinkGain.value)
        padL += sink; padR += sink
        for index in notes.indices where notes[index].live {
            let value = notes[index].next(clock)
            let l = value * notes[index].left, r = value * notes[index].right
            switch notes[index].bus {
            case .pad: padL += l; padR += r
            case .bell: bellL += l; bellR += r
            case .cue: cueL += l; cueR += r
            case .thud: thud += value
            }
        }
        padL = padFilter[0].run(padL * pad.value); padR = padFilter[1].run(padR * pad.value)
        thud = thudFilter.run(thud)
        // Air moving through the room, from one side to the other.
        noise = noise &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let white = Double(Int64(bitPattern: noise) >> 11) / Double(1 << 52)
        let air = airFilters[1].run(airFilters[0].run(white)) * airGain.value
        let angle = (pan + 1) * .pi / 4
        let airL = air * cos(angle), airR = air * sin(angle)

        // The echo: two uneven repeats that pass each sound back and forth, duller and less steady every time.
        let thrown = 0.3 * (bellL + bellR) / 2 + 0.6 * (cueL + cueR) / 2
        let first = echo[0].read(), second = echo[1].read()
        echo[0].write(thrown + second * feedback); echo[1].write(first * feedback)
        let echoL = first * echo[0].left + second * echo[1].left, echoR = first * echo[0].right + second * echo[1].right

        let wet = room.run(padL + 0.8 * bellL + 0.3 * cueL + airL + 0.45 * thud + 0.35 * echoL,
                           padR + 0.8 * bellR + 0.3 * cueR + airR + 0.45 * thud + 0.35 * echoR)
        var l = 0.5 * padL + 0.3 * bellL + 0.38 * cueL + 0.18 * airL + 0.4 * thud + 0.36 * echoL + 0.75 * wet.0
        var r = 0.5 * padR + 0.3 * bellR + 0.38 * cueR + 0.18 * airR + 0.4 * thud + 0.36 * echoR + 0.75 * wet.1
        let gain = volume.value * duck.value
        l *= gain; r *= gain

        // A gentle hold on the loudest moments, with the lift that goes with it.
        let peak = max(abs(l), abs(r)), knee = 0.0631, bend = 1.94
        let wanted = peak > knee ? (knee + (1 - exp(-bend * (peak - knee))) / bend) / peak : 1
        squeeze += (wanted - squeeze) * (wanted < squeeze ? 1 - exp(-1 / (0.003 * rate)) : 1 - exp(-1 / (0.25 * rate)))
        clock += 1 / rate
        return (l * squeeze * 1.525, r * squeeze * 1.525)
    }

    // MARK: What happens when

    private func obey(_ order: Order) {
        let now = clock
        switch order {
        case .scene(let scene, let calm):
            guard let next = Self.scenes[scene] else { return }
            pair = calm && next.0 != .home ? (.home, next.0) : next
            shade = 0
            lean(pair.0, at: now + 0.1)
            due.lean = now + chance.between(17, 27) / amount
        case .settle:
            if pair.0 != .home { pair = (.home, pair.0) }
            shade = 0
            lean(.home, at: now + 0.35, tau: 1.7)
            due.lean = now + chance.between(22, 30)
            guard target > 0 else { return }
            swell(220, 0.03, at: now + 0.3, shape: (1.6, 2.5, 7), bus: .pad, pan: -0.2, tape: true)
            swell(329.63, 0.022, at: now + 0.5, shape: (1.9, 2.5, 7), bus: .pad, pan: 0.2, tape: true)
            breathe(now, to: 1.3)
        case .cue(let cue): strike(cue)
        case .play(let on):
            playing = on
            volume.go(target, at: now, tau: 0.12, clearing: true)
        case .hush(let quiet, let slow):
            hushed = quiet
            volume.go(target, at: now + (slow ? 1.6 : 0), tau: slow ? 1.7 : 0.25, clearing: true)
        case .duck(let low): duck.go(low ? 0.3 : 1, at: now, tau: low ? 0.12 : 0.6, clearing: true)
        }
    }

    private func strike(_ cue: Cue) {
        guard target > 0 else { return }
        let at = clock + 0.02, small = cue == .tap
        let struck: [(pitch: Double, after: Double, gain: Double)]
        switch cue {
        case .step: struck = [(220, 0, 0.2)] + Self.steps[mood.rawValue].enumerated().map { ($1, 0.05 + Double($0) * 0.1, 0.25) }
        case .grant(let nth): struck = [(Self.triads[mood.rawValue][min(max(nth, 1), 3) - 1], 0, 0.28)]
        case .listen: struck = [(659.25, 0, 0.26), (987.77, 0.08, 0.26)]
        case .done: struck = [(440, 0, 0.26), (659.25, 0.11, 0.26), (987.77, 0.22, 0.26)]
        case .error: struck = [(220, 0, 0.26), (311.13, 0.015, 0.26)]
        case .tap: struck = [(880, 0, 0.12)]
        case .launch: struck = [440, 554.37, 659.25, 880, 987.77, 1318.5].enumerated().map { ($1, Double($0) * 0.11, 0.24) }
        }
        for note in struck {
            bell(note.pitch, note.gain, at: at + note.after, ring: small ? 1.3 : 3, sag: 9 * amount, bus: .cue, pan: chance.between(-0.25, 0.25))
        }
        guard !small else { return }
        // The music takes up the note an octave down and swells to meet it.
        swell(struck[struck.count > 1 ? 1 : 0].pitch / 2, 0.02, at: at + 0.08, shape: (1.2, 1.5, 6), bus: .pad, tape: true)
        breathe(at, to: cue == .launch ? 1.45 : 1.22)
        if cue == .launch { thud(at: at, gain: 0.5) }
    }

    private func beat() {
        let now = clock
        if now >= due.lean, pair.0 != pair.1 {
            shade = 1 - shade
            lean(shade == 1 ? pair.1 : pair.0, at: now + 0.05)
            due.lean = now + (shade == 1 ? chance.between(9, 14) * pow(amount, 0.6) : chance.between(17, 27) / amount)
        }
        guard target > 0 else { return }
        if now >= due.bell {
            let scale = Self.bells[mood.rawValue], place = chance.between(-0.7, 0.7)
            let pitch = scale[chance.index(scale.count)] * (chance.unit() < 0.1 * amount ? 0.975 : 1)
            // One in five is played backwards: it grows, then is gone.
            if chance.unit() < 0.2 * amount {
                swell(pitch, 0.13, at: now + 0.05, shape: (chance.between(1.2, 1.9), 0, 0.1), bus: .bell, pan: place)
            } else {
                bell(pitch, chance.between(0.07, 0.115), at: now + 0.05, ring: 3.2, sag: 12 * amount, bus: .bell, pan: place)
            }
            due.bell = now + chance.between(5.5, 12)
        }
        if now >= due.air {
            let rise = chance.between(2.6, 5), fall = chance.between(4.5, 8)
            side = -side
            airGain.go(chance.between(0.2, 0.32) * amount, at: now, tau: rise / 3, clearing: true); airGain.go(0.03 * amount, at: now + rise, tau: fall / 3)
            airBand.go(chance.between(620, 820), at: now, tau: rise / 2, clearing: true); airBand.go(400, at: now + rise, tau: fall / 2)
            airPan = (-0.65 * side, 0.65 * side, now, rise + fall)
            due.air = now + rise + fall + chance.between(5, 15)
        }
        if now >= due.whisper {
            // An overtone of the held A, the ones no keyboard has.
            let overtone = [7.0, 9, 11][chance.index(3)]
            swell(110 * overtone, 0.0055 * amount, at: now + 0.05, shape: (chance.between(3, 5), chance.between(1, 3), chance.between(4, 6)),
                  bus: .pad, pan: chance.between(-0.5, 0.5), tape: true)
            due.whisper = now + chance.between(8, 17)
        }
        if now >= due.thud {
            thud(at: now + 0.05, gain: 0.2 * amount)
            due.thud = now + chance.between(38, 75) / amount
        }
    }

    /// Slide the voices to another lean, each in its own time, so the chord passes through notes that are in no key.
    private func lean(_ next: Mood, at: Double, tau: Double = 2.6) {
        mood = next
        for (index, pitch) in Self.moods[next.rawValue].enumerated() {
            voices[index + 1].pitch.go(pitch, at: at + chance.between(0, 3), tau: tau, clearing: true)
        }
    }
    private func breathe(_ at: Double, to: Double) {
        pad.go(to, at: at, tau: 0.35, clearing: true); pad.go(1, at: at + 0.9, tau: 2.4)
    }
    private func free() -> Int? { notes.firstIndex { !$0.live } }
    /// A glass note. It droops a little as it rings, and goes into the echo as well as the room.
    private func bell(_ pitch: Double, _ gain: Double, at: Double, ring: Double, sag: Double, bus: Note.Bus, pan: Double = 0) {
        guard let slot = free() else { return }
        notes[slot] = Note(kind: .bell, bus: bus, pitch: pitch, peak: gain, start: at, a: ring, b: sag, pan: pan)
    }
    /// A note that grows instead of striking: the hum the music keeps after a sound, an overtone of the held A, or a bell played backwards.
    /// `shape` is how long it takes to rise, to hold and to fall away.
    private func swell(_ pitch: Double, _ peak: Double, at: Double, shape: (rise: Double, hold: Double, fall: Double), bus: Note.Bus, pan: Double = 0, tape: Bool = false) {
        guard let slot = free() else { return }
        notes[slot] = Note(kind: .swell, bus: bus, pitch: pitch, peak: peak, start: at, a: shape.rise, b: shape.hold, c: shape.fall, pan: pan, tape: tape)
    }
    /// Something soft and low, a long way off.
    private func thud(at: Double, gain: Double) {
        guard let slot = free() else { return }
        notes[slot] = Note(kind: .thud, bus: .thud, pitch: 150, peak: gain, start: at, pan: 0)
    }
}

/// Repeatable chance, so a stretch of music can be rendered twice and compared.
private struct Chance {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed == 0 ? 0x2545_F491_4F6C_DD1D : seed }
    mutating func unit() -> Double {
        state ^= state >> 12; state ^= state << 25; state ^= state >> 27
        return Double((state &* 0x2545_F491_4F6C_DD1D) >> 11) / Double(1 << 53)
    }
    mutating func between(_ low: Double, _ high: Double) -> Double { low + unit() * (high - low) }
    mutating func index(_ count: Int) -> Int { min(count - 1, Int(unit() * Double(count))) }
}

/// A value that drifts towards where it was last sent, each move starting at its own time.
private struct Glide {
    private(set) var value: Double
    private var aim: Double, tau = 0.0
    private var moves = [(at: Double, to: Double, tau: Double)]()
    init(_ value: Double) { self.value = value; aim = value; moves.reserveCapacity(4) }
    mutating func go(_ to: Double, at: Double, tau: Double, clearing: Bool = false) {
        if clearing { moves.removeAll(keepingCapacity: true) }
        moves.append((at, to, tau))
    }
    mutating func step(_ now: Double, _ span: Double) {
        while let next = moves.first, next.at <= now { aim = next.to; tau = next.tau; moves.removeFirst() }
        value = tau > 0 ? value + (aim - value) * (1 - exp(-span / tau)) : aim
    }
}

/// A held voice: two strings a hair apart, each slipping a little on its own, all of them on the same unsteady tape.
private struct Voice {
    var pitch: Glide
    private let gain: Double, swell: Double, slips: [Double]
    private var phases = [0.0, 0.0], steps = [0.0, 0.0], loud = 0.0
    init(_ pitch: Double, gain: Double, swell: Double, chance: inout Chance) {
        self.pitch = Glide(pitch); self.gain = gain; self.swell = swell
        slips = [chance.between(0.017, 0.07), chance.between(0.017, 0.07)]
        phases = [chance.unit(), chance.unit()]
    }
    mutating func prepare(_ now: Double, _ span: Double, wow: Double, slip: Double, rate: Double) {
        pitch.step(now, span)
        for index in 0..<2 {
            let cents = (index == 0 ? -5.0 : 5) + wow + slip * sin(2 * .pi * slips[index] * now)
            steps[index] = pitch.value * pow(2, cents / 1200) / rate
        }
        loud = gain * (1 + 0.55 * sin(2 * .pi * swell * now))
    }
    mutating func next() -> Double {
        var out = 0.0
        for index in 0..<2 {
            phases[index] += steps[index]
            if phases[index] >= 1 { phases[index] -= 1 }
            out += sin(2 * .pi * phases[index])
        }
        return out * loud
    }
}

/// One sound with a beginning and an end: a bell, a swell or a thud.
private struct Note {
    enum Kind { case bell, swell, thud }
    enum Bus { case pad, bell, cue, thud }
    private static let partials: [(ratio: Double, share: Double)] = [(1, 1), (2.01, 0.18), (2.76, 0.07)]
    var live = false
    var kind = Kind.bell, bus = Bus.bell
    var pitch = 0.0, peak = 0.0, start = 0.0, a = 0.0, b = 0.0, c = 0.0
    var left = 0.0, right = 0.0, tape = false
    private var phases = (0.0, 0.0, 0.0), step = 0.0

    init() {}
    init(kind: Kind, bus: Bus, pitch: Double, peak: Double, start: Double, a: Double = 0, b: Double = 0, c: Double = 0, pan: Double, tape: Bool = false) {
        live = true
        self.kind = kind; self.bus = bus; self.pitch = pitch; self.peak = peak; self.start = start; self.a = a; self.b = b; self.c = c; self.tape = tape
        let angle = (pan + 1) * .pi / 4
        left = cos(angle); right = sin(angle)
    }

    mutating func prepare(_ now: Double, wow: Double, rate: Double) {
        let age = now - start
        switch kind {
        case .bell:
            let droop = age > 0.25 ? -b * (1 - exp(-(age - 0.25) / (a / 3))) : 0
            step = pitch * pow(2, droop / 1200) / rate
            if age > a + 0.1 { live = false }
        case .swell:
            step = pitch * (tape ? pow(2, wow / 1200) : 1) / rate
            if age > a + b + c * 1.7 { live = false }
        case .thud:
            step = 150 * pow(58.0 / 150, min(1, max(0, age) / 0.5)) / rate
            if age > 1.4 { live = false }
        }
    }

    mutating func next(_ now: Double) -> Double {
        let age = now - start
        guard live, age >= 0 else { return 0 }
        let level: Double
        switch kind {
        case .bell: level = age < 0.014 ? peak * age / 0.014 : peak * pow(0.0001 / peak, (age - 0.014) / (a - 0.014))
        case .swell:
            if age < a { level = 0.0001 * pow(peak / 0.0001, age / a) }
            else if age < a + b { level = peak }
            else { level = peak * exp(-(age - a - b) / (c / 4)) }
        case .thud: level = age < 0.035 ? peak * age / 0.035 : peak * pow(0.0001 / peak, (age - 0.035) / 1.265)
        }
        phases.0 += step
        if phases.0 >= 1 { phases.0 -= 1 }
        guard kind == .bell else { return sin(2 * .pi * phases.0) * level }
        phases.1 += step * Self.partials[1].ratio; phases.2 += step * Self.partials[2].ratio
        if phases.1 >= 1 { phases.1 -= 1 }
        if phases.2 >= 1 { phases.2 -= 1 }
        return (sin(2 * .pi * phases.0) + Self.partials[1].share * sin(2 * .pi * phases.1) + Self.partials[2].share * sin(2 * .pi * phases.2)) * level
    }
}

private struct Biquad {
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    private mutating func set(_ b: (Double, Double, Double), _ a: (Double, Double, Double)) {
        b0 = b.0 / a.0; b1 = b.1 / a.0; b2 = b.2 / a.0; a1 = a.1 / a.0; a2 = a.2 / a.0
    }
    mutating func lowpass(_ pitch: Double, q: Double, rate: Double) {
        let w = 2 * Double.pi * min(pitch, rate * 0.45) / rate, alpha = sin(w) / (2 * q), k = cos(w)
        set(((1 - k) / 2, 1 - k, (1 - k) / 2), (1 + alpha, -2 * k, 1 - alpha))
    }
    mutating func highpass(_ pitch: Double, q: Double, rate: Double) {
        let w = 2 * Double.pi * pitch / rate, alpha = sin(w) / (2 * q), k = cos(w)
        set(((1 + k) / 2, -(1 + k), (1 + k) / 2), (1 + alpha, -2 * k, 1 - alpha))
    }
    mutating func bandpass(_ pitch: Double, q: Double, rate: Double) {
        let w = 2 * Double.pi * pitch / rate, alpha = sin(w) / (2 * q), k = cos(w)
        set((alpha, 0, -alpha), (1 + alpha, -2 * k, 1 - alpha))
    }
    mutating func run(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

/// One side of the echo: a repeat whose length wavers, duller and thinner each time round.
private struct Echo {
    let left: Double, right: Double
    private let seconds: Double, sway: Double, depth: Double
    private var line: [Double], head = 0, back = 0.0
    private var dull = Biquad(), thin = Biquad()
    init(seconds: Double, pan: Double, sway: Double, depth: Double, rate: Double) {
        self.seconds = seconds; self.sway = sway; self.depth = depth
        let angle = (pan + 1) * .pi / 4
        left = cos(angle); right = sin(angle)
        line = [Double](repeating: 0, count: Int(rate * 1.2))
        back = seconds * rate
        dull.lowpass(2400, q: 0.501, rate: rate); thin.highpass(170, q: 0.708, rate: rate)
    }
    mutating func prepare(_ now: Double, sway amount: Double, rate: Double) {
        back = (seconds + depth * amount * sin(2 * .pi * sway * now)) * rate
    }
    mutating func read() -> Double {
        var at = Double(head) - back
        if at < 0 { at += Double(line.count) }
        let whole = Int(at), part = at - Double(whole)
        let raw = line[whole % line.count] * (1 - part) + line[(whole + 1) % line.count] * part
        return thin.run(dull.run(raw))
    }
    mutating func write(_ value: Double) {
        line[head] = value
        head = (head + 1) % line.count
    }
}

/// The room: a long, dark tail made of eight loops of different lengths that feed one another.
private struct Room {
    private static let lengths = [1423.0, 1667, 1931, 2203, 2503, 2777, 3089, 3371]
    private var lines: [[Double]], heads = [Int](repeating: 0, count: 8), keep = [Double](repeating: 0, count: 8), soft = [Double](repeating: 0, count: 8)
    private var spread = [Smear](), tone = (0.0, 0.0)
    private let damp: Double, dark: Double
    private var scale = 1.0

    init(rate: Double) {
        let stretch = rate / 44100
        lines = Self.lengths.map { [Double](repeating: 0, count: Int($0 * stretch)) }
        keep = lines.map { pow(10, -3 * Double($0.count) / (rate * 8)) }
        damp = 1 - exp(-2 * .pi * 4200 / rate); dark = 1 - exp(-2 * .pi * 2500 / rate)
        spread = [142, 379, 107, 277].map { Smear(Int(Double($0) * stretch)) }
        // Sized so a held chord comes back from the room about as loud as it does in the setup the owner approved: measured where
        // the chord sits, below 600 Hz, because the room keeps low sound far longer than high.
        var probe = self, came = Biquad(), went = Biquad(), back = 0.0, sent = 0.0
        came.lowpass(600, q: 0.708, rate: rate); went.lowpass(600, q: 0.708, rate: rate)
        for index in 0..<Int(rate * 10) {
            let click = index == 0 ? 1.0 : 0
            let heard = came.run(probe.run(click, click).0), plain = went.run(click)
            back += heard * heard; sent += plain * plain
        }
        scale = (2.14 * sent / max(back, 1e-12)).squareRoot()
    }

    mutating func run(_ left: Double, _ right: Double) -> (Double, Double) {
        let inL = spread[1].run(spread[0].run(left)), inR = spread[3].run(spread[2].run(right))
        var sum = 0.0, outL = 0.0, outR = 0.0
        for index in 0..<8 {
            let old = lines[index][heads[index]]
            soft[index] += (old - soft[index]) * damp
            if index.isMultiple(of: 2) { outL += old } else { outR += old }
            sum += soft[index] * keep[index]
        }
        sum *= 0.25
        for index in 0..<8 {
            lines[index][heads[index]] = (index.isMultiple(of: 2) ? inL : inR) + soft[index] * keep[index] - sum
            heads[index] = (heads[index] + 1) % lines[index].count
        }
        tone.0 += (outL - tone.0) * dark; tone.1 += (outR - tone.1) * dark
        return (tone.0 * scale, tone.1 * scale)
    }

    /// Smears a click into a soft cloud before it enters the loops, so bells do not ring like metal.
    private struct Smear {
        private var line: [Double], head = 0
        init(_ length: Int) { line = [Double](repeating: 0, count: max(1, length)) }
        mutating func run(_ x: Double) -> Double {
            let old = line[head], fed = x + old * 0.6
            line[head] = fed
            head = (head + 1) % line.count
            return old - fed * 0.6
        }
    }
}

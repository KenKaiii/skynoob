import Foundation
import ImageIO
import Synchronization
import Testing
@testable import Agent

@Suite struct RacePictureTests {
    @Test func aRoughenedRaceScreenWeighsWhatARealOneDoesAndKeepsItsControls() throws {
        let plain = try Race.picture(.library, title: ""), real = try Race.picture(.library, title: "", grain: 9)
        // A real 1176-wide screenshot measured 132 KB; flat greys are a quarter of that and hide what sending costs.
        #expect(plain.jpeg.count < 50_000 && (110_000...155_000).contains(real.jpeg.count))
        #expect(try Race.picture(.library, title: "", grain: 9, quality: 0.5).jpeg.count < real.jpeg.count * 2 / 3)
        #expect(real.controls.first?.items.map(\.name) == plain.controls.first?.items.map(\.name) && real.width == plain.width)
        // The lighter picture is what the app sends since it was raced and checked for small text; the older weight is one switch away.
        #expect(Tuning().quality == 0.5 && Tuning("quality=0.7").quality == 0.7 && Tuning("quality=0").quality == 0.2 && Tuning.before.quality == 0.7)
    }

    /// A smaller picture in the race is the same screen with fewer pixels, as `side` makes it in the app: positions still land on the same controls.
    @Test func aSmallerRacePictureIsTheSameScreenAndItsPositionsStillLand() throws {
        let whole = try Race.picture(.library, title: "", grain: 9), small = try Race.picture(.library, title: "", grain: 9, side: 588)
        #expect(whole.width == 1176 && small.width == 588 && small.height == 368 && small.bounds == whole.bounds)
        #expect(small.jpeg.count < whole.jpeg.count / 2)
        let control = try #require(whole.controls.first?.items.first), place = try #require(control.bounds)
        let x = (control.point.x - small.bounds.minX) * Double(small.width) / small.bounds.width
        let y = (control.point.y - small.bounds.minY) * Double(small.height) / small.bounds.height
        #expect(place.contains(small.point(x, y)))
    }

    /// A list that missed a control, for asking what the decision model does without it: that control goes and the rest stay.
    @Test func aControlCanBeLeftOffTheListWithoutChangingThePicture() throws {
        let shot = try Race.picture(.library, title: ""), all = shot.listed()
        let control = try #require(shot.controls.first?.items.first), place = try #require(control.bounds)
        let without = shot.unlisted(place)
        #expect(all > 1 && shot.listed(in: place) == 1 && without.listed(in: place) == 0 && without.listed() == all - 1)
        #expect(without.jpeg == shot.jpeg && without.listBytes < shot.listBytes)
    }
}

/// The writer's lighter picture: what is made, what is sent, and that the JPEG goes whenever it cannot be.
@Suite struct LightPictureTests {
    private let turn = Turn(request: "press play", earlier: [], done: [], app: "")
    private func sent(_ data: Data) throws -> String {
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let parts = try #require((body["input"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        return try #require(parts.compactMap { $0["image_url"] as? String }.first)
    }

    @Test func theLighterPictureIsTheSameScreenInFewerBytesAndOnlyTheWriterIsSentIt() async throws {
        let shot = try Race.picture(.library, title: "", grain: 9, quality: 0.5, webp: true), light = try #require(await shot.light?.value)
        let source = try #require(CGImageSourceCreateWithData(light as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(CGImageSourceGetType(source) as String? == "org.webmproject.webp" && image.width == shot.width && image.height == shot.height)
        #expect(light.count < shot.jpeg.count * 4 / 5)
        // The colours arrive in the right order: a blue picture comes back blue.
        func shades(_ image: CGImage) -> [Double] {
            var pixel = [UInt8](repeating: 0, count: 4)
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            pixel.withUnsafeMutableBytes { raw in
                CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return pixel.prefix(3).map(Double.init)
        }
        let blue = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        blue.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.9, alpha: 1)); blue.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let drawn = try #require(blue.makeImage()), file = try #require(LightPicture.webp(drawn, quality: 0.5))
        let read = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        let shade = shades(try #require(CGImageSourceCreateImageAtIndex(read, 0, nil)))
        let real = shades(drawn)
        #expect(zip(shade, real).allSatisfy { abs($0 - $1) < 12 } && real[2] > real[1] + 60 && real[1] > real[0] + 30, "\(shade) for \(real)")

        #expect(try sent(GPTBrain.payload(turn, shot: shot, webp: light, tuning: Tuning(), instructions: "")) == "data:image/webp;base64," + light.base64EncodedString())
        #expect(try sent(GPTBrain.payload(turn, shot: shot, tuning: Tuning(), instructions: "")) == "data:image/jpeg;base64," + shot.jpeg.base64EncodedString())
        let decision = Mutex("")
        let picker = DecisionBrain(.clefFlash, send: { body in
            decision.withLock { $0 = String(decoding: body, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/") }
            return Data(#"{"answers":{"action":{"choice":"think","confidence":1}}}"#.utf8)
        }, fallback: nil, appNames: [])
        _ = try await picker.quick(turn, shot: shot)
        #expect(decision.withLock { $0.contains("data:image/jpeg;base64,") && !$0.contains("image/webp") })
        #expect(Tuning().webp && !Tuning("webp=0").webp && !Tuning.before.webp)
    }

    private func light(_ data: Data?) -> Task<Data?, Never> { Task { data } }

    @Test func aRefusedLighterPictureIsAskedAgainAsJPEGAndNotTriedAgain() async throws {
        let picture = LightPicture(), asked = Mutex([Data?]()), got = Mutex([Move]())
        let refusal = GPTBrain.refusal(Fault(#"{"error":{"code":"invalid_value","message":"Unsupported image format."}}"#), status: 400)
        for _ in 0..<2 {
            try await picture.ask(light(Data([7])), each: { step in got.withLock { $0.append(step.move) } }, send: { webp, each in
                asked.withLock { $0.append(webp) }
                if webp != nil { throw refusal }
                await each(Step(.key("tab")))
            })
        }
        #expect(asked.withLock { $0 } == [Data([7]), nil, nil] && got.withLock { $0 } == [.key("tab"), .key("tab")])
        // One that could not be made is simply sent as JPEG, and the next one is tried.
        let other = LightPicture(), sent = Mutex([Data?]())
        for made in [nil, Data([8])] { try await other.ask(light(made), each: { _ in }, send: { webp, _ in sent.withLock { $0.append(webp) } }) }
        #expect(sent.withLock { $0 } == [nil, Data([8])])
    }

    /// An account without the faster speed still gets its answer, and is not asked for that speed twice.
    @Test func aRefusedSpeedIsAskedAgainAtTheStandardOne() async throws {
        let pace = FastTier(), asked = Mutex([String]())
        for _ in 0..<2 {
            try await pace.ask("priority") { tier in
                asked.withLock { $0.append(tier) }
                if !tier.isEmpty { throw FastTier.Refused() }
            }
        }
        #expect(asked.withLock { $0 } == ["priority", "", ""])
        #expect(Fault(#"{"detail":"Unsupported service_tier: priority"}"#).tier && Fault(#"{"error":{"message":"Invalid value.","param":"service_tier"}}"#).tier)
        #expect(!Fault(#"{"detail":"Unsupported image format."}"#).tier)
        // Any other failure is passed on, and the faster speed is still asked for next time.
        let other = FastTier(), sent = Mutex([String]())
        for _ in 0..<2 {
            await #expect(throws: Agent.Issue.self) {
                try await other.ask("priority") { tier in sent.withLock { $0.append(tier) }; throw GPTBrain.refusal(Fault(), status: 400) }
            }
        }
        #expect(sent.withLock { $0 } == ["priority", "priority"])
    }

    /// Only a request that was itself turned down is asked again: not a limit, an expired login or a passing fault, and never once a command has come through.
    @Test func nothingElseIsAskedTwice() async throws {
        let turnedDown = GPTBrain.refusal(Fault(), status: 400)
        let others: [any Error] = [GPTBrain.refusal(Fault(), status: 429), GPTBrain.refusal(Fault(), status: 403), GPTBrain.refusal(Fault(), status: 503),
                                   GPTBrain.cutOff(transient: true), CancellationError()]
        for (error, speaks) in others.map({ ($0, false) }) + [(turnedDown, true)] {
            let asked = Mutex(0), picture = LightPicture()
            await #expect(throws: (any Error).self) {
                try await picture.ask(light(Data([7])), each: { _ in }, send: { _, each in
                    asked.withLock { $0 += 1 }
                    if speaks { await each(Step(.key("tab"))) }
                    throw error
                })
            }
            #expect(asked.withLock { $0 } == 1)
        }
        // A JPEG turned down as well means the picture was not the trouble, so the lighter one is still tried next time.
        let picture = LightPicture(), asked = Mutex([Data?]())
        for _ in 0..<2 {
            await #expect(throws: Agent.Issue.self) {
                try await picture.ask(light(Data([7])), each: { _ in }, send: { webp, _ in asked.withLock { $0.append(webp) }; throw turnedDown })
            }
        }
        #expect(asked.withLock { $0 } == [Data([7]), nil, Data([7]), nil])
    }
}

@Suite struct RaceLedgerTests {
    @Test func callsInFlightTogetherAreEachHeldAndSettledOldestFirstNeverMoreThanEight() throws {
        var allowance = Race.Allowance()
        for event in ["hold 200", "hold 200", "paid 0.00015", "unknown"] { try allowance.apply(event) }
        #expect(allowance.decisions == 2 && allowance.reserved == 400 && allowance.pending == 0 && allowance.unknown == 200)
        #expect(abs(allowance.charged - 0.00015) < 1e-9)
        for _ in 0..<8 { try allowance.apply("hold 200") }
        #expect(throws: Race.Stop.budget) { try allowance.apply("hold 200") }
        // Nothing is paid or written off that was not held, and no charge may exceed what was held for it.
        var empty = Race.Allowance()
        #expect(throws: Race.Stop.charge) { try empty.apply("paid 0.0001") }
        #expect(throws: Race.Stop.charge) { try empty.apply("unknown") }
        try empty.apply("hold 200")
        #expect(throws: Race.Stop.charge) { try empty.apply("paid 0.0003") }
    }
}

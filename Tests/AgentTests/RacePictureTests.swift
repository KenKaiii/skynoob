import Foundation
import Testing
@testable import Agent

@Suite struct RacePictureTests {
    @Test func aRoughenedRaceScreenWeighsWhatARealOneDoesAndKeepsItsControls() throws {
        let plain = try Race.picture(.library, title: ""), real = try Race.picture(.library, title: "", grain: 9)
        // A real 1176-wide screenshot measured 132 KB; flat greys are a quarter of that and hide what sending costs.
        #expect(plain.jpeg.count < 50_000 && (110_000...155_000).contains(real.jpeg.count))
        #expect(try Race.picture(.library, title: "", grain: 9, quality: 0.5).jpeg.count < real.jpeg.count * 2 / 3)
        #expect(real.controls.first?.items.map(\.name) == plain.controls.first?.items.map(\.name) && real.width == plain.width)
        #expect(Tuning().quality == 0.7 && Tuning("quality=0.5").quality == 0.5 && Tuning("quality=0").quality == 0.2)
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

@Suite struct RaceLedgerTests {
    @Test func callsInFlightTogetherAreEachHeldAndSettledOldestFirstNeverMoreThanFour() throws {
        var allowance = Race.Allowance()
        for event in ["hold 200", "hold 200", "paid 0.00015", "unknown"] { try allowance.apply(event) }
        #expect(allowance.decisions == 2 && allowance.reserved == 400 && allowance.pending == 0 && allowance.unknown == 200)
        #expect(abs(allowance.charged - 0.00015) < 1e-9)
        for _ in 0..<4 { try allowance.apply("hold 200") }
        #expect(throws: Race.Stop.budget) { try allowance.apply("hold 200") }
        // Nothing is paid or written off that was not held, and no charge may exceed what was held for it.
        var empty = Race.Allowance()
        #expect(throws: Race.Stop.charge) { try empty.apply("paid 0.0001") }
        #expect(throws: Race.Stop.charge) { try empty.apply("unknown") }
        try empty.apply("hold 200")
        #expect(throws: Race.Stop.charge) { try empty.apply("paid 0.0003") }
    }
}

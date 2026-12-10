import Foundation
import Testing

@testable import Verus

private let midnight = Date(timeIntervalSince1970: 1_796_860_800)

private func reading(steps: Int, active: Double = 420, distance: Double? = 5_000) -> DailyActivity {
    DailyActivity(
        day: midnight,
        steps: steps,
        activeKilocalories: active,
        restingKilocalories: 1_700,
        distanceMeters: distance,
        exerciseMinutes: 34,
        flightsClimbed: 6
    )
}

@Suite("Live steps")
struct LiveStepsTests {

    @Test("the phone's live count wins while it is ahead of Health")
    func liveIsAhead() throws {
        // The ordinary case: Health filed 6,000 a few minutes ago and you
        // have kept walking.
        let merged = try #require(
            LiveSteps.merge(reading: reading(steps: 6_000), livePhoneSteps: 6_480)
        )
        #expect(merged.steps == 6_480)
    }

    @Test("the watch's steps are never lost to a phone left on a desk")
    func healthIsAhead() throws {
        // Health is merged across sources, so it can hold steps the phone
        // never saw. Taking the live figure here would delete a walk.
        let merged = try #require(
            LiveSteps.merge(reading: reading(steps: 9_200), livePhoneSteps: 1_100)
        )
        #expect(merged.steps == 9_200)
    }

    @Test("everything other than the step count is kept")
    func onlyStepsChange() throws {
        let before = reading(steps: 6_000)
        let after = try #require(LiveSteps.merge(reading: before, livePhoneSteps: 7_000))
        #expect(after.activeKilocalories == before.activeKilocalories)
        #expect(after.restingKilocalories == before.restingKilocalories)
        #expect(after.distanceMeters == before.distanceMeters)
        #expect(after.exerciseMinutes == before.exerciseMinutes)
        #expect(after.flightsClimbed == before.flightsClimbed)
        #expect(after.day == before.day)
    }

    @Test("no live count leaves the day exactly as Health reported it")
    func noLiveCount() throws {
        let before = reading(steps: 6_000)
        #expect(LiveSteps.merge(reading: before, livePhoneSteps: nil) == before)
    }

    @Test("a live count alone does not conjure a day")
    func noHealthReading() {
        // 3,000 steps and nothing else known. Drawing a day here would mean
        // reporting zero active energy, zero distance and no flights — four
        // claims to carry one measurement.
        #expect(LiveSteps.merge(reading: nil, livePhoneSteps: 3_000) == nil)
        #expect(LiveSteps.merge(reading: nil, livePhoneSteps: nil) == nil)
    }

    @Test("an equal count changes nothing, not even the object")
    func equalCounts() throws {
        let before = reading(steps: 7_777)
        #expect(LiveSteps.merge(reading: before, livePhoneSteps: 7_777) == before)
    }
}

import Foundation
import Testing

@testable import Verus

/// The rollups behind the chart are held onto until the data moves. A cache
/// is only worth having if it is never stale, so these are about freshness,
/// not speed.
@MainActor
@Suite("Holding onto the rollups")
struct PeriodCacheTests {

    private func store() async -> ActivityStore {
        let store = ActivityStore(health: nil, usesSampleData: true, pedometer: nil)
        await store.loadRecent(weeks: 8)
        return store
    }

    @Test("asking twice with nothing changed gives the same answer")
    func stableWhileNothingMoves() async {
        let store = await store()
        let first = store.periods(.week)
        let second = store.periods(.week)

        #expect(!first.isEmpty)
        #expect(first.map(\.start) == second.map(\.start))
        #expect(first.map(\.totalSteps) == second.map(\.totalSteps))
    }

    /// The goal decides every band and every "days above goal", so a cache
    /// that outlived a goal change would colour the chart to the old one.
    @Test("moving the goal is not served from the cache")
    func goalChangeInvalidates() async {
        let store = await store()
        store.dailyStepGoal = 1_000_000
        let unreachable = store.periods(.week).map(\.daysAtGoal)

        store.dailyStepGoal = 1
        let alwaysMet = store.periods(.week).map(\.daysAtGoal)

        #expect(unreachable.allSatisfy { $0 == 0 })
        #expect(alwaysMet.contains { $0 > 0 })
    }

    /// Reading more history has to show up. This is the failure that would
    /// look like the app ignoring your Health data.
    @Test("newly read days are not served from the cache")
    func loadingMoreInvalidates() async {
        let store = await store()
        let short = store.periods(.week).count

        await store.load(for: .year)
        let long = store.periods(.week).count

        #expect(long > short)
    }

    /// Each length is held separately; one must not answer for another.
    @Test("the lengths do not answer for each other")
    func unitsAreKeptApart() async {
        let store = await store()
        let weeks = store.periods(.week)
        let months = store.periods(.month)

        #expect(weeks.allSatisfy { $0.unit == .week })
        #expect(months.allSatisfy { $0.unit == .month })
        #expect(weeks.count != months.count)
    }

    @Test("the version moves when the data does, and only then")
    func versionTracksTheData() async {
        let store = await store()
        let settled = store.dataVersion

        _ = store.periods(.week)
        _ = store.periods(.month)
        #expect(store.dataVersion == settled, "reading must not count as changing")

        store.dailyStepGoal = 12_345
        #expect(store.dataVersion > settled)
    }
}

import Foundation
import Testing

@testable import Verus

/// The activity chart decides which bar to light up by comparing dates
/// with `==` rather than asking the calendar whether two dates fall on the
/// same day. It can only do that because the period it is looking for is
/// itself one of the bars it is drawing — same value, not merely the same
/// day. These pin that down: break it and the chart quietly stops
/// highlighting anything, which is not the sort of thing a type checker
/// notices.
@MainActor
@Suite("Comparing bars by value")
struct ChartSelectionTests {

    private func loadedStore() async -> ActivityStore {
        let store = ActivityStore(health: nil, usesSampleData: true, pedometer: nil)
        await store.loadHistory()
        return store
    }

    @Test("the period we are standing in is one of the bars")
    func currentIsOneOfTheBars() async {
        let store = await loadedStore()
        for unit in PeriodUnit.allCases {
            let bars = store.periods(unit)
            let current = store.currentPeriod(unit)
            #expect(current != nil, "no current period for \(unit.label)")
            guard let current else { continue }
            #expect(
                bars.contains { $0.start == current.start },
                "the current \(unit.label) is not equal to any bar"
            )
        }
    }

    @Test("asking twice gives bars that compare equal")
    func barsAreStableAcrossCalls() async {
        let store = await loadedStore()
        for unit in PeriodUnit.allCases {
            let first = store.periods(unit)
            let second = store.periods(unit)
            #expect(first.count == second.count)
            #expect(zip(first, second).allSatisfy { $0.start == $1.start })
        }
    }

    /// A tap stores the bar's own `start`, and the next render looks that
    /// value back up. If the lookup stopped finding it, the chart would
    /// fall back to the latest bar and the tap would appear to do nothing.
    @Test("a bar's start finds that same bar again")
    func aStartFindsItsBar() async {
        let store = await loadedStore()
        let bars = store.periods(.week)
        #expect(bars.count > 2)
        for bar in [bars[0], bars[bars.count / 2], bars[bars.count - 1]] {
            let found = bars.first { $0.start == bar.start }
            #expect(found?.id == bar.id)
        }
    }
}

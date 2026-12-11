import Foundation
import Testing

@testable import Verus

@MainActor
@Suite("A period's days")
struct WeekDaysTests {

    private func store() async -> ActivityStore {
        let store = ActivityStore(health: nil, usesSampleData: true, pedometer: nil)
        await store.loadRecent(weeks: 4)
        return store
    }

    @Test("a week lists its days, and never one that has not happened")
    func noFutureDays() async throws {
        let store = await store()
        let week = try #require(store.periods(.week).last)
        let days = store.days(in: week)

        #expect(!days.isEmpty)
        #expect(days.count <= 7)

        let today = store.calendar.startOfDay(for: .now)
        #expect(days.allSatisfy { $0.date <= today })
        // In order, and all inside the week they belong to.
        #expect(days.map(\.date) == days.map(\.date).sorted())
        #expect(days.allSatisfy { $0.date >= week.start })
    }

    @Test("a finished week lists all seven")
    func finishedWeekIsWhole() async throws {
        let store = await store()
        let finished = try #require(
            store.periods(.week).first { $0.isFinished(calendar: store.calendar) }
        )
        #expect(store.days(in: finished).count == 7)
    }

    @Test("a day with no reading is listed with nothing, not dropped")
    func gapsAreKept() async throws {
        // The sample source skips the odd day on purpose. Those days have to
        // appear in the list — a week that silently omits them would read as
        // a shorter week rather than as a week with a gap.
        let store = await store()
        let weeks = store.periods(.week).filter { $0.isFinished(calendar: store.calendar) }
        let withGap = weeks.first { $0.daysWithData < 7 }
        if let withGap {
            let days = store.days(in: withGap)
            #expect(days.count == 7)
            #expect(days.contains { $0.reading == nil })
        }
    }
}

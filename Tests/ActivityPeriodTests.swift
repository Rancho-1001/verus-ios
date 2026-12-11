import Foundation
import Testing

@testable import Verus

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    c.firstWeekday = 2
    return c
}()

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    cal.startOfDay(
        for: DateComponents(calendar: cal, timeZone: cal.timeZone,
                            year: year, month: month, day: day).date!
    )
}

private func activity(
    _ steps: Int, _ date: Date, distance: Double? = nil, flights: Int? = nil
) -> (Date, DailyActivity) {
    (date, DailyActivity(
        day: date, steps: steps,
        activeKilocalories: Double(steps) * 0.04, restingKilocalories: 1_700,
        distanceMeters: distance, flightsClimbed: flights
    ))
}

private let goal = 10_000

@Suite("Periods")
struct ActivityPeriodTests {

    @Test("days group into the month they fall in")
    func months() throws {
        let days = Dictionary(uniqueKeysWithValues: [
            activity(12_000, day(2026, 1, 5)),
            activity(8_000, day(2026, 1, 20)),
            activity(14_000, day(2026, 3, 2)),
        ])
        let periods = ActivityRollup.periods(from: days, goal: goal, unit: .month, calendar: cal)

        // February is absent, not a bar of zero — the phone was off, and a
        // zero would claim a month of standing still.
        #expect(periods.count == 2)
        let january = try #require(periods.first)
        #expect(january.totalSteps == 20_000)
        #expect(january.averageSteps == 10_000)
        #expect(january.daysWithData == 2)
        #expect(january.daysAtGoal == 1)
    }

    @Test("the same days roll into one year")
    func years() throws {
        let days = Dictionary(uniqueKeysWithValues: [
            activity(12_000, day(2026, 1, 5)),
            activity(8_000, day(2026, 7, 20)),
            activity(10_000, day(2027, 2, 2)),
        ])
        let periods = ActivityRollup.periods(from: days, goal: goal, unit: .year, calendar: cal)
        #expect(periods.count == 2)
        #expect(periods[0].totalSteps == 20_000)
        #expect(periods[0].daysWithData == 2)
        #expect(periods[1].totalSteps == 10_000)
    }

    @Test("averages are over days that reported, never over the length")
    func averageOverReportedDays() throws {
        // Three days at 15,000 in a 31-day month. The month averaged 15,000
        // a day on the days it knows about; 1,451 would be a claim about
        // twenty-eight days nobody measured.
        let days = Dictionary(uniqueKeysWithValues: (1...3).map {
            activity(15_000, day(2026, 5, $0))
        })
        let month = try #require(
            ActivityRollup.periods(from: days, goal: goal, unit: .month, calendar: cal).first
        )
        #expect(month.averageSteps == 15_000)
        #expect(month.daysWithData == 3)
    }

    @Test("distance and floors add up, and stay absent when nothing reported")
    func distanceAndFloors() throws {
        let withExtras = Dictionary(uniqueKeysWithValues: [
            activity(12_000, day(2026, 1, 5), distance: 8_000, flights: 10),
            activity(9_000, day(2026, 1, 6), distance: 6_000, flights: 4),
        ])
        let month = try #require(
            ActivityRollup.periods(from: withExtras, goal: goal, unit: .month, calendar: cal).first
        )
        let miles = try #require(month.miles)
        #expect(abs(miles - 14_000 / DailyActivity.metersPerMile) < 0.001)
        #expect(month.floors == 14)

        // A month Health reported no flights for says nothing rather than
        // zero, which would be a confident claim about stairs not climbed.
        let bare = Dictionary(uniqueKeysWithValues: [activity(9_000, day(2026, 2, 3))])
        let bareMonth = try #require(
            ActivityRollup.periods(from: bare, goal: goal, unit: .month, calendar: cal).first
        )
        #expect(bareMonth.floors == nil)
        #expect(bareMonth.miles == nil)
    }

    @Test("a period knows when it is over")
    func finished() {
        let january = try! #require(
            ActivityRollup.periods(
                from: Dictionary(uniqueKeysWithValues: [activity(9_000, day(2026, 1, 5))]),
                goal: goal, unit: .month, calendar: cal
            ).first
        )
        #expect(january.isFinished(asOf: day(2026, 3, 1), calendar: cal))
        #expect(!january.isFinished(asOf: day(2026, 1, 20), calendar: cal))
    }

    @Test("periods come back oldest first")
    func sorted() {
        let days = Dictionary(uniqueKeysWithValues: [
            activity(9_000, day(2026, 11, 5)),
            activity(9_000, day(2026, 2, 5)),
            activity(9_000, day(2026, 7, 5)),
        ])
        let periods = ActivityRollup.periods(from: days, goal: goal, unit: .month, calendar: cal)
        #expect(periods.map(\.start) == periods.map(\.start).sorted())
    }

    @Test("nothing in, nothing out")
    func empty() {
        for unit in PeriodUnit.allCases {
            #expect(ActivityRollup.periods(from: [:], goal: goal, unit: unit, calendar: cal).isEmpty)
        }
    }
}

import Foundation
import Testing

@testable import Verus

/// Which bar a tap lands on.
///
/// Taken from a real trace: tapping the bar for the week of 12 October
/// selected the week of the 19th, because the chart was looking for the
/// nearest period *start* rather than the period the tap fell inside.
/// Every tap past a bar's halfway point went to the neighbour.
@Suite("Finding the bar under a tap")
struct TapResolutionTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Detroit")!
        c.firstWeekday = 2  // Monday
        return c
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: 2026, month: month, day: day, hour: hour
        ))!
    }

    /// Weeks beginning Monday 5, 12, 19 and 26 October. Only `unit` and
    /// `start` matter here; the rest is filler.
    private var weeks: [ActivityPeriod] {
        [5, 12, 19, 26].map { day in
            ActivityPeriod(
                unit: .week,
                start: date(10, day, 0),
                totalSteps: 70_000,
                daysWithData: 7,
                daysAtGoal: 3,
                activeKilocalories: 2_000,
                distanceMeters: 50_000,
                flightsClimbed: 20,
                hasFlights: true
            )
        }
    }

    @Test("every day of a week finds that week")
    func everyDayFindsItsWeek() {
        for day in 12...18 {
            let hit = weeks.period(containing: date(10, day), calendar: calendar)
            #expect(
                hit?.start == date(10, 12, 0),
                "tapping 12 October + \(day - 12) days landed on \(hit.map { "\($0.start)" } ?? "nothing")"
            )
        }
    }

    /// The exact tap from the trace.
    @Test("the late end of a bar is still that bar")
    func theLateEndOfABarIsStillThatBar() {
        let hit = weeks.period(containing: date(10, 17, 22), calendar: calendar)
        #expect(hit?.start == date(10, 12, 0))
    }

    @Test("the first moment of a week belongs to it, not the week before")
    func theBoundaryBelongsForward() {
        let hit = weeks.period(containing: date(10, 19, 0), calendar: calendar)
        #expect(hit?.start == date(10, 19, 0))
    }

    @Test("the last moment before a week belongs to the week before")
    func theBoundaryDoesNotLeakBack() {
        let justBefore = date(10, 19, 0).addingTimeInterval(-1)
        let hit = weeks.period(containing: justBefore, calendar: calendar)
        #expect(hit?.start == date(10, 12, 0))
    }

    @Test("a tap past either end finds the nearest bar")
    func pastTheEnds() {
        #expect(
            weeks.period(containing: date(9, 1), calendar: calendar)?.start
                == date(10, 5, 0)
        )
        #expect(
            weeks.period(containing: date(12, 1), calendar: calendar)?.start
                == date(10, 26, 0)
        )
    }

    /// A week with no readings leaves a gap in the bars. A tap in that
    /// blank has no bar under it, so the nearest one is the answer.
    @Test("a tap in a gap falls to the nearest bar")
    func aTapInAGap() {
        let withHole = [weeks[0], weeks[2], weeks[3]]
        let hit = withHole.period(containing: date(10, 13), calendar: calendar)
        #expect(hit?.start == date(10, 12, 0) || hit?.start == date(10, 19, 0))
        #expect(hit != nil)
    }

    @Test("nothing to find in an empty chart")
    func emptyChart() {
        let none: [ActivityPeriod] = []
        #expect(none.period(containing: date(10, 13), calendar: calendar) == nil)
    }
}

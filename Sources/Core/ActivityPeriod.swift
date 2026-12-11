import Foundation

/// Week, month or year — the three lengths the Activity screen reads in.
enum PeriodUnit: String, CaseIterable, Identifiable, Sendable {
    case week, month, year

    var id: String { rawValue }

    var label: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// How far back the chart looks. Twelve of each: a quarter of weeks, a
    /// year of months, a decade of years — long enough to show a shape,
    /// short enough that a bar stays wide enough to hit with a thumb.
    var chartLength: Int { 12 }
}

/// A stretch of days, summarised.
///
/// `ActivityWeek` came first and still serves the weekly average and the
/// streak rules. This is the same idea with the length made a parameter, so
/// one chart and one detail sheet can speak in weeks, months or years
/// instead of three of each.
///
/// Everything is counted over **days that reported**. A month with eleven
/// days of data is not a month of mostly sitting still, and `daysWithData`
/// travels with every figure so a screen can say what it is describing.
struct ActivityPeriod: Identifiable, Hashable, Sendable {
    let unit: PeriodUnit
    /// Midnight on the first day of the period.
    let start: Date
    let totalSteps: Int
    let daysWithData: Int
    let daysAtGoal: Int
    let activeKilocalories: Double
    /// Zero when nothing in the period reported a distance — which is a
    /// different claim from no distance covered, so the UI checks `> 0`
    /// rather than printing it.
    let distanceMeters: Double
    let flightsClimbed: Int
    let hasFlights: Bool

    var id: Date { start }

    var averageSteps: Int {
        daysWithData > 0 ? totalSteps / daysWithData : 0
    }

    var miles: Double? {
        distanceMeters > 0 ? distanceMeters / DailyActivity.metersPerMile : nil
    }

    var floors: Int? { hasFlights ? flightsClimbed : nil }

    func end(calendar: Calendar) -> Date {
        calendar.date(byAdding: unit.component, value: 1, to: start) ?? start
    }

    /// Whether the period is over. A period still running is drawn
    /// differently and not compared against finished ones — three days into
    /// a week, "down 40%" is arithmetic rather than information.
    func isFinished(asOf now: Date = .now, calendar: Calendar) -> Bool {
        end(calendar: calendar) <= now
    }
}

extension ActivityRollup {

    /// Groups days into periods of one length, oldest first.
    ///
    /// Periods with nothing in them are absent rather than reported as
    /// zeroes — a chart with a bar of zero for a month the phone was off
    /// claims something that did not happen.
    static func periods(
        from byDay: [Date: DailyActivity],
        goal: Int,
        unit: PeriodUnit,
        calendar: Calendar
    ) -> [ActivityPeriod] {
        guard !byDay.isEmpty else { return [] }

        let grouped = Dictionary(grouping: byDay.values) { activity in
            calendar.dateInterval(of: unit.component, for: activity.day)?.start
                ?? calendar.startOfDay(for: activity.day)
        }

        return grouped
            .map { start, days in
                let flights = days.compactMap(\.flightsClimbed)
                return ActivityPeriod(
                    unit: unit,
                    start: start,
                    totalSteps: days.reduce(0) { $0 + $1.steps },
                    daysWithData: days.count,
                    daysAtGoal: days.count { $0.steps >= goal },
                    activeKilocalories: days.reduce(0) { $0 + $1.activeKilocalories },
                    distanceMeters: days.compactMap(\.distanceMeters).reduce(0, +),
                    flightsClimbed: flights.reduce(0, +),
                    hasFlights: !flights.isEmpty
                )
            }
            .sorted { $0.start < $1.start }
    }
}

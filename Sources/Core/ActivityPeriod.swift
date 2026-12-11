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

    /// How many bars are on screen at once. The chart holds every period
    /// recorded and scrolls; this is only the width of the window.
    ///
    /// Eight, because a bar has to be wide enough to hit with a thumb.
    ///
    /// It was twelve, which put about twenty points of bar on screen —
    /// under half the forty-four Apple asks for a touch target, and it
    /// showed: bars had to be aimed at rather than tapped. Eight weeks is
    /// two months and eight months two thirds of a year, which is still
    /// plenty of context, and the chart scrolls for the rest.
    var visibleBars: Int {
        switch self {
        case .week, .month: 8
        case .year: 6
        }
    }

    /// The width of that window in seconds, which is what Swift Charts
    /// wants for a date axis. Approximate on purpose — it decides how much
    /// is on screen, not what anything means.
    var visibleDomain: TimeInterval {
        switch self {
        case .week: Double(visibleBars) * 7 * 86_400
        case .month: Double(visibleBars) * 30.5 * 86_400
        case .year: Double(visibleBars) * 365.25 * 86_400
        }
    }
}

/// Finding the period a moment belongs to.
extension BidirectionalCollection where Element == ActivityPeriod {
    /// The period a given moment falls inside.
    ///
    /// The chart used to answer this with the period whose *start* was
    /// nearest the tap, which is a different question and the wrong one. A
    /// bar covers its whole period, so any tap past a bar's halfway point
    /// is nearer to the *next* bar's start than to its own: tapping
    /// Thursday in the week beginning Monday the 12th selected the week
    /// beginning the 19th. Roughly half of all taps landed on the
    /// neighbour, which read as the chart ignoring where you touched it.
    ///
    /// The periods are in order, so the one that contains a moment is the
    /// last one that starts at or before it — provided it has not already
    /// ended, which it has when the moment falls in the blank a period
    /// with no readings leaves behind.
    func period(containing date: Date, calendar: Calendar) -> ActivityPeriod? {
        if let candidate = last(where: { $0.start <= date }),
           date < candidate.end(calendar: calendar) {
            return candidate
        }
        // Nothing covers it: a tap in one of those blanks, or past either
        // end of the data. Nearest start is a reasonable answer when there
        // is no bar under the finger at all.
        return self.min {
            abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date))
        }
    }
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

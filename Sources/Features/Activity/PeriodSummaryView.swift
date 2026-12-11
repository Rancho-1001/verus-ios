import SwiftUI

/// The selected week, month or year, summed up in place under the chart.
///
/// Two cards: what the period came to, and the best day in it. It had a
/// third and a fourth — every day listed out (every month, for a year) and
/// every workout — and together they ran to a screen and a half of rows
/// below a chart that had already answered the question. The chart says
/// which periods were good; these say what this one was. A list of all
/// fifty-two rows says neither.
///
/// The cards are tinted by the period's own band rather than always green,
/// because this app already means something specific by green.
struct PeriodSummaryView: View {
    let period: ActivityPeriod
    let activity: ActivityStore

    private var calendar: Calendar { activity.calendar }
    /// Only `averageNote` reads this now, to say how many days the average
    /// is over. The days themselves are no longer listed.
    private var days: [(date: Date, reading: DailyActivity?)] { activity.days(in: period) }

    private var standing: GoalStanding {
        GoalStanding.standing(value: period.averageSteps, goal: activity.dailyStepGoal)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            summaryCard
            if let best = activity.bestDay(in: period) {
                bestDayCard(best)
            }
        }
    }

    // MARK: - Totals and averages

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(range)
                .font(.system(size: 26, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(
                columns: [GridItem(.flexible(), alignment: .leading),
                          GridItem(.flexible(), alignment: .leading)],
                spacing: 18
            ) {
                stat(HomeView.grouped(period.totalSteps), label: "TOTAL STEPS")
                stat(HomeView.grouped(period.averageSteps), label: "AVERAGE STEPS")

                if let miles = period.miles {
                    stat(miles.formatted(.number.precision(.fractionLength(1))),
                         unit: "MI", label: "TOTAL DISTANCE")
                    stat((miles / Double(max(period.daysWithData, 1)))
                            .formatted(.number.precision(.fractionLength(1))),
                         unit: "MI", label: "AVERAGE DISTANCE")
                }

                if let floors = period.floors {
                    stat("\(floors)", label: "TOTAL FLOORS")
                    stat("\(floors / max(period.daysWithData, 1))", label: "AVERAGE FLOORS")
                }

                stat("\(period.daysAtGoal)",
                     unit: period.daysAtGoal == 1 ? "DAY" : "DAYS", label: "ABOVE GOAL")
                stat("\(percentOfGoal)", unit: "%", label: "OF GOAL")
            }

            if let note = averageNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(card)
    }

    /// A figure and what it is. The unit rides small beside the number
    /// rather than inside the label, so the numbers stay scannable down the
    /// column.
    private func stat(_ value: String, unit: String? = nil, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(standing.color)
                }
            }
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Best day

    private func bestDayCard(_ best: (date: Date, reading: DailyActivity)) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(best.date, format: .dateTime.month(.wide).day().year())
                    .font(.system(size: 21, weight: .bold))
                Text("BEST DAY")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(standing.color)
            }

            HStack(alignment: .top, spacing: 12) {
                stat(HomeView.grouped(best.reading.steps), label: "STEPS")
                if let miles = best.reading.miles {
                    stat(miles.formatted(.number.precision(.fractionLength(1))),
                         unit: "MI", label: "DISTANCE")
                }
                if let floors = best.reading.flightsClimbed {
                    stat("\(floors)", label: "FLOORS")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(card)
    }

    // MARK: - Pieces

    /// Tinted by the week's own band. The reference this follows is always
    /// green; here green means something, so a card has to agree with the
    /// bar that opened it.
    private var card: some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(Color.card)
            .overlay {
                RoundedRectangle(cornerRadius: 18).fill(standing.tileTint)
            }
    }

    /// "Nov 30 – Dec 6, 2026" for a week; a month or a year says its own
    /// name, because a range that spans exactly one named thing should use
    /// the name.
    private var range: String {
        switch period.unit {
        case .year:
            return period.start.formatted(.dateTime.year())
        case .month:
            return period.start.formatted(.dateTime.month(.wide).year())
        case .week:
            let last = calendar.date(byAdding: .day, value: 6, to: period.start) ?? period.start
            let from = period.start.formatted(.dateTime.month(.abbreviated).day())
            let to = last.formatted(.dateTime.month(.abbreviated).day().year())
            return "\(from) – \(to)"
        }
    }

    /// The week's average against the goal, which is what "70% of goal"
    /// means — not the share of days that cleared it.
    private var percentOfGoal: Int {
        guard activity.dailyStepGoal > 0 else { return 0 }
        return Int((Double(period.averageSteps) / Double(activity.dailyStepGoal) * 100).rounded())
    }

    /// What the average is over, said only when it is not the obvious thing.
    private var averageNote: String? {
        if !period.isFinished(calendar: calendar) {
            return "This \(period.unit.rawValue) is still running — the averages are over "
                + "the days so far."
        }
        let possible = days.count
        guard period.daysWithData < possible else { return nil }
        let reported = period.daysWithData
        return "Averaged over the \(reported) day\(reported == 1 ? "" : "s") that reported, "
            + "not over \(possible). The phone was elsewhere for the rest."
    }
}

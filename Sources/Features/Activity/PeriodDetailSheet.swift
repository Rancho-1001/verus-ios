import SwiftUI

/// One week, month or year, in full.
///
/// The bar chart answers "is this one better than the last" and nothing
/// else — a bar is one number standing in for seven days, or thirty, or
/// three hundred. This is where those are, because the useful question
/// after seeing a short bar is which parts of it were short, and a chart
/// cannot answer that without becoming a worse chart.
///
/// The layout follows a reference the user brought: totals and averages
/// paired in a grid, the best day given its own card, the range stated in
/// full. One departure from it — the cards are tinted by the week's own
/// band rather than always green, because this app already means something
/// specific by green and a green card above an amber week would be the
/// screen contradicting itself.
struct PeriodDetailSheet: View {
    let period: ActivityPeriod
    let activity: ActivityStore

    @Environment(\.dismiss) private var dismiss

    private var calendar: Calendar { activity.calendar }
    private var days: [(date: Date, reading: DailyActivity?)] { activity.days(in: period) }
    private var workouts: [Workout] { activity.workouts(in: period) }

    private var standing: GoalStanding {
        GoalStanding.standing(value: period.averageSteps, goal: activity.dailyStepGoal)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard
                    if let best = activity.bestDay(in: period) {
                        bestDayCard(best)
                    }
                    breakdown
                    if !workouts.isEmpty {
                        workoutCard
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(period.unit.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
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

    // MARK: - The seven days

    /// A year breaks into months, anything shorter into days. A year of
    /// 365 rows would be a scroll, not a breakdown.
    @ViewBuilder
    private var breakdown: some View {
        if period.unit == .year {
            let months = activity.months(in: period)
            VStack(alignment: .leading, spacing: 10) {
                Text("Month by month").font(.headline)
                VStack(spacing: 0) {
                    ForEach(Array(months.enumerated()), id: \.element.id) { index, month in
                        // The month's average per day, which is what makes
                        // a short February comparable to a long March.
                        row(
                            label: month.start.formatted(.dateTime.month(.wide)),
                            steps: month.averageSteps
                        )
                        if index < months.count - 1 {
                            Divider().padding(.leading, 33)
                        }
                    }
                }
                .background(Color.card, in: .rect(cornerRadius: 16))
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Day by day").font(.headline)
                VStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element.date) { index, day in
                        dayRow(day.date, day.reading)
                        if index < days.count - 1 {
                            Divider().padding(.leading, 33)
                        }
                    }
                }
                .background(Color.card, in: .rect(cornerRadius: 16))
            }
        }
    }

    private func row(label: String, steps: Int?) -> some View {
        let band = GoalStanding.standing(value: steps, goal: activity.dailyStepGoal)
        return HStack(spacing: 10) {
            Circle()
                .fill(band == .unknown ? Color.primary.opacity(0.12) : band.color)
                .frame(width: 9, height: 9)
            Text(label).font(.subheadline)
            Spacer()
            Text(steps.map(HomeView.grouped) ?? "–")
                .font(.subheadline)
                .foregroundStyle(steps == nil ? .tertiary : .secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), " + (steps.map { "\($0) steps a day" } ?? "no reading")
                            + ", \(band.label)")
    }

    private func dayRow(_ date: Date, _ reading: DailyActivity?) -> some View {
        let band = GoalStanding.standing(value: reading?.steps, goal: activity.dailyStepGoal)
        return HStack(spacing: 10) {
            Circle()
                .fill(band == .unknown ? Color.primary.opacity(0.12) : band.color)
                .frame(width: 9, height: 9)
            Text(calendar.isDateInToday(date)
                 ? "Today"
                 : date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                .font(.subheadline)
            Spacer()
            // A day with no reading shows a dash, never a zero — the phone
            // being elsewhere is not the same as standing still.
            Text(reading.map { HomeView.grouped($0.steps) } ?? "–")
                .font(.subheadline)
                .foregroundStyle(reading == nil ? .tertiary : .secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(date.formatted(.dateTime.weekday(.wide).day().month())), "
            + (reading.map { "\($0.steps) steps" } ?? "no reading") + ", \(band.label)"
        )
    }

    // MARK: - Workouts

    private var workoutCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Workouts").font(.headline)
            VStack(spacing: 0) {
                ForEach(Array(workouts.enumerated()), id: \.element.id) { index, workout in
                    HStack(spacing: 12) {
                        Image(systemName: workout.symbol)
                            .font(.system(size: 15))
                            .foregroundStyle(standing.color)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(workout.kind).font(.subheadline.weight(.medium))
                            Text(workout.start, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(workout.durationText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.vertical, 11)
                    .padding(.horizontal, 14)
                    if index < workouts.count - 1 {
                        Divider().padding(.leading, 50)
                    }
                }
            }
            .background(Color.card, in: .rect(cornerRadius: 16))
        }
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

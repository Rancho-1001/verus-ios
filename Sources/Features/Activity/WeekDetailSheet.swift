import SwiftUI

/// One week, in full.
///
/// The bar chart answers "is this week better than the last one" and nothing
/// else — a bar is one number standing in for seven. This is where the seven
/// are, because the useful question after seeing a short bar is which days
/// were short, and a chart cannot answer that without becoming a worse
/// chart.
///
/// The layout follows a reference the user brought: totals and averages
/// paired in a grid, the best day given its own card, the range stated in
/// full. One departure from it — the cards are tinted by the week's own
/// band rather than always green, because this app already means something
/// specific by green and a green card above an amber week would be the
/// screen contradicting itself.
struct WeekDetailSheet: View {
    let week: ActivityWeek
    let activity: ActivityStore

    @Environment(\.dismiss) private var dismiss

    private var calendar: Calendar { activity.calendar }
    private var days: [(date: Date, reading: DailyActivity?)] { activity.days(in: week) }
    private var readings: [DailyActivity] { days.compactMap(\.reading) }
    private var workouts: [Workout] { activity.workouts(in: week) }

    private var standing: GoalStanding {
        GoalStanding.standing(value: week.averageSteps, goal: activity.dailyStepGoal)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard
                    if let best = bestDay {
                        bestDayCard(best)
                    }
                    dayByDay
                    if !workouts.isEmpty {
                        workoutCard
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Week")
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
                stat(HomeView.grouped(week.totalSteps), label: "TOTAL STEPS")
                stat(HomeView.grouped(week.averageSteps), label: "AVERAGE STEPS")

                if let miles = totalMiles {
                    stat(miles.formatted(.number.precision(.fractionLength(1))),
                         unit: "MI", label: "TOTAL DISTANCE")
                    stat((miles / Double(max(week.daysWithData, 1)))
                            .formatted(.number.precision(.fractionLength(1))),
                         unit: "MI", label: "AVERAGE DISTANCE")
                }

                if let floors = totalFloors {
                    stat("\(floors)", label: "TOTAL FLOORS")
                    stat("\(floors / max(week.daysWithData, 1))", label: "AVERAGE FLOORS")
                }

                stat("\(week.daysAtGoal)",
                     unit: week.daysAtGoal == 1 ? "DAY" : "DAYS", label: "ABOVE GOAL")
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

    private var bestDay: (date: Date, reading: DailyActivity)? {
        let best = days.compactMap { day in day.reading.map { (date: day.date, reading: $0) } }
            .max { $0.reading.steps < $1.reading.steps }
        // A "best day" of nothing is not a fact worth a card.
        guard let best, best.reading.steps > 0 else { return nil }
        return best
    }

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

    private var dayByDay: some View {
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

    private var range: String {
        let end = calendar.date(byAdding: .day, value: 6, to: week.start) ?? week.start
        let from = week.start.formatted(.dateTime.month(.abbreviated).day())
        let to = end.formatted(.dateTime.month(.abbreviated).day().year())
        return "\(from) – \(to)"
    }

    private var totalMiles: Double? {
        let metres = readings.compactMap(\.distanceMeters)
        guard !metres.isEmpty else { return nil }
        return metres.reduce(0, +) / DailyActivity.metersPerMile
    }

    private var totalFloors: Int? {
        let flights = readings.compactMap(\.flightsClimbed)
        guard !flights.isEmpty else { return nil }
        return flights.reduce(0, +)
    }

    /// The week's average against the goal, which is what "70% of goal"
    /// means — not the share of days that cleared it.
    private var percentOfGoal: Int {
        guard activity.dailyStepGoal > 0 else { return 0 }
        return Int((Double(week.averageSteps) / Double(activity.dailyStepGoal) * 100).rounded())
    }

    /// What the average is over, said only when it is not the obvious thing.
    private var averageNote: String? {
        if !week.isFinished(calendar: calendar) {
            return "This week is still running — the averages are over the days so far."
        }
        guard week.daysWithData < 7 else { return nil }
        let days = week.daysWithData
        return "Averaged over the \(days) day\(days == 1 ? "" : "s") that reported, "
            + "not over seven. The phone was elsewhere for the rest."
    }
}

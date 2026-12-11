import SwiftUI

/// One week, day by day.
///
/// The bar chart answers "is this week better than the last one" and nothing
/// else — a bar is one number standing in for seven. This is where the seven
/// are, because the useful question after seeing a short bar is which days
/// were short, and a chart cannot answer that without becoming a worse
/// chart.
struct WeekDetailSheet: View {
    let week: ActivityWeek
    let activity: ActivityStore

    @Environment(\.dismiss) private var dismiss

    private var calendar: Calendar { activity.calendar }
    private var days: [(date: Date, reading: DailyActivity?)] { activity.days(in: week) }
    private var workouts: [Workout] { activity.workouts(in: week) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    summary
                } footer: {
                    // Only when it says something. A complete week averaged
                    // over seven days needs no footnote explaining that it
                    // was averaged over seven days.
                    if let note = averageNote {
                        Text(note)
                    }
                }

                Section("Day by day") {
                    ForEach(days, id: \.date) { day in
                        dayRow(day.date, day.reading)
                    }
                }

                if let miles = totalMiles {
                    Section("Across the week") {
                        row("Total steps", week.totalSteps.formatted(.number.grouping(.automatic)))
                        row("Distance", "\(miles.formatted(.number.precision(.fractionLength(1)))) mi")
                        row("Active energy", "\(Int(week.activeKilocalories)) kcal")
                        row("Days at goal", "\(week.daysAtGoal) of \(week.daysWithData)")
                    }
                } else {
                    Section("Across the week") {
                        row("Total steps", week.totalSteps.formatted(.number.grouping(.automatic)))
                        row("Active energy", "\(Int(week.activeKilocalories)) kcal")
                        row("Days at goal", "\(week.daysAtGoal) of \(week.daysWithData)")
                    }
                }

                if !workouts.isEmpty {
                    Section("Workouts") {
                        ForEach(workouts) { workout in
                            HStack {
                                Label(workout.kind, systemImage: workout.symbol)
                                Spacer()
                                Text(workout.durationText)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// What the average is over, said only when it is not the obvious thing.
    private var averageNote: String? {
        if !week.isFinished(calendar: calendar) {
            return "This week is still running — the average is over the days so far."
        }
        guard week.daysWithData < 7 else { return nil }
        let days = week.daysWithData
        return "Averaged over the \(days) day\(days == 1 ? "" : "s") that reported, "
            + "not over seven. The phone was elsewhere for the rest."
    }

    private var title: String {
        let end = calendar.date(byAdding: .day, value: 6, to: week.start) ?? week.start
        let from = week.start.formatted(.dateTime.day().month(.abbreviated))
        let to = end.formatted(.dateTime.day().month(.abbreviated))
        return "\(from) – \(to)"
    }

    private var standing: GoalStanding {
        GoalStanding.standing(value: week.averageSteps, goal: activity.dailyStepGoal)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(HomeView.grouped(week.averageSteps))
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .foregroundStyle(standing.valueColor)
                    .monospacedDigit()
                Text("steps a day")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(HomeView.grouped(week.averageSteps)) steps a day, \(standing.label)"
        )
    }

    private var totalMiles: Double? {
        let metres = days.compactMap(\.reading?.distanceMeters)
        guard !metres.isEmpty else { return nil }
        return metres.reduce(0, +) / DailyActivity.metersPerMile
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
            Spacer()
            // A day with no reading shows a dash, never a zero — the phone
            // being elsewhere is not the same as standing still.
            Text(reading.map { HomeView.grouped($0.steps) } ?? "–")
                .foregroundStyle(reading == nil ? .tertiary : .secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(date.formatted(.dateTime.weekday(.wide).day().month())), "
            + (reading.map { "\($0.steps) steps" } ?? "no reading") + ", \(band.label)"
        )
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

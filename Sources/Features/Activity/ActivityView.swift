import Charts
import SwiftUI

/// Activity: am I moving as much as I think I am, week over week?
///
/// That question is the concept's own wording for this screen, and it decides
/// the hierarchy. The headline is a *weekly average*, not today's count —
/// today is already on Home, and a single day cannot answer a question about
/// weeks. The chart underneath is one bar per week for the same reason.
struct ActivityView: View {
    @Bindable var activity: ActivityStore

    @State private var unit: PeriodUnit = .week
    @State private var selectedPeriod: ActivityPeriod?

    private var calendar: Calendar { activity.calendar }

    /// Twelve of whichever length is selected.
    private var bars: [ActivityPeriod] {
        Array(activity.periods(unit).suffix(unit.chartLength))
    }

    /// The period we are standing in — not merely the most recent one with
    /// data, which quietly served a fortnight-old average whenever a week
    /// passed with no readings.
    private var current: ActivityPeriod? { activity.currentPeriod(unit) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Picker("Length", selection: $unit) {
                        ForEach(PeriodUnit.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)

                    headline
                    streaks
                    weeklyChart
                    workoutHistory
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Activity")
            // Re-reads when the length changes: a year of months needs
            // more history than a quarter of weeks, and asking for a decade
            // up front would be the largest read in the app running at
            // launch for a screen nobody has opened.
            .task(id: unit) { await activity.load(for: unit) }
            .task { await activity.loadEarliestDate() }
            .sheet(item: $selectedPeriod) { period in
                PeriodDetailSheet(period: period, activity: activity)
            }
        }
    }

    // MARK: - Headline

    private var headline: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(current.map { HomeView.grouped($0.averageSteps) } ?? "—")
                    .font(.system(size: 52, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                Text("steps")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            changeLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The comparison, and nothing when there isn't one.
    ///
    /// This used to explain its own absence — "3 days in, too early to
    /// compare", "no previous week yet". Both were true and neither was
    /// worth a line: a reader who sees no comparison has already understood
    /// that there is no comparison.
    ///
    /// What has **not** changed is the condition. A week still running is
    /// not compared against a finished one, because three days into a week
    /// "down 40%" is arithmetic rather than information. Removing the
    /// sentence must not quietly remove the restraint it was explaining, so
    /// the unfinished case now draws nothing at all.
    @ViewBuilder
    private var changeLine: some View {
        if let period = current, period.isFinished(calendar: calendar),
           let change = periodOverPeriodChange {
            let up = change >= 0
            Label(
                "\(up ? "Up" : "Down") \(abs(change).formatted(.percent.precision(.fractionLength(0)))) on last \(unit.rawValue)",
                systemImage: up ? "arrow.up.right" : "arrow.down.right"
            )
            .font(.subheadline)
            .foregroundStyle(up ? .green : .orange)
        }
    }

    /// This period against the one before it, as a share.
    ///
    /// `nil` when the previous period has nothing to compare against,
    /// rather than reporting an infinite improvement over nothing.
    private var periodOverPeriodChange: Double? {
        let all = activity.periods(unit)
        guard all.count >= 2 else { return nil }
        let this = all[all.count - 1]
        let last = all[all.count - 2]
        guard last.averageSteps > 0 else { return nil }
        return (Double(this.averageSteps) - Double(last.averageSteps)) / Double(last.averageSteps)
    }

    // MARK: - Streaks

    private var streaks: some View {
        HStack(spacing: 10) {
            streakTile(
                value: activity.currentStreak,
                label: "day streak",
                tint: activity.currentStreak > 0 ? .orange : .secondary
            )
            streakTile(
                value: activity.longestStreak,
                label: "longest run",
                tint: .secondary
            )
            streakTile(
                value: current?.daysAtGoal ?? 0,
                label: "days at goal",
                tint: .secondary
            )
        }
    }

    private func streakTile(value: Int, label: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text("\(value)")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(tint == .secondary ? .primary : tint)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 11, weight: .medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color.card, in: .rect(cornerRadius: 14))
    }

    // MARK: - Weekly chart

    private var weeklyChart: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Follows the switcher. It said "By week" above a chart of
            // months, which is the kind of label that survives a feature
            // change by being wrong.
            Text("By \(unit.rawValue)")
                .font(.headline)

            if bars.isEmpty {
                Text("Nothing recorded yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 180)
                    .background(Color.card, in: .rect(cornerRadius: 16))
            } else {
                Chart {
                    ForEach(bars) { bar in
                        BarMark(
                            x: .value(unit.label, bar.start, unit: unit.component),
                            y: .value("Steps per day", bar.averageSteps)
                        )
                        .cornerRadius(5)
                        // The same three bands as the calendar, against the
                        // same step goal — which is also why the dashed goal
                        // rule is gone. A green bar already says the week
                        // cleared the goal; a line saying where the goal is
                        // was the chart explaining its own colours.
                        //
                        // An unfinished week stays faint. It is a real
                        // number over fewer days, and drawing it at full
                        // strength beside finished weeks invites reading it
                        // as a collapse rather than as a week in progress.
                        .foregroundStyle(
                            barColour(bar).opacity(
                                bar.isFinished(calendar: calendar) ? 1 : 0.55
                            )
                        )
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let steps = value.as(Int.self) {
                                Text(MonthCalendarView.abbreviated(steps))
                            }
                        }
                    }
                }
                .chartXAxis {
                    switch unit {
                    case .week, .month:
                        AxisMarks(values: .stride(by: .month)) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    case .year:
                        AxisMarks(values: .stride(by: .year)) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.year())
                        }
                    }
                }
                .frame(height: 190)
                // Tapping a bar opens that week. Charts have no buttons, so
                // the tap is caught over the plot area and turned back into
                // a date through the proxy, then matched to the nearest week
                // — nearest rather than exact, because a thumb lands between
                // bars as often as on one.
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(.rect)
                            .onTapGesture { location in
                                selectWeek(at: location, proxy: proxy, geometry: geometry)
                            }
                    }
                }
                .padding(14)
                .background(Color.card, in: .rect(cornerRadius: 16))
            }
        }
    }

    private func selectWeek(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let x = location.x - geometry[plotFrame].origin.x
        guard let tapped: Date = proxy.value(atX: x) else { return }
        selectedPeriod = bars.min {
            abs($0.start.timeIntervalSince(tapped)) < abs($1.start.timeIntervalSince(tapped))
        }
    }

    private func barColour(_ bar: ActivityPeriod) -> Color {
        GoalStanding.standing(
            value: bar.averageSteps, goal: activity.dailyStepGoal
        ).color
    }

    // MARK: - Workouts

    private var recentWorkouts: [Workout] {
        guard let cutoff = calendar.date(byAdding: .day, value: -28, to: .now) else { return [] }
        return activity.workouts(onOrAfter: cutoff)
    }

    @ViewBuilder
    private var workoutHistory: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Workouts").font(.headline)
                Spacer()
                Text("last 4 weeks")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if recentWorkouts.isEmpty {
                Text("Nothing logged in the last four weeks. Workouts recorded on your phone or watch appear here on their own.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color.card, in: .rect(cornerRadius: 16))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recentWorkouts.prefix(12).enumerated()), id: \.element.id) { index, workout in
                        workoutRow(workout)
                        if index < min(recentWorkouts.count, 12) - 1 {
                            Divider().padding(.leading, 52)
                        }
                    }
                }
                .background(Color.card, in: .rect(cornerRadius: 16))
            }
        }
    }

    private func workoutRow(_ workout: Workout) -> some View {
        HStack(spacing: 12) {
            Image(systemName: workout.symbol)
                .font(.system(size: 15))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(workout.kind).font(.subheadline.weight(.medium))
                Text(workout.start, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text(workout.durationText)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                HStack(spacing: 5) {
                    if let miles = workout.miles, miles >= 0.1 {
                        Text("\(miles, format: .number.precision(.fractionLength(1))) mi")
                    }
                    if let kcal = workout.activeKilocalories {
                        Text("\(Int(kcal)) kcal")
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
    }
}

#Preview {
    ActivityView(activity: ActivityStore())
}

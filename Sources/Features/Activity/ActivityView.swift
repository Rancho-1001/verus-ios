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
    /// Which bar is picked out in the chart. Survives the sheet being
    /// dismissed, so the chart still shows what you were looking at.
    @State private var selectedStart: Date?
    /// Where the chart was last tapped, before it is matched to a bar.
    @State private var tappedX: Date?

    private var calendar: Calendar { activity.calendar }

    /// Every period recorded, in the selected length. The chart scrolls
    /// rather than truncating: a quarter of weeks on screen, five years
    /// behind it.
    private var bars: [ActivityPeriod] {
        activity.periods(unit)
    }

    private func isSelected(_ bar: ActivityPeriod) -> Bool {
        guard let selectedStart else { return false }
        return calendar.isDate(bar.start, inSameDayAs: selectedStart)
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
            .task(id: unit) {
                await activity.load(for: unit)
                // A chart with nothing picked out has nowhere for the eye to
                // start, so the period we are standing in is selected.
                selectedStart = activity.currentPeriod(unit)?.start ?? bars.last?.start
            }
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
                        // The selected bar carries its own figure, so the
                        // thing you tapped says what it is without opening
                        // anything.
                        //
                        // The figure is the period's total while the bar's
                        // height is its daily average. Deliberate: heights
                        // have to be averages or a half-finished month would
                        // read as a collapse beside full ones, but what you
                        // want from a week you have singled out is what it
                        // came to — 79k, not 12k a day.
                        .annotation(position: .top, alignment: .center, spacing: 4) {
                            if isSelected(bar) {
                                Text(MonthCalendarView.abbreviated(bar.totalSteps))
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(barColour(bar))
                                    .monospacedDigit()
                            }
                        }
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
                        // Three states, in one place so they cannot fight:
                        // the selected bar is solid, the rest are held back
                        // far enough that picking one out is instant, and a
                        // period still running is fainter again — it is a
                        // real number over fewer days, and at full strength
                        // beside finished ones it reads as a collapse.
                        .foregroundStyle(
                            barColour(bar).opacity(
                                isSelected(bar) ? 1
                                    : (bar.isFinished(calendar: calendar) ? 0.4 : 0.25)
                            )
                        )
                    }
                }
                // No scale and no grid. The bars already carry the
                // comparison — which month is taller than which — and the
                // selected one states its own figure above it, so a column
                // of 5k/10k/15k was a second way of saying the same thing
                // through a lattice of lines. The dates stay: they are the
                // one thing the bars cannot say themselves.
                .chartYAxis(.hidden)
                .chartXAxis {
                    switch unit {
                    case .week, .month:
                        AxisMarks(values: .stride(by: .month)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    case .year:
                        AxisMarks(values: .stride(by: .year)) { _ in
                            AxisValueLabel(format: .dateTime.year())
                        }
                    }
                }
                // Scrolls through everything recorded, with a window of
                // twelve bars — or eight years, which is usually all of
                // them.
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: visibleDomain)
                .chartScrollPosition(initialX: initialScroll)
                .frame(height: 260)
                .onChange(of: tappedX) { _, value in
                    guard let value, let bar = nearestBar(to: value) else { return }
                    selectedStart = bar.start
                    selectedPeriod = bar
                }
                // Selection through the chart's own API rather than a
                // transparent rectangle laid over the plot. The rectangle
                // caught taps correctly and ate every pan with them, so the
                // chart could not scroll at all — a hand-rolled gesture
                // sitting on top of a scroll view wins, silently.
                //
                // `chartXSelection` hands back the x value under a tap and
                // leaves dragging to the scroll, which is the whole reason
                // it exists.
                .chartXSelection(value: $tappedX)
                // Once the chart scrolls, its built-in selection gesture
                // gives way to the pan and a tap does nothing at all. A tap
                // gesture declared here is handed the proxy and cannot
                // conflict with a drag, so both work.
                .chartGesture { proxy in
                    SpatialTapGesture()
                        .onEnded { proxy.selectXValue(at: $0.location.x) }
                }
                .padding(14)
                .background(Color.card, in: .rect(cornerRadius: 16))
            }
        }
    }

    /// Where the chart starts: the latest bars, with the newest one whole
    /// at the right-hand edge.
    ///
    /// Scrolling to exactly `last.start` puts that bar's leading edge at the
    /// boundary, which clips the most recent — and most interesting — bar in
    /// half. The window is shifted back by one bar's width so it lands
    /// inside.
    private var initialScroll: Date {
        let last = bars.last?.start ?? .now
        return last.addingTimeInterval(-(visibleDomain - barWidth))
    }

    private var barWidth: TimeInterval {
        unit.visibleDomain / Double(unit.visibleBars)
    }

    /// The window never opens wider than the data itself. A year chart holds
    /// eight bars, but somebody with three years of Health behind them has
    /// three — and a window that still measures eight draws them crowded to
    /// the left with five bars of blank chart beside them.
    private var visibleDomain: TimeInterval {
        guard let first = bars.first?.start, let last = bars.last?.start else {
            return unit.visibleDomain
        }
        return min(unit.visibleDomain, last.timeIntervalSince(first) + barWidth)
    }

    /// Nearest rather than exact: a thumb lands between bars as often as
    /// on one, and the x value comes back as a point on the axis.
    private func nearestBar(to date: Date) -> ActivityPeriod? {
        bars.min {
            abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date))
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

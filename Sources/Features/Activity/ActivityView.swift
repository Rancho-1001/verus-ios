import Charts
import SwiftUI

/// Activity: am I moving as much as I think I am, week over week?
///
/// That question is the concept's own wording for this screen, and it decides
/// the hierarchy. The chart answers it directly — one bar per period, and the
/// bar you pick out states its total — so there is no headline figure above
/// it. There was one, a daily average for the period in progress, and it was
/// the chart's own first bar read out in words. Today's count is on Home,
/// where a single day belongs; a single day cannot answer a question about
/// weeks.
struct ActivityView: View {
    @Bindable var activity: ActivityStore

    @State private var unit: PeriodUnit = .week
    /// Which bar is picked out in the chart. Survives the sheet being
    /// dismissed, so the chart still shows what you were looking at.
    @State private var selectedStart: Date?
    /// Where the chart was last tapped, before it is matched to a bar.
    @State private var tappedX: Date?
    /// Whether the full history has been read.
    ///
    /// Until it has, the store holds only the few weeks Home asked for, and
    /// the chart drew those for a second or two — two bars, nothing
    /// selected, streaks that were about to change — before jumping to
    /// the real thing. A loading state is honest; a wrong chart is not.
    ///
    /// One flag rather than one per length: the read is the same five years
    /// whichever way the bars are grouped, so once it has happened, Month
    /// and Year have everything they need and open with no wait at all.
    private var isLoaded: Bool { activity.hasHistory }

    private var calendar: Calendar { activity.calendar }

    /// Every period recorded, in the selected length. The chart scrolls
    /// rather than truncating: a quarter of weeks on screen, five years
    /// behind it.
    private var bars: [ActivityPeriod] {
        activity.periods(unit)
    }

    /// The bar that is picked out: the one tapped, or — when nothing has
    /// been tapped, or the tapped one is not in this length's bars — the
    /// period we are standing in, or failing that the latest one.
    ///
    /// Worked out every time rather than stored once after loading. A
    /// one-off assignment after the read could land while the bars were
    /// still empty, and then nothing was selected and the summary never
    /// appeared.
    private var selectedPeriod: ActivityPeriod? {
        if let selectedStart,
           let tapped = bars.first(where: { calendar.isDate($0.start, inSameDayAs: selectedStart) }) {
            return tapped
        }
        return current ?? bars.last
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

                    if isLoaded {
                        changeLine
                        streaks
                        weeklyChart
                        selectedSummary
                    } else {
                        loadingPlaceholder
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Activity")
            // One read, not one per length. It is usually finished before
            // this screen is ever opened — the app starts it in the
            // background at launch — and this waits on that same read
            // rather than beginning a second one.
            .task { await activity.loadHistory() }
            .task { await activity.loadEarliestDate() }
            .onChange(of: unit) {
                // A new length starts from the period we are standing in;
                // `selectedPeriod` falls back to it once this is cleared.
                selectedStart = nil
            }
        }
    }

    // MARK: - Loading

    /// Holds the screen's shape while the history is read, so nothing
    /// jumps when it arrives.
    private var loadingPlaceholder: some View {
        VStack(alignment: .leading, spacing: 22) {
            streaks.redacted(reason: .placeholder)
            VStack(alignment: .leading, spacing: 10) {
                Text("By \(unit.rawValue)").font(.headline)
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 288)
                    .background(Color.card, in: .rect(cornerRadius: 16))
            }
        }
        .accessibilityLabel("Loading activity")
    }

    // MARK: - Comparison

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
                // Worked out once for the whole chart, not once per bar.
                //
                // Every bar used to ask `selectedPeriod` whether it was the
                // chosen one, and `selectedPeriod` answered by scanning the
                // bars — a `Calendar` date comparison apiece — so a render
                // of five years of weeks ran that scan 524 times over. It
                // cost 225ms a render, and `withAnimation` re-runs the body
                // on every frame of the animation: tapping a bar left the
                // *old* one lit for seconds before the new one caught up.
                //
                // The chosen period is itself one of these bars, so once it
                // is in hand, "is this it?" is `==` on two dates.
                let chosen = selectedPeriod?.start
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
                            if bar.start == chosen {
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
                                bar.start == chosen ? 1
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
                    guard let value,
                          let bar = bars.period(containing: value, calendar: calendar)
                    else { return }
                    // Set plainly, not inside `withAnimation`.
                    //
                    // It used to be `withAnimation(.snappy)`, and that is
                    // what made a tap flicker: the chart drew the new bar,
                    // then its own previous frame again, then the new bar
                    // — new, old, new, over about four tenths of a second.
                    // Caught by scanning the colour of every bar in a
                    // screen recording; the trace showed this value moving
                    // once and only forwards, so the selection was never
                    // going backwards, only the drawing of it. Animating
                    // the chart's contents sets Swift Charts running a
                    // transition of its own, and that transition is where
                    // the stale frame came from.
                    //
                    // Instant is the better behaviour anyway. A highlight
                    // is an answer to a tap, and an answer should not need
                    // half a second to arrive.
                    selectedStart = bar.start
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

    private func barColour(_ bar: ActivityPeriod) -> Color {
        GoalStanding.standing(
            value: bar.averageSteps, goal: activity.dailyStepGoal
        ).color
    }

    // MARK: - Summary

    /// The bar that is picked out, summed up right here. Tapping another
    /// bar swaps it; nothing opens.
    @ViewBuilder
    private var selectedSummary: some View {
        if let period = selectedPeriod {
            VStack(alignment: .leading, spacing: 10) {
                Text("Summary").font(.headline)
                // `.id` so the card is rebuilt for each period rather
                // than edited in place. No transition: it only ran inside
                // the animation above, and while it ran both periods' text
                // was on screen at once, one printed over the other.
                PeriodSummaryView(period: period, activity: activity)
                    .id(period.id)
            }
        }
    }
}

#Preview {
    ActivityView(activity: ActivityStore())
}

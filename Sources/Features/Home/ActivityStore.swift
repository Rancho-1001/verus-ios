import Foundation
import Observation

/// Daily activity for the month on screen.
///
/// Holds a month at a time rather than everything, because the Home screen
/// only ever draws one and a HealthKit query for five years of steps is not
/// something to run on a view appearing.
@MainActor
@Observable
final class ActivityStore {

    /// What the numbers on screen actually are.
    ///
    /// This exists because HealthKit will not say whether a read was denied,
    /// so the app has to reason from what it has: did we ask, and did anything
    /// arrive. Every state other than `.live` is shown to the user — sample
    /// data is never presented as if it were theirs.
    enum SourceState: Equatable, Sendable {
        /// Real data from Apple Health.
        case live
        /// The permission sheet has not been shown yet.
        case needsPermission
        /// We asked, and Health returned nothing for the whole month. Either
        /// the read was declined or there genuinely is no data; HealthKit does
        /// not distinguish, so neither does this.
        case noDataFromHealth
        /// No HealthKit on this device at all.
        case unavailable
        /// A query failed outright.
        case failed(String)

        /// Whether the screen is showing anything at all from Health.
        /// Everything other than `.live` draws a banner saying why not.
        var isExplained: Bool { self != .live }
    }

    /// Accumulates rather than replaces. The Home screen loads a month at a
    /// time and the Activity screen wants a quarter; merging means navigating
    /// back through months builds up the history both of them read from,
    /// instead of each view evicting the other's data.
    private(set) var byDay: [Date: DailyActivity] = [:] {
        didSet { dataVersion &+= 1 }
    }

    /// Bumped whenever anything a rollup is made of changes.
    ///
    /// The rollups are cached, and a cache that nothing reads is a cache
    /// that nothing depends on: `@Observable` works out which views to
    /// redraw from the properties their bodies touched, so a `periods(_:)`
    /// that answered from the cache without reading a single observed
    /// property would quietly stop the chart ever updating again. Every
    /// call reads this, so the dependency holds whether it hits or misses.
    private(set) var dataVersion = 0
    private(set) var workouts: [Workout] = []
    private(set) var state: SourceState = .needsPermission
    private(set) var isLoading = false

    /// Steps a day to aim at. 15,000 is the concept's stated target and the
    /// starting value; it is editable on the Goals sheet and persists there.
    var dailyStepGoal = 15_000 {
        didSet {
            UserDefaults.standard.set(dailyStepGoal, forKey: Self.stepGoalKey)
            // The goal decides every band and every "days above goal", so
            // the rollups are wrong the moment it moves.
            dataVersion &+= 1
        }
    }

    /// Active kilocalories a day to aim at.
    ///
    /// This exists because the Home screen colour-codes the Active tile, and
    /// a colour needs a line to sit either side of. 500 is a starting value
    /// and editable on the Goals sheet — the alternative, colouring the tile
    /// against the user's own recent average, would turn a quiet week into a
    /// green tile and a hard week into a red one, which is the opposite of
    /// what the colour is for.
    var dailyActiveEnergyGoal = 500 {
        didSet { UserDefaults.standard.set(dailyActiveEnergyGoal, forKey: Self.activeEnergyGoalKey) }
    }

    private static let stepGoalKey = "goal.dailySteps"
    private static let activeEnergyGoalKey = "goal.dailyActiveKilocalories"

    var calendar: Calendar

    private let health: HealthKitService?
    private let sample: ActivitySource
    private let usesSampleData: Bool
    private let pedometer: PedometerService?

    /// Steps the phone itself has counted since midnight, updated as you
    /// walk. Nil until the first reading, and on anything without a motion
    /// coprocessor. What gets *shown* is decided by `LiveSteps`.
    private(set) var livePhoneStepsToday: Int? {
        didSet { dataVersion &+= 1 }
    }

    /// `usesSampleData` is off by default and on only in previews.
    ///
    /// It used to be on everywhere. When Health returned nothing the app
    /// filled the calendar with invented days and labelled them — honest,
    /// and a good demo, and completely wrong for somebody about to trust
    /// this with a hundred and fifty days of their own. Invented data has
    /// already contaminated one real file. An empty calendar with a line
    /// saying why is the better answer: it is boring, and it is true.
    init(
        health: HealthKitService? = HealthKitService.isAvailable ? HealthKitService() : nil,
        sample: ActivitySource = SampleActivitySource(),
        usesSampleData: Bool = false,
        pedometer: PedometerService? = PedometerService.isAvailable ? PedometerService() : nil,
        calendar: Calendar = .current
    ) {
        self.usesSampleData = usesSampleData
        self.pedometer = pedometer
        var c = calendar
        c.firstWeekday = 2  // Monday, matching WeightStore and TrendEngine
        self.calendar = c
        self.health = health
        self.sample = sample
        if let saved = UserDefaults.standard.object(forKey: Self.stepGoalKey) as? Int, saved > 0 {
            dailyStepGoal = saved
        }
        if let saved = UserDefaults.standard.object(forKey: Self.activeEnergyGoalKey) as? Int, saved > 0 {
            dailyActiveEnergyGoal = saved
        }
        if health == nil { state = .unavailable }
    }

    func activity(on day: Date) -> DailyActivity? {
        let key = calendar.startOfDay(for: day)
        let reading = byDay[key]
        // Only today can have a live count, and only today gets merged — a
        // finished day is whatever Health settled on.
        guard key == calendar.startOfDay(for: .now) else { return reading }
        return LiveSteps.merge(reading: reading, livePhoneSteps: livePhoneStepsToday)
    }

    var today: DailyActivity? { activity(on: .now) }

    // MARK: - The phone's own counter

    /// Begins live step updates, and takes one reading immediately so the
    /// number is right before the first step is taken.
    func startLiveSteps() {
        guard let pedometer else { return }
        Task { [weak self, calendar] in
            if let steps = await pedometer.stepsToday(calendar: calendar) {
                self?.livePhoneStepsToday = steps
            }
        }
        pedometer.startUpdates(calendar: calendar) { [weak self] steps in
            Task { @MainActor in self?.livePhoneStepsToday = steps }
        }
    }

    func stopLiveSteps() {
        pedometer?.stopUpdates()
    }

    // MARK: - Permission

    var canRequestPermission: Bool {
        health != nil && state != .live
    }

    /// Shows the Health permission sheet, then reloads.
    ///
    /// Returning from this says the sheet was answered, not that anything was
    /// granted — the reload is what finds out.
    func requestPermission(for grid: MonthGrid) async {
        guard let health else { return }
        do {
            try await health.requestAuthorization()
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        await load(grid: grid)
    }

    // MARK: - Loading

    /// Loads every day the grid can show, padding days included — otherwise
    /// the first and last rows would be blank for no reason the user can see.
    func load(grid: MonthGrid) async {
        guard let first = grid.weeks.first?.days.first?.date,
              let last = grid.weeks.last?.days.last?.date
        else { return }
        await load(from: first, to: last)
    }

    /// A whole calendar year, for the year-in-review.
    ///
    /// One HealthKit statistics query per type covers the range, so this is
    /// three round trips rather than 365 — but it is still the largest read
    /// in the app, which is why it is called from the year view appearing and
    /// not from app launch.
    func loadYear(_ year: Int) async {
        var start = DateComponents()
        start.year = year
        start.month = 1
        start.day = 1
        var end = DateComponents()
        end.year = year
        end.month = 12
        end.day = 31
        guard let first = calendar.date(from: start), let last = calendar.date(from: end) else { return }
        await load(from: first, to: min(last, .now))
    }

    /// The first year Apple Health has anything for, once asked. `nil`
    /// until the answer arrives, and the year view simply does not clamp
    /// until then rather than guessing a floor.
    private(set) var earliestDataYear: Int?

    /// Asked once, from the year view. A single query against the oldest
    /// step sample there is.
    func loadEarliestDate() async {
        guard earliestDataYear == nil, let health else { return }
        guard let date = try? await health.earliestActivityDate() else { return }
        earliestDataYear = calendar.component(.year, from: date)
    }

    func yearSummary(_ year: Int) -> YearSummary {
        ActivityRollup.yearSummary(from: byDay, goal: dailyStepGoal, year: year, calendar: calendar)
    }

    /// The trailing window the Activity screen reads, so week-over-week has
    /// something to compare against on first launch.
    func loadRecent(weeks: Int = 12) async {
        let last = Date.now
        guard let first = calendar.date(byAdding: .day, value: -(weeks * 7), to: last) else { return }
        await load(from: first, to: last)
    }

    private func load(from first: Date, to last: Date) async {
        isLoading = true
        defer { isLoading = false }

        guard let health else {
            await loadSample(from: first, to: last, state: .unavailable)
            return
        }

        guard health.hasRequestedAuthorization else {
            await loadSample(from: first, to: last, state: .needsPermission)
            return
        }

        // Someone who granted access to an earlier version has never been
        // asked about the types added since — distance, body fat, lean mass,
        // BMI. Those reads would come back empty and look exactly like a
        // denial, so ask once, here, rather than quietly showing dashes. The
        // sheet only lists types still undecided; if there are none, this is
        // a no-op the user never sees.
        if await health.hasTypesNotYetRequested {
            try? await health.requestAuthorization()
        }

        do {
            let live = try await health.dailyActivity(from: first, to: last)
            if live.isEmpty {
                // Asked, and nothing came back. Could be a declined read,
                // could be a genuinely empty month. HealthKit will not say.
                await loadSample(from: first, to: last, state: .noDataFromHealth)
            } else {
                merge(live, workouts: try? await health.workouts(from: first, to: last))
                state = .live
            }
        } catch {
            await loadSample(from: first, to: last, state: .failed(error.localizedDescription))
        }
    }

    /// Fills the screen with sample data and records *why*, so the view can
    /// say so. A calendar with nothing in it teaches the user nothing about
    /// what the app does; a calendar labelled "sample" teaches them both.
    private func loadSample(from first: Date, to last: Date, state newState: SourceState) async {
        guard usesSampleData else {
            // Nothing arrived, so nothing is drawn. Note what is *not* here:
            // the days already read from Health are left alone. Clearing
            // them was only ever needed to stop real and invented data
            // sitting in one calendar, and with nothing invented there is
            // nothing to separate — paging back past the start of your
            // history should not wipe the months in front of it.
            state = newState
            return
        }
        let days = (try? await sample.dailyActivity(from: first, to: last)) ?? [:]
        let sessions = try? await sample.workouts(from: first, to: last)
        if state == .live { byDay = [:]; workouts = [] }
        merge(days, workouts: sessions)
        state = newState
    }

    private func merge(_ days: [Date: DailyActivity], workouts sessions: [Workout]?) {
        byDay.merge(days) { _, new in new }
        guard let sessions else { return }
        var seen = Set(workouts.map(\.start))
        for session in sessions where !seen.contains(session.start) {
            seen.insert(session.start)
            workouts.append(session)
        }
        workouts.sort { $0.start < $1.start }
    }

    // MARK: - Rollups

    /// Every day read from Health, with today's live phone count folded in.
    ///
    /// The rollups used to read `byDay` straight, which skipped the merge in
    /// `activity(on:)` — so Home's tile could tick up live while the weekly
    /// average beneath it was still working from a Health figure minutes
    /// behind. Two screens disagreeing about today is the kind of small
    /// wrongness nobody reports and everybody notices.
    private var merged: [Date: DailyActivity] {
        let today = calendar.startOfDay(for: .now)
        guard let reading = activity(on: today) else { return byDay }
        var copy = byDay
        copy[today] = reading
        return copy
    }

    var weeks: [ActivityWeek] {
        ActivityRollup.weeks(from: merged, goal: dailyStepGoal, calendar: calendar)
    }

    var currentStreak: Int {
        ActivityRollup.currentStreak(from: merged, goal: dailyStepGoal, asOf: .now, calendar: calendar)
    }

    var longestStreak: Int {
        ActivityRollup.longestStreak(from: merged, goal: dailyStepGoal, calendar: calendar)
    }

    // MARK: - Periods

    /// The chart's bars, for whichever length is selected.
    ///
    /// Held onto until the data changes. Rolling up a few years of days
    /// takes about ten milliseconds, and the Activity screen asks for the
    /// bars twice per bar drawn while it works out which one is picked
    /// out — a few hundred times in one pass over a long history, and
    /// again for every frame of the animation when you tap another. That
    /// came to half a minute of a pegged core for a single tap.
    ///
    /// Deliberately not observed, so filling it in while a view's body is
    /// being evaluated cannot invalidate that view and ask for it again.
    func periods(_ unit: PeriodUnit) -> [ActivityPeriod] {
        let version = dataVersion
        if cachedPeriodsVersion != version {
            cachedPeriods.removeAll(keepingCapacity: true)
            cachedPeriodsVersion = version
        }
        if let held = cachedPeriods[unit] { return held }
        let fresh = ActivityRollup.periods(
            from: merged, goal: dailyStepGoal, unit: unit, calendar: calendar
        )
        cachedPeriods[unit] = fresh
        return fresh
    }

    @ObservationIgnored private var cachedPeriods: [PeriodUnit: [ActivityPeriod]] = [:]
    @ObservationIgnored private var cachedPeriodsVersion = -1

    /// The period containing today, if it has anything in it.
    ///
    /// Not "the most recent period with data" — that quietly served a
    /// fortnight-old average whenever a week passed with no readings.
    func currentPeriod(_ unit: PeriodUnit) -> ActivityPeriod? {
        guard let start = calendar.dateInterval(of: unit.component, for: .now)?.start else {
            return nil
        }
        return periods(unit).first { calendar.isDate($0.start, inSameDayAs: start) }
    }

    /// Every day in the period, including the ones with no reading, up to
    /// today. A day that has not happened is not a gap in the record.
    func days(in period: ActivityPeriod) -> [(date: Date, reading: DailyActivity?)] {
        let today = calendar.startOfDay(for: .now)
        let end = period.end(calendar: calendar)
        var result: [(date: Date, reading: DailyActivity?)] = []
        var day = period.start
        while day < end, day <= today {
            result.append((date: day, reading: activity(on: day)))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// A year's months, for the breakdown inside a year.
    func months(in period: ActivityPeriod) -> [ActivityPeriod] {
        let end = period.end(calendar: calendar)
        return periods(.month).filter { $0.start >= period.start && $0.start < end }
    }

    func workouts(in period: ActivityPeriod) -> [Workout] {
        let end = period.end(calendar: calendar)
        return workouts
            .filter { $0.start >= period.start && $0.start < end }
            .sorted { $0.start > $1.start }
    }

    /// The best day inside a period, when there was one worth naming.
    func bestDay(in period: ActivityPeriod) -> (date: Date, reading: DailyActivity)? {
        let best = days(in: period)
            .compactMap { day in day.reading.map { (date: day.date, reading: $0) } }
            .max { $0.reading.steps < $1.reading.steps }
        guard let best, best.reading.steps > 0 else { return nil }
        return best
    }

    // MARK: - Loading

    /// Reads enough history for the selected length.
    ///
    /// A year of months is one statistics query per type, not 365 — but it
    /// is still the largest read the screen makes, which is why it happens
    /// when the unit is chosen rather than at launch.
    /// The history the Activity chart draws from. Read once, then held.
    ///
    /// This used to take the length — week, month or year — as an argument,
    /// and the Activity screen called it again on every switch between
    /// them. The argument was never used: the range below is five years
    /// whichever way the bars are grouped, so the same read ran three
    /// times, each one behind its own spinner. Opening Activity and
    /// touching all three lengths cost about two seconds apiece on a
    /// phone, for one read's worth of data.
    ///
    /// Calls that arrive while a read is in flight wait on that read
    /// rather than starting another, so the screen asking for it and the
    /// prefetch at launch cannot race into doing it twice.
    func loadHistory() async {
        if hasHistory { return }
        if let historyRead {
            await historyRead.value
            return
        }
        let read = Task { @MainActor in
            let now = Date.now
            // Enough to scroll through rather than enough to fill one
            // screen: the chart shows every period recorded and the user
            // pans back through them. Five years is the cap, because beyond
            // that the read costs more than the scrolling is worth — and it
            // stops at the first year Health has anything for anyway.
            guard var first = calendar.date(byAdding: .year, value: -5, to: now) else { return }
            // Nothing exists before the first year Health has anything for,
            // so do not go asking for it.
            if let earliest = earliestDataYear,
               let floor = calendar.date(from: DateComponents(year: earliest, month: 1, day: 1)),
               floor > first {
                first = floor
            }
            await load(from: first, to: now)
        }
        historyRead = read
        await read.value
        hasHistory = true
        historyRead = nil
    }

    /// True once the five-year read has finished, so the chart can be drawn
    /// rather than a placeholder.
    private(set) var hasHistory = false

    /// Not observed: it is bookkeeping for joining a read already running,
    /// and nothing on screen is decided by it.
    @ObservationIgnored private var historyRead: Task<Void, Never>?

    var weekOverWeekChange: Double? {
        ActivityRollup.weekOverWeekChange(weeks)
    }

    func workouts(onOrAfter date: Date) -> [Workout] {
        workouts.filter { $0.start >= date }.sorted { $0.start > $1.start }
    }

    // MARK: - Month summary

    /// Average daily steps across the days in `grid` that have a reading.
    ///
    /// Days with no reading are left out rather than counted as zero: a phone
    /// left at home is missing data, and averaging it in as a zero would
    /// understate the month and discourage the user for no reason.
    func averageSteps(in grid: MonthGrid) -> Int? {
        let values = grid.weeks
            .flatMap(\.days)
            .filter(\.isInMonth)
            .compactMap { activity(on: $0.date)?.steps }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / values.count
    }

    /// Days in the month that met the goal.
    func daysAtGoal(in grid: MonthGrid) -> Int {
        grid.weeks
            .flatMap(\.days)
            .filter(\.isInMonth)
            .compactMap { activity(on: $0.date)?.steps }
            .count { $0 >= dailyStepGoal }
    }

    /// Every step recorded in the month on screen.
    func totalSteps(in grid: MonthGrid) -> Int {
        daysInMonth(of: grid).reduce(0) { $0 + $1.steps }
    }

    /// Miles walked and run across the month, when any day reported a
    /// distance. `nil` rather than 0, so a month Health has no distance for
    /// says nothing instead of claiming the user did not move.
    func totalMiles(in grid: MonthGrid) -> Double? {
        let metres = daysInMonth(of: grid).compactMap(\.distanceMeters)
        guard !metres.isEmpty else { return nil }
        return metres.reduce(0, +) / DailyActivity.metersPerMile
    }

    func averageActiveKilocalories(in grid: MonthGrid) -> Double? {
        let values = daysInMonth(of: grid).map(\.activeKilocalories)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    private func daysInMonth(of grid: MonthGrid) -> [DailyActivity] {
        grid.weeks
            .flatMap(\.days)
            .filter(\.isInMonth)
            .compactMap { activity(on: $0.date) }
    }

    /// The last `count` days, newest first, including days with no reading —
    /// the gaps are part of what the list has to show.
    func recentDays(_ count: Int, asOf today: Date = .now) -> [Date] {
        let start = calendar.startOfDay(for: today)
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
    }

    // MARK: - Standing

    var todayStepStanding: GoalStanding {
        GoalStanding.standing(value: today?.steps, goal: dailyStepGoal)
    }

    var todayActiveStanding: GoalStanding {
        GoalStanding.standing(
            value: today?.activeKilocalories, goal: Double(dailyActiveEnergyGoal)
        )
    }

    func standing(on day: Date) -> GoalStanding {
        GoalStanding.standing(value: activity(on: day)?.steps, goal: dailyStepGoal)
    }

    func totalSteps(forWeekStarting start: Date) -> Int? {
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let values = days.compactMap { activity(on: $0)?.steps }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +)
    }
}

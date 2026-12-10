import Foundation
import Observation

/// Weigh-ins, and everything the Weight screen derives from them.
///
/// Storage is a JSON file in Application Support. That is a deliberate choice
/// for v1: one user, one device, no account, no server — so health data never
/// leaves the phone and there is nothing to breach. When sync across devices
/// becomes a requirement, this is the single type that has to change.
@MainActor
@Observable
final class WeightStore {

    private(set) var entries: [WeightEntry] = []

    /// Target weight. 150 lb is a starting value, not a claim about the user —
    /// it is editable on the Goals sheet and persists from there.
    var goalKilograms: Double = 150 / WeightEntry.poundsPerKilogram {
        didSet { UserDefaults.standard.set(goalKilograms, forKey: Self.goalWeightKey) }
    }

    /// Target body fat, as a percentage. Optional as a goal: plenty of people
    /// track weight and never own a body-fat scale, and the Weight screen must
    /// make sense for them too.
    var goalBodyFatPercent: Double? = nil {
        didSet {
            if let goalBodyFatPercent {
                UserDefaults.standard.set(goalBodyFatPercent, forKey: Self.goalBodyFatKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.goalBodyFatKey)
            }
        }
    }

    private static let goalWeightKey = "goal.weightKilograms"
    private static let goalBodyFatKey = "goal.bodyFatPercent"

    var calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2  // weeks run Monday–Sunday
        return c
    }()

    private let fileURL: URL?
    private let health: HealthKitService?

    /// Set when a write to Apple Health fails. The weigh-in is still saved
    /// locally — Health is a mirror, not the record.
    private(set) var healthWriteError: String?
    /// How many weigh-ins the last sync pulled in from other apps.
    private(set) var lastImportCount = 0
    /// How many weigh-ins the last sync *completed* — already stored, but
    /// missing the body fat or lean mass that came with them.
    private(set) var lastEnrichedCount = 0
    /// Whether a sync has run and what it found, for the Weight screen to
    /// report rather than leaving the user to guess.
    private(set) var isSyncing = false
    private(set) var lastSyncAt: Date?

    /// Height, read from Apple Health rather than asked for.
    ///
    /// Verus has no height field and does not want one: the number is
    /// already on the phone, it changes almost never, and a form asking an
    /// adult how tall they are is a form they fill in wrong. It is here for
    /// one job — working out a BMI when the scale did not send one.
    private(set) var heightMeters: Double?

    /// True while the weigh-ins on screen are the seeded sample set.
    ///
    /// This flag is load-bearing. The sample entries exist so the chart means
    /// something before the first real morning, and the rule is that they are
    /// **never written to disk** — an earlier version appended a real weigh-in
    /// to the sample array and saved the lot, which baked six weeks of
    /// invented mornings into the user's own file. Clearing them the moment
    /// real data arrives is what makes that impossible rather than unlikely.
    private(set) var isShowingSampleEntries = false

    /// How many seeded weigh-ins were cleared out of the stored file on
    /// launch. Shown once on the weigh-in list rather than silently: the
    /// trend will have moved, and the user is entitled to know why.
    private(set) var purgedSampleCount = 0

    init(
        fileURL: URL? = WeightStore.defaultFileURL,
        health: HealthKitService? = HealthKitService.isAvailable ? HealthKitService() : nil,
        seedWhenEmpty: Bool = false
    ) {
        self.fileURL = fileURL
        self.health = health

        // Assigning a property inside its own class's initialiser does not
        // fire `didSet`, so restoring a saved goal here does not write it
        // straight back out again.
        let defaults = UserDefaults.standard
        if let saved = defaults.object(forKey: Self.goalWeightKey) as? Double, saved > 0 {
            goalKilograms = saved
        }
        if let savedFat = defaults.object(forKey: Self.goalBodyFatKey) as? Double {
            goalBodyFatPercent = savedFat
        }

        load()
        if entries.isEmpty && seedWhenEmpty {
            entries = Self.sampleEntries()
            isShowingSampleEntries = true
        }
    }

    /// Throws away the sample set the moment real data arrives, so the two
    /// can never be stored side by side.
    private func dropSampleEntries() {
        guard isShowingSampleEntries else { return }
        entries = []
        isShowingSampleEntries = false
    }

    // MARK: - Apple Health

    /// Pulls weigh-ins recorded elsewhere — a smart scale, the Health app
    /// itself, another tracker — and merges them in, body composition and
    /// all.
    ///
    /// The merge rules, including why a duplicate is enriched rather than
    /// skipped, live in `BodyMetrics.merge`. This function's own job is the
    /// window: a year back by default, which is enough to bring a scale's
    /// history across on first run without asking HealthKit for everything
    /// anyone has ever recorded.
    @discardableResult
    func syncFromHealth(since: Date? = nil) async -> Int {
        guard let health else { return 0 }
        let start = since
            ?? calendar.date(byAdding: .year, value: -1, to: .now)
            ?? .distantPast

        isSyncing = true
        defer {
            isSyncing = false
            lastSyncAt = .now
        }

        heightMeters = try? await health.latestHeightMeters()

        guard let imported = try? await health.weightEntries(from: start, to: .now) else {
            return 0
        }
        guard !imported.isEmpty else {
            lastImportCount = 0
            lastEnrichedCount = 0
            return 0
        }

        // Real weigh-ins have arrived, so the sample set goes.
        dropSampleEntries()

        let result = BodyMetrics.merge(existing: entries, imported: imported, calendar: calendar)
        if result.added > 0 || result.enriched > 0 {
            entries = result.entries
            save()
        }
        lastImportCount = result.added
        lastEnrichedCount = result.enriched
        return result.added
    }

    // MARK: - Derived

    /// One entry per step onto the scale.
    ///
    /// Everything derived reads this rather than `entries`, because a smart
    /// scale writes several records per session and they are not several
    /// weigh-ins. `entries` stays whole so the list can still show
    /// everything that was recorded; see `WeighInSession`.
    var sessions: [WeightEntry] { WeighInSession.collapse(entries) }

    /// The records a session collapse supersedes, for the list to mark.
    var supersededIDs: Set<UUID> { WeighInSession.superseded(in: entries) }

    var weeklyAverages: [WeeklyAverage] {
        TrendEngine.weeklyAverages(from: sessions, calendar: calendar)
    }

    var trend: [TrendPoint] {
        TrendEngine.smoothedTrend(from: sessions, calendar: calendar)
    }

    var rateKilogramsPerWeek: Double? {
        TrendEngine.rateKilogramsPerWeek(trend: trend)
    }

    var projection: TrendEngine.Projection {
        TrendEngine.projection(
            trend: trend,
            goalKilograms: goalKilograms,
            asOf: .now,
            calendar: calendar
        )
    }

    /// The headline number: the smoothed trend, not this morning's reading.
    var trendPounds: Double? { trend.last?.pounds }

    var latestEntry: WeightEntry? { sessions.max { $0.date < $1.date } }

    /// The most recent body-fat reading, from whenever it was taken.
    ///
    /// Not "today's", because body fat is measured far less often than weight
    /// — a scale that reports it may be used weekly, or never. The latest
    /// figure is the best estimate of current composition, and the UI says
    /// when it was taken rather than implying it is fresh.
    var latestBodyFatEntry: WeightEntry? {
        sessions.filter { $0.bodyFatPercent != nil }.max { $0.date < $1.date }
    }

    var latestBodyFatPercent: Double? { latestBodyFatEntry?.bodyFatPercent }

    /// The most recent weigh-in that carried anything beyond the weight —
    /// what a smart scale produces and a typed number does not.
    var latestCompositionEntry: WeightEntry? {
        sessions.filter(\.hasComposition).max { $0.date < $1.date }
    }

    /// Whether any weigh-in has ever arrived with composition attached. The
    /// Weight screen uses this to decide between showing a composition card
    /// and saying nothing at all — an empty card would imply the data is
    /// coming, and for a scale that only reports weight it never is.
    var hasAnyComposition: Bool { entries.contains(where: \.hasComposition) }

    /// Red, amber or green for the Home tile — read off the same projection
    /// the Weight screen prints in words, so the two cannot disagree.
    var standing: GoalStanding { GoalStanding.standing(for: projection) }

    /// BMI for a weigh-in: the scale's own figure if it sent one, otherwise
    /// worked out from weight and the height on file. `nil` when neither is
    /// available, rather than a number standing in for a missing height.
    func bodyMassIndex(for entry: WeightEntry) -> (value: Double, isMeasured: Bool)? {
        if let measured = entry.bodyMassIndex { return (measured, true) }
        guard let derived = BodyComposition.bodyMassIndex(
            weightKilograms: entry.kilograms, heightMeters: heightMeters
        ) else { return nil }
        return (derived, false)
    }

    /// How the weight goal and the body-fat goal relate at the current
    /// composition. `.noBodyFatRecorded` whenever either is missing.
    var goalRelationship: BodyComposition.GoalRelationship {
        guard let current = trend.last?.kilograms, let goalFat = goalBodyFatPercent else {
            return .noBodyFatRecorded
        }
        return BodyComposition.relationship(
            currentWeightKilograms: current,
            currentBodyFatPercent: latestBodyFatPercent,
            goalWeightKilograms: goalKilograms,
            goalBodyFatPercent: goalFat
        )
    }

    var thisWeek: WeeklyAverage? { weeklyAverages.last }

    // MARK: - Mutation

    func record(pounds: Double, on date: Date = .now, bodyFatPercent: Double? = nil) {
        let entry = WeightEntry.fromPounds(pounds, date: date, bodyFatPercent: bodyFatPercent)
        // A real weigh-in and the sample set are never stored together.
        dropSampleEntries()
        entries.append(entry)
        entries.sort { $0.date < $1.date }
        save()

        // Health is a mirror. The weigh-in is already saved locally above, so
        // a failure here loses nothing — it is reported and the morning still
        // counts.
        guard let health else { return }
        healthWriteError = nil
        Task { [weak self] in
            do {
                try await health.save(entry: entry)
            } catch {
                self?.healthWriteError = error.localizedDescription
            }
        }
    }

    func delete(_ entry: WeightEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    /// Replaces the weigh-ins with a merged set after an import, and
    /// writes them straight out — a restore that is still only in memory
    /// when the app is force-quit has restored nothing.
    func restore(entries newEntries: [WeightEntry]) {
        isShowingSampleEntries = false
        entries = newEntries
        save()
    }

    /// Empties the local store. Apple Health is untouched — it is a separate
    /// record, and the next sync reads back whatever it holds.
    func deleteAll() {
        isShowingSampleEntries = false
        entries = []
        save()
    }

    // MARK: - Persistence

    static var defaultFileURL: URL? {
        try? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask,
                 appropriateFor: nil, create: true)
            .appendingPathComponent("weight-entries.json")
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stored = (try? decoder.decode([StoredEntry].self, from: data))?
            .map(\.entry)
            .sorted { $0.date < $1.date } ?? []

        // A file written before the sample-data fix can hold invented
        // mornings. They are identifiable — see `SampleWeighIn` — and they
        // are not a cosmetic problem: thirty-eight of them five pounds below
        // the real weight drag the trend by four, which is the whole number
        // this app exists to get right. Cleared once, here, and written back
        // so it does not have to happen again.
        let cleaned = SampleWeighIn.purge(stored, calendar: calendar)
        entries = cleaned
        if cleaned.count < stored.count {
            purgedSampleCount = stored.count - cleaned.count
            save()
        }
    }

    private func save() {
        // The second half of this guard is the one that matters: sample data
        // must never reach the file. See `isShowingSampleEntries`.
        guard let fileURL, !isShowingSampleEntries else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(entries.map(StoredEntry.init)) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// `WeightEntry` stays free of Codable so the storage format can change
    /// without the domain type following it around.
    private struct StoredEntry: Codable {
        let id: UUID
        let date: Date
        let kilograms: Double
        let bodyFatPercent: Double?
        /// Added after the first release, so optional on the way in as well
        /// as out: a file written by the earlier version decodes with these
        /// absent rather than failing.
        let leanKilograms: Double?
        let bodyMassIndex: Double?

        init(_ entry: WeightEntry) {
            id = entry.id
            date = entry.date
            kilograms = entry.kilograms
            bodyFatPercent = entry.bodyFatPercent
            leanKilograms = entry.leanKilograms
            bodyMassIndex = entry.bodyMassIndex
        }

        var entry: WeightEntry {
            WeightEntry(
                id: id,
                date: date,
                kilograms: kilograms,
                bodyFatPercent: bodyFatPercent,
                leanKilograms: leanKilograms,
                bodyMassIndex: bodyMassIndex
            )
        }
    }

    // MARK: - Sample data

    /// Six weeks of plausible weigh-ins so the screen has something to show
    /// before the first real morning. Noisy on purpose — a clean line would
    /// make the smoothing look like it was doing nothing.
    static func sampleEntries() -> [WeightEntry] {
        var generator = SeededGenerator(seed: 20_261_120)
        let cal = Calendar.current
        return (0..<42).compactMap { dayOffset -> WeightEntry? in
            // Skip the odd day, the way real logging actually goes.
            guard Int.random(in: 0..<10, using: &generator) > 0 else { return nil }
            let date = cal.date(byAdding: .day, value: -(41 - dayOffset), to: .now)!
            let trend = 180.0 - Double(dayOffset) * 0.16
            let noise = Double.random(in: -1.2...1.2, using: &generator)
            return WeightEntry.fromPounds(trend + noise, date: date)
        }
    }

    /// Deterministic noise: the sample data looks the same on every launch, so
    /// a screenshot taken today matches one taken tomorrow.
    private struct SeededGenerator: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed &* 6_364_136_223_846_793_005 &+ 1 }
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }
}

import Foundation

/// Reading an export back in without creating a second copy of everything.
///
/// An import is almost never into an empty app. The likely moments are a new
/// phone, a reinstall after the app was deleted, or a nervous person
/// importing the same zip twice to be sure it worked. All three have to end
/// with one copy of each record.
///
/// Identity comes first: every exported record carries the `UUID` it was
/// stored under, so a re-import of the same file recognises itself exactly.
/// Content is the fallback, for records that came back by another road — a
/// weigh-in already re-read from Apple Health has a different identifier and
/// is still the same morning on the scale.
enum ImportMerge {

    struct Report: Equatable, Sendable {
        var weighInsAdded = 0
        var weighInsAlreadyHere = 0
        var mealsAdded = 0
        var mealsAlreadyHere = 0
        var measurementsAdded = 0
        var measurementsAlreadyHere = 0
        var photosAdded = 0
        var photosAlreadyHere = 0
        var goalsRestored = false

        var added: Int { weighInsAdded + mealsAdded + measurementsAdded + photosAdded }
        var alreadyHere: Int {
            weighInsAlreadyHere + mealsAlreadyHere + measurementsAlreadyHere + photosAlreadyHere
        }
        var isEmpty: Bool { added == 0 && alreadyHere == 0 && !goalsRestored }
    }

    // MARK: - Weigh-ins

    static func weighIns(
        existing: [WeightEntry],
        imported: [WeightEntry],
        calendar: Calendar
    ) -> (entries: [WeightEntry], added: Int, alreadyHere: Int) {
        var result = existing
        var ids = Set(existing.map(\.id))
        // The same rule a sync uses: same day, same weight to 100 g.
        var fingerprints = Set(existing.map { BodyMetrics.fingerprint($0, calendar: calendar) })
        var added = 0
        var skipped = 0

        for entry in imported {
            let fingerprint = BodyMetrics.fingerprint(entry, calendar: calendar)
            guard !ids.contains(entry.id), !fingerprints.contains(fingerprint) else {
                skipped += 1
                continue
            }
            ids.insert(entry.id)
            fingerprints.insert(fingerprint)
            result.append(entry)
            added += 1
        }
        if added > 0 { result.sort { $0.date < $1.date } }
        return (result, added, skipped)
    }

    // MARK: - Food

    static func meals(
        existing: [FoodEntry],
        imported: [FoodEntry]
    ) -> (entries: [FoodEntry], added: Int, alreadyHere: Int) {
        var result = existing
        var ids = Set(existing.map(\.id))
        // A meal read out of Apple Health keeps that sample's identifier, so
        // an import after a re-sync recognises it even though the local row
        // was created separately.
        var healthIDs = Set(existing.compactMap(\.healthIdentifier))
        var shapes = Set(existing.map(shape))
        var added = 0
        var skipped = 0

        for entry in imported {
            let isKnown = ids.contains(entry.id)
                || entry.healthIdentifier.map { healthIDs.contains($0) } == true
                || shapes.contains(shape(entry))
            guard !isKnown else {
                skipped += 1
                continue
            }
            ids.insert(entry.id)
            if let health = entry.healthIdentifier { healthIDs.insert(health) }
            shapes.insert(shape(entry))
            result.append(entry)
            added += 1
        }
        if added > 0 { result.sort { $0.date < $1.date } }
        return (result, added, skipped)
    }

    /// Same instant, same name, same calories: the same thing eaten.
    private static func shape(_ entry: FoodEntry) -> String {
        "\(Int(entry.date.timeIntervalSince1970))|\(entry.name)|\(Int(entry.kilocalories))"
    }

    // MARK: - Measurements

    static func measurements(
        existing: [BodyMeasurement],
        imported: [BodyMeasurement],
        calendar: Calendar
    ) -> (measurements: [BodyMeasurement], added: Int, alreadyHere: Int) {
        var result = existing
        var ids = Set(existing.map(\.id))
        var shapes = Set(existing.map { shape($0, calendar: calendar) })
        var added = 0
        var skipped = 0

        for measurement in imported {
            let key = shape(measurement, calendar: calendar)
            guard !ids.contains(measurement.id), !shapes.contains(key) else {
                skipped += 1
                continue
            }
            ids.insert(measurement.id)
            shapes.insert(key)
            result.append(measurement)
            added += 1
        }
        if added > 0 { result.sort { $0.date < $1.date } }
        return (result, added, skipped)
    }

    private static func shape(_ measurement: BodyMeasurement, calendar: Calendar) -> String {
        let day = Int(calendar.startOfDay(for: measurement.date).timeIntervalSince1970)
        return "\(day)|\(measurement.site.rawValue)|\((measurement.centimetres * 10).rounded())"
    }

    // MARK: - Photographs

    /// Photographs are matched on identifier and then on file name, which is
    /// a UUID the app minted when the picture was first saved — so the same
    /// photograph imported twice stays one photograph, and two pictures
    /// taken in the same minute stay two.
    static func photos(
        existing: [ProgressPhoto],
        imported: [ProgressPhoto]
    ) -> (photos: [ProgressPhoto], toAdd: [ProgressPhoto], alreadyHere: Int) {
        var ids = Set(existing.map(\.id))
        var names = Set(existing.map(\.filename))
        var toAdd: [ProgressPhoto] = []
        var skipped = 0

        for photo in imported {
            guard !ids.contains(photo.id), !names.contains(photo.filename) else {
                skipped += 1
                continue
            }
            ids.insert(photo.id)
            names.insert(photo.filename)
            toAdd.append(photo)
        }
        let merged = (existing + toAdd).sorted { $0.date < $1.date }
        return (merged, toAdd, skipped)
    }

    // MARK: - Goals

    /// Whether an import should restore the goals it is carrying.
    ///
    /// Only into an app that has nothing — a genuine restore. Otherwise a
    /// six-month-old zip would quietly reset a target somebody moved last
    /// week, and a goal silently changing underneath you is worse than a
    /// goal you have to retype.
    static func shouldRestoreGoals(existingWeighIns: Int, existingMeals: Int) -> Bool {
        existingWeighIns == 0 && existingMeals == 0
    }
}

import Foundation

/// Reads an export back into the app.
///
/// Takes either the zip or the `verus-export.json` inside it. The zip is the
/// one that carries photographs; the bare JSON is there because somebody
/// will unzip on a laptop, keep the file that obviously holds the records,
/// and try that — and refusing it on a technicality would be the app being
/// difficult for no reason.
@MainActor
enum ImportReader {

    enum ImportError: LocalizedError {
        case noArchiveInside
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .noArchiveInside:
                "That zip does not contain a verus-export.json, so it is not a Verus export."
            case .unreadable(let detail):
                detail
            }
        }
    }

    /// Merges an export at `url` into the stores and says what happened.
    static func restore(
        from url: URL,
        weight: WeightStore,
        activity: ActivityStore,
        progress: ProgressStore,
        food: FoodStore
    ) throws -> ImportMerge.Report {
        // A file handed over by the document picker lives outside the app's
        // sandbox and has to be unlocked before it can be opened at all.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let (archive, photoBytes) = try read(url)
        return apply(
            archive, photoBytes: photoBytes,
            weight: weight, activity: activity, progress: progress, food: food
        )
    }

    // MARK: - Reading

    private static func read(_ url: URL) throws -> (DataExport.Archive, [String: Data]) {
        if url.pathExtension.lowercased() == "json" {
            do {
                return (try DataExport.decode(Data(contentsOf: url)), [:])
            } catch {
                throw ImportError.unreadable("That JSON file is not a Verus export.")
            }
        }

        let entries: [ZipReader.Entry]
        do {
            entries = try ZipReader.entries(of: url)
        } catch {
            throw ImportError.unreadable(
                (error as? LocalizedError)?.errorDescription ?? "That file could not be opened."
            )
        }

        guard let record = entries.first(where: { $0.path.hasSuffix("verus-export.json") }) else {
            throw ImportError.noArchiveInside
        }
        let archive: DataExport.Archive
        do {
            archive = try DataExport.decode(record.data)
        } catch {
            throw ImportError.unreadable("The records inside that zip could not be read.")
        }

        // Photographs are matched by file name rather than by full path,
        // because the folder inside the zip is named after the day it was
        // exported and nothing should depend on that.
        var photos: [String: Data] = [:]
        for entry in entries {
            let name = (entry.path as NSString).lastPathComponent
            guard name != "verus-export.json", !name.isEmpty else { continue }
            photos[name] = entry.data
        }
        return (archive, photos)
    }

    // MARK: - Applying

    private static func apply(
        _ archive: DataExport.Archive,
        photoBytes: [String: Data],
        weight: WeightStore,
        activity: ActivityStore,
        progress: ProgressStore,
        food: FoodStore
    ) -> ImportMerge.Report {
        var report = ImportMerge.Report()

        // Goals before the records, so the decision is made against what was
        // here beforehand rather than against what the import just added.
        report.goalsRestored = ImportMerge.shouldRestoreGoals(
            existingWeighIns: weight.entries.count, existingMeals: food.entries.count
        )

        let weighIns = ImportMerge.weighIns(
            existing: weight.entries,
            imported: DataExport.weighIns(from: archive),
            calendar: weight.calendar
        )
        report.weighInsAdded = weighIns.added
        report.weighInsAlreadyHere = weighIns.alreadyHere
        if weighIns.added > 0 { weight.restore(entries: weighIns.entries) }

        let meals = ImportMerge.meals(
            existing: food.entries, imported: DataExport.meals(from: archive)
        )
        report.mealsAdded = meals.added
        report.mealsAlreadyHere = meals.alreadyHere
        if meals.added > 0 { food.restore(entries: meals.entries) }

        let measurements = ImportMerge.measurements(
            existing: progress.measurements,
            imported: DataExport.measurements(from: archive),
            calendar: progress.calendar
        )
        report.measurementsAdded = measurements.added
        report.measurementsAlreadyHere = measurements.alreadyHere
        if measurements.added > 0 { progress.restore(measurements: measurements.measurements) }

        let photos = ImportMerge.photos(
            existing: progress.photos, imported: DataExport.photos(from: archive)
        )
        report.photosAlreadyHere = photos.alreadyHere
        for photo in photos.toAdd {
            // A listed photograph whose file did not travel is skipped
            // rather than recorded as a row pointing at nothing.
            guard let data = photoBytes[photo.filename] else { continue }
            if progress.restore(photo: photo, data: data) { report.photosAdded += 1 }
        }

        if report.goalsRestored {
            weight.goalKilograms = archive.goals.weightKilograms
            weight.goalBodyFatPercent = archive.goals.bodyFatPercent
            activity.dailyStepGoal = archive.goals.dailySteps
            activity.dailyActiveEnergyGoal = archive.goals.dailyActiveKilocalories
        }
        return report
    }

    // MARK: - Saying what happened

    /// Pure formatting, so it needs no actor — and can be tested without
    /// standing up the main one.
    nonisolated static func summary(_ report: ImportMerge.Report) -> String {
        guard !report.isEmpty else { return "That export was empty." }

        var parts: [String] = []
        func line(_ count: Int, _ one: String, _ many: String) {
            guard count > 0 else { return }
            parts.append("\(count) \(count == 1 ? one : many)")
        }
        line(report.weighInsAdded, "weigh-in", "weigh-ins")
        line(report.mealsAdded, "logged item", "logged items")
        line(report.measurementsAdded, "measurement", "measurements")
        line(report.photosAdded, "photograph", "photographs")

        var sentence = parts.isEmpty
            ? "Nothing new — it was all already here."
            : "Added " + parts.joined(separator: ", ") + "."
        if report.alreadyHere > 0 && !parts.isEmpty {
            sentence += " \(report.alreadyHere) were already here."
        }
        if report.goalsRestored {
            sentence += " Your goals were restored too."
        }
        return sentence
    }
}

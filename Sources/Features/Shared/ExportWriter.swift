import Foundation

/// Builds the export folder and zips it.
///
/// The zip comes from `NSFileCoordinator` reading the folder with
/// `.forUploading`, which is the only archiver on iOS that needs no
/// dependency. It hands back a temporary file that is deleted the moment the
/// coordination block returns, so the copy out of it is not optional
/// housekeeping — miss it and the share sheet is handed a path to nothing.
@MainActor
enum ExportWriter {

    enum ExportError: LocalizedError {
        case couldNotAssemble(String)

        var errorDescription: String? {
            switch self {
            case .couldNotAssemble(let detail): detail
            }
        }
    }

    /// Writes everything into a dated folder and returns a zip of it.
    ///
    /// - Parameter photosDirectory: where the progress photographs live, so
    ///   they can be copied in beside the records that name them.
    static func makeArchive(
        weight: WeightStore,
        activity: ActivityStore,
        progress: ProgressStore,
        food: FoodStore,
        now: Date = .now
    ) throws -> URL {
        let stamp = folderStamp.string(from: now)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Verus-export-\(stamp)", isDirectory: true)

        // A previous export from the same minute would otherwise merge with
        // this one and quietly ship stale files.
        try? FileManager.default.removeItem(at: root)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw ExportError.couldNotAssemble("Could not make a folder to export into.")
        }

        let archive = DataExport.archive(
            exportedAt: now,
            goals: .init(
                weightKilograms: weight.goalKilograms,
                bodyFatPercent: weight.goalBodyFatPercent,
                dailySteps: activity.dailyStepGoal,
                dailyActiveKilocalories: activity.dailyActiveEnergyGoal,
                heightMeters: weight.heightMeters
            ),
            weighIns: weight.entries,
            meals: food.entries,
            measurements: progress.measurements,
            photos: progress.photos
        )

        try write(DataExport.readme(archive), to: root, named: "README.txt")
        try write(DataExport.weighInsCSV(weight.entries), to: root, named: "weigh-ins.csv")
        try write(DataExport.foodCSV(food.entries), to: root, named: "food.csv")
        try write(DataExport.measurementsCSV(progress.measurements), to: root, named: "measurements.csv")
        try write(DataExport.photosCSV(progress.photos), to: root, named: "photos.csv")

        do {
            let json = try DataExport.encode(archive)
            try json.write(to: root.appendingPathComponent("verus-export.json"))
        } catch {
            throw ExportError.couldNotAssemble("Could not write the records.")
        }

        try copyPhotos(progress, into: root)
        return try zip(root, stamp: stamp)
    }

    // MARK: - Pieces

    private static func write(_ text: String, to root: URL, named name: String) throws {
        do {
            try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        } catch {
            throw ExportError.couldNotAssemble("Could not write \(name).")
        }
    }

    private static func copyPhotos(_ progress: ProgressStore, into root: URL) throws {
        guard !progress.photos.isEmpty else { return }
        let folder = root.appendingPathComponent("photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for photo in progress.photos {
            guard let source = progress.url(for: photo) else { continue }
            // A photograph that cannot be read is skipped rather than
            // failing the whole export: the records are worth having even
            // if one image has gone missing.
            try? FileManager.default.copyItem(
                at: source, to: folder.appendingPathComponent(photo.filename)
            )
        }
    }

    private static func zip(_ folder: URL, stamp: String) throws -> URL {
        var coordinationError: NSError?
        var copyError: Error?
        var result: URL?

        NSFileCoordinator().coordinate(
            readingItemAt: folder, options: [.forUploading], error: &coordinationError
        ) { temporary in
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("Verus-export-\(stamp).zip")
            try? FileManager.default.removeItem(at: destination)
            do {
                // Copied out before this block returns: the file the
                // coordinator provides does not survive it.
                try FileManager.default.copyItem(at: temporary, to: destination)
                result = destination
            } catch {
                copyError = error
            }
        }

        if coordinationError != nil || copyError != nil || result == nil {
            throw ExportError.couldNotAssemble("Could not package the export into a zip.")
        }
        return result!
    }

    private static let folderStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}

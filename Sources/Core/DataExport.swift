import Foundation

/// Everything Verus holds, in formats that outlive Verus.
///
/// The app stores its records as JSON inside its own container, which is
/// included in an iPhone backup and nowhere else. That is fine until the
/// phone is lost between backups, or the app is deleted, or someone decides
/// five months from now that they would rather plot their own weight in a
/// spreadsheet. An export is the difference between data you have and data
/// you merely hold.
///
/// Two formats on purpose. **CSV** opens in Numbers, Excel and every
/// statistics package written since 1980, and a person can read it with
/// their eyes. **JSON** keeps the exact values, the optionals and the
/// identifiers, so it can be read back in without loss. Neither needs Verus
/// to exist.
///
/// Activity is deliberately absent. Steps, energy, sleep and workouts belong
/// to Apple Health, which is their own backup and their own export; copying
/// them here would be claiming custody of somebody else's record. What is
/// exported is what only Verus has.
enum DataExport {

    // MARK: - CSV

    /// A field, quoted if it has to be.
    ///
    /// The whole of CSV's difficulty is here: a comma, a quote or a newline
    /// inside a value will otherwise silently shift every column after it.
    /// Quotes double; everything else travels as written.
    static func csvField(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
        else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func csvRow(_ fields: [String]) -> String {
        fields.map(csvField).joined(separator: ",")
    }

    /// ISO 8601 in the phone's own time zone, so a reading at seven in the
    /// morning in Michigan still says seven when it is opened elsewhere.
    ///
    /// `Date.ISO8601FormatStyle` rather than `ISO8601DateFormatter`: the
    /// formatter is a class with mutable state and cannot be a shared
    /// constant under strict concurrency, and building one per row to get
    /// around that would be silly.
    static let timestampStyle = Date.ISO8601FormatStyle(timeZone: .current)

    static func timestamp(_ date: Date) -> String {
        date.formatted(timestampStyle)
    }

    static func weighInsCSV(_ entries: [WeightEntry]) -> String {
        let header = csvRow([
            "date", "pounds", "kilograms", "body_fat_percent",
            "lean_pounds", "lean_measured", "bmi",
        ])
        let rows = entries.sorted { $0.date < $1.date }.map { entry in
            csvRow([
                timestamp(entry.date),
                String(format: "%.2f", entry.pounds),
                String(format: "%.3f", entry.kilograms),
                entry.bodyFatPercent.map { String(format: "%.1f", $0) } ?? "",
                entry.leanKilograms.map { String(format: "%.2f", $0 * WeightEntry.poundsPerKilogram) } ?? "",
                entry.leanKilograms == nil ? "" : "yes",
                entry.bodyMassIndex.map { String(format: "%.1f", $0) } ?? "",
            ])
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    static func foodCSV(_ entries: [FoodEntry]) -> String {
        let header = csvRow([
            "date", "meal", "name", "kilocalories",
            "protein_g", "carbs_g", "fat_g", "source", "logged_in",
        ])
        let rows = entries.sorted { $0.date < $1.date }.map { entry in
            csvRow([
                timestamp(entry.date),
                entry.meal.rawValue,
                entry.name,
                String(format: "%.0f", entry.kilocalories),
                entry.proteinGrams.map { String(format: "%.1f", $0) } ?? "",
                entry.carbGrams.map { String(format: "%.1f", $0) } ?? "",
                entry.fatGrams.map { String(format: "%.1f", $0) } ?? "",
                entry.source.rawValue,
                entry.externalSourceName ?? "",
            ])
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    static func measurementsCSV(_ measurements: [BodyMeasurement]) -> String {
        let header = csvRow(["date", "site", "inches", "centimetres"])
        let rows = measurements.sorted { $0.date < $1.date }.map { measurement in
            csvRow([
                timestamp(measurement.date),
                measurement.site.rawValue,
                String(format: "%.2f", measurement.inches),
                String(format: "%.2f", measurement.centimetres),
            ])
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    static func photosCSV(_ photos: [ProgressPhoto]) -> String {
        let header = csvRow(["date", "file"])
        let rows = photos.sorted { $0.date < $1.date }.map { photo in
            csvRow([timestamp(photo.date), "photos/" + photo.filename])
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    // MARK: - JSON

    /// The lossless copy. Separate types from the app's own storage on
    /// purpose: an export is a published format, and it should not change
    /// shape every time something internal does.
    struct Archive: Codable, Equatable {
        struct WeighIn: Codable, Equatable {
            let id: UUID
            let date: Date
            let kilograms: Double
            let bodyFatPercent: Double?
            let leanKilograms: Double?
            let bodyMassIndex: Double?
        }

        struct Meal: Codable, Equatable {
            let id: UUID
            let date: Date
            let name: String
            let kilocalories: Double
            let proteinGrams: Double?
            let carbGrams: Double?
            let fatGrams: Double?
            let meal: String
            let source: String
            let loggedIn: String?
            /// Added after the first export; optional so a zip written
            /// before it still decodes.
            let healthIdentifier: UUID?
        }

        struct Measurement: Codable, Equatable {
            let id: UUID
            let date: Date
            let site: String
            let centimetres: Double
        }

        struct Photo: Codable, Equatable {
            let id: UUID
            let date: Date
            let file: String
        }

        struct Goals: Codable, Equatable {
            let weightKilograms: Double
            let bodyFatPercent: Double?
            let dailySteps: Int
            let dailyActiveKilocalories: Int
            let heightMeters: Double?
        }

        let app = "Verus"
        let format = 1
        let exportedAt: Date
        let note: String
        let goals: Goals
        let weighIns: [WeighIn]
        let meals: [Meal]
        let measurements: [Measurement]
        let photos: [Photo]
    }

    static func archive(
        exportedAt: Date,
        goals: Archive.Goals,
        weighIns: [WeightEntry],
        meals: [FoodEntry],
        measurements: [BodyMeasurement],
        photos: [ProgressPhoto]
    ) -> Archive {
        Archive(
            exportedAt: exportedAt,
            note: "Activity — steps, energy, sleep, workouts — is not here. It belongs to Apple Health, which holds and exports its own copy.",
            goals: goals,
            weighIns: weighIns.sorted { $0.date < $1.date }.map {
                .init(
                    id: $0.id, date: $0.date, kilograms: $0.kilograms,
                    bodyFatPercent: $0.bodyFatPercent,
                    leanKilograms: $0.leanKilograms,
                    bodyMassIndex: $0.bodyMassIndex
                )
            },
            meals: meals.sorted { $0.date < $1.date }.map {
                .init(
                    id: $0.id, date: $0.date, name: $0.name,
                    kilocalories: $0.kilocalories,
                    proteinGrams: $0.proteinGrams, carbGrams: $0.carbGrams,
                    fatGrams: $0.fatGrams, meal: $0.meal.rawValue,
                    source: $0.source.rawValue, loggedIn: $0.externalSourceName,
                    healthIdentifier: $0.healthIdentifier
                )
            },
            measurements: measurements.sorted { $0.date < $1.date }.map {
                .init(id: $0.id, date: $0.date, site: $0.site.rawValue, centimetres: $0.centimetres)
            },
            photos: photos.sorted { $0.date < $1.date }.map {
                .init(id: $0.id, date: $0.date, file: "photos/" + $0.filename)
            }
        )
    }

    static func encode(_ archive: Archive) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(archive)
    }

    // MARK: - Reading an archive back

    /// The archive's records as the app's own types.
    ///
    /// Anything unrecognised — a meal source or a measurement site added by
    /// a later version — is dropped rather than guessed at, and the counts
    /// the import reports are of what actually came across.
    static func decode(_ data: Data) throws -> Archive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Archive.self, from: data)
    }

    static func weighIns(from archive: Archive) -> [WeightEntry] {
        archive.weighIns.map {
            WeightEntry(
                id: $0.id, date: $0.date, kilograms: $0.kilograms,
                bodyFatPercent: $0.bodyFatPercent,
                leanKilograms: $0.leanKilograms,
                bodyMassIndex: $0.bodyMassIndex
            )
        }
    }

    static func meals(from archive: Archive) -> [FoodEntry] {
        archive.meals.compactMap { meal in
            guard let when = Meal(rawValue: meal.meal) else { return nil }
            return FoodEntry(
                id: meal.id, date: meal.date, name: meal.name,
                kilocalories: meal.kilocalories,
                proteinGrams: meal.proteinGrams, carbGrams: meal.carbGrams,
                fatGrams: meal.fatGrams, meal: when,
                source: FoodEntry.Source(rawValue: meal.source) ?? .manual,
                healthIdentifier: meal.healthIdentifier,
                externalSourceName: meal.loggedIn
            )
        }
    }

    static func measurements(from archive: Archive) -> [BodyMeasurement] {
        archive.measurements.compactMap { measurement in
            guard let site = MeasurementSite(rawValue: measurement.site) else { return nil }
            return BodyMeasurement(
                id: measurement.id, date: measurement.date,
                site: site, centimetres: measurement.centimetres
            )
        }
    }

    static func photos(from archive: Archive) -> [ProgressPhoto] {
        archive.photos.map {
            ProgressPhoto(
                id: $0.id, date: $0.date,
                // Stored as "photos/<uuid>.jpg"; the app keeps bare names.
                filename: ($0.file as NSString).lastPathComponent
            )
        }
    }

    // MARK: - The note in the folder

    /// Read by a person, a year from now, wondering what this folder is.
    static func readme(_ archive: Archive) -> String {
        let when = DateFormatter()
        when.dateStyle = .long
        when.timeStyle = .short
        return """
        Verus export — \(when.string(from: archive.exportedAt))

        WHAT IS HERE

          verus-export.json   every record, exactly as the app holds it
          weigh-ins.csv       \(archive.weighIns.count) weigh-ins
          food.csv            \(archive.meals.count) logged items
          measurements.csv    \(archive.measurements.count) tape measurements
          photos.csv          \(archive.photos.count) progress photographs, listed
          photos/             the photographs themselves

        The CSVs open in Numbers, Excel or anything else that reads a
        spreadsheet. The JSON is the lossless copy: same values, same
        identifiers, nothing rounded for display.

        WHAT IS NOT HERE

        Steps, distance, energy, sleep, workouts. Those are Apple Health's
        records rather than Verus's — Health keeps and exports its own copy,
        and duplicating them here would mean claiming custody of someone
        else's data. This folder holds what only Verus has.

        UNITS

        Weights are kilograms in the JSON and both pounds and kilograms in
        the CSV. Measurements are centimetres and inches. Dates are ISO 8601
        with the time zone offset, so a seven-in-the-morning weigh-in still
        reads as seven in the morning wherever it is opened.

        Verus reads this folder back in — Settings, Your data, Import —
        and merges rather than replaces, so importing the same export twice
        leaves one copy of everything. Hand it either this folder's zip or
        the verus-export.json inside it; the zip is the one that carries the
        photographs.
        """
    }
}

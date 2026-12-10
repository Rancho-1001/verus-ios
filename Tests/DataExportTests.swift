import Foundation
import Testing

@testable import Verus

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Detroit")!
    return c
}()

private func at(_ day: Int, _ hour: Int = 7) -> Date {
    DateComponents(
        calendar: cal, timeZone: cal.timeZone,
        year: 2026, month: 12, day: day, hour: hour
    ).date!
}

@Suite("Export")
struct DataExportTests {

    // MARK: - CSV, where the damage happens

    @Test("a comma in a food name does not shift every column after it")
    func commaIsQuoted() {
        #expect(DataExport.csvField("Rice, beans and plantain") == "\"Rice, beans and plantain\"")
    }

    @Test("a quote inside a value is doubled, not dropped")
    func quoteIsEscaped() {
        #expect(DataExport.csvField("6\" sub") == "\"6\"\" sub\"")
    }

    @Test("a newline inside a value keeps the row intact")
    func newlineIsQuoted() {
        #expect(DataExport.csvField("line one\nline two") == "\"line one\nline two\"")
    }

    @Test("an ordinary value travels as written")
    func plainFieldIsUntouched() {
        #expect(DataExport.csvField("Oats") == "Oats")
        #expect(DataExport.csvField("") == "")
    }

    @Test("a nasty name survives a full round trip through the row")
    func rowWithNastyName() throws {
        let entry = FoodEntry(
            date: at(3, 13), name: "Jollof, \"party\" style", kilocalories: 640, meal: .lunch
        )
        let csv = DataExport.foodCSV([entry])
        let dataRow = try #require(csv.split(separator: "\n").dropFirst().first)
        // The name is one field: two quotes doubled, the comma inside.
        #expect(dataRow.contains("\"Jollof, \"\"party\"\" style\""))
        // And the columns after it are still where they belong.
        #expect(dataRow.hasSuffix(",640,,,,manual,"))
    }

    // MARK: - Contents

    @Test("every weigh-in is a row, oldest first, with a header")
    func weighInsCSV() {
        let entries = [
            WeightEntry.fromPounds(179.4, date: at(5), bodyFatPercent: 25.1),
            WeightEntry.fromPounds(181.0, date: at(1)),
        ]
        let lines = DataExport.weighInsCSV(entries).split(separator: "\n")
        #expect(lines.count == 3)
        #expect(lines[0].hasPrefix("date,pounds,kilograms,body_fat_percent"))
        #expect(lines[1].contains("181.00"))   // the first of December leads
        #expect(lines[2].contains("179.40"))
        #expect(lines[2].contains("25.1"))
    }

    @Test("an empty log exports a header and nothing else, not an empty file")
    func emptyStillHasHeader() {
        let csv = DataExport.weighInsCSV([])
        #expect(csv.split(separator: "\n").count == 1)
        #expect(csv.hasPrefix("date,pounds"))
    }

    @Test("a missing body fat is an empty column, never a zero")
    func absenceIsEmptyNotZero() throws {
        let csv = DataExport.weighInsCSV([WeightEntry.fromPounds(180, date: at(2))])
        let row = try #require(csv.split(separator: "\n").last)
        // Four trailing empties: fat, lean, measured, bmi. A zero in any of
        // them would be a measurement nobody took.
        #expect(row.hasSuffix(",,,,"))
    }

    @Test("the archive keeps the exact values and reads back in")
    func archiveRoundTrips() throws {
        let archive = DataExport.archive(
            exportedAt: at(10, 15),
            goals: .init(
                weightKilograms: 68.04, bodyFatPercent: 10,
                dailySteps: 15_000, dailyActiveKilocalories: 500,
                heightMeters: 1.78
            ),
            weighIns: [WeightEntry.fromPounds(179.4, date: at(5), bodyFatPercent: 25.1)],
            meals: [FoodEntry(date: at(5, 13), name: "Lunch", kilocalories: 640, meal: .lunch)],
            measurements: [BodyMeasurement.fromInches(34, date: at(5), site: .waist)],
            photos: [ProgressPhoto(date: at(5), filename: "abc.jpg")]
        )

        let data = try DataExport.encode(archive)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let read = try decoder.decode(DataExport.Archive.self, from: data)

        #expect(read == archive)
        #expect(read.weighIns.first?.bodyFatPercent == 25.1)
        #expect(read.photos.first?.file == "photos/abc.jpg")
        #expect(read.goals.heightMeters == 1.78)
        // Identifiers survive, so a future import can tell a re-export of
        // the same weigh-in from a second one.
        #expect(read.weighIns.first?.id == archive.weighIns.first?.id)
    }

    @Test("the archive says what it is not carrying")
    func archiveNamesWhatIsMissing() {
        let archive = DataExport.archive(
            exportedAt: at(10),
            goals: .init(
                weightKilograms: 68, bodyFatPercent: nil,
                dailySteps: 15_000, dailyActiveKilocalories: 500, heightMeters: nil
            ),
            weighIns: [], meals: [], measurements: [], photos: []
        )
        #expect(archive.note.contains("Apple Health"))
        #expect(DataExport.readme(archive).contains("WHAT IS NOT HERE"))
    }

    @Test("the readme counts what is actually in the folder")
    func readmeCounts() {
        let archive = DataExport.archive(
            exportedAt: at(10),
            goals: .init(
                weightKilograms: 68, bodyFatPercent: nil,
                dailySteps: 15_000, dailyActiveKilocalories: 500, heightMeters: nil
            ),
            weighIns: (1...3).map { WeightEntry.fromPounds(180, date: at($0)) },
            meals: [], measurements: [], photos: []
        )
        #expect(DataExport.readme(archive).contains("3 weigh-ins"))
        #expect(DataExport.readme(archive).contains("0 logged items"))
    }

    @Test("timestamps carry the time zone, not a silent conversion to UTC")
    func timestampsKeepTheOffset() {
        // Seven in the morning in Detroit must not read as noon.
        let stamp = DataExport.timestamp(at(5, 7))
        #expect(stamp.contains("2026-12-05"))
        #expect(stamp.contains("07:00"))
    }
}

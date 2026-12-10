import Foundation
import Testing

@testable import Verus

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Detroit")!
    c.firstWeekday = 2
    return c
}()

private func at(_ day: Int, _ hour: Int = 7, _ minute: Int = 0) -> Date {
    DateComponents(
        calendar: cal, timeZone: cal.timeZone,
        year: 2026, month: 12, day: day, hour: hour, minute: minute
    ).date!
}

@Suite("Importing an export")
struct ImportMergeTests {

    // MARK: - The case that matters: importing twice

    @Test("the same export read twice leaves one copy of everything")
    func idempotent() {
        let entries = [
            WeightEntry.fromPounds(179.4, date: at(1), bodyFatPercent: 25.1),
            WeightEntry.fromPounds(178.9, date: at(3)),
        ]
        let first = ImportMerge.weighIns(existing: [], imported: entries, calendar: cal)
        #expect(first.added == 2)

        let second = ImportMerge.weighIns(
            existing: first.entries, imported: entries, calendar: cal
        )
        #expect(second.added == 0)
        #expect(second.alreadyHere == 2)
        #expect(second.entries.count == 2)
    }

    @Test("a weigh-in that came back from Health another way is not duplicated")
    func contentMatchesEvenWithANewIdentifier() {
        // Restore onto a phone that has already re-synced from Apple Health:
        // same morning, same weight, different identifier.
        let fromHealth = [WeightEntry.fromPounds(179.4, date: at(1, 7, 2))]
        let fromExport = [WeightEntry.fromPounds(179.4, date: at(1, 7, 0), bodyFatPercent: 25.1)]

        let merged = ImportMerge.weighIns(
            existing: fromHealth, imported: fromExport, calendar: cal
        )
        #expect(merged.added == 0)
        #expect(merged.entries.count == 1)
    }

    @Test("two genuinely different weigh-ins on one day both survive")
    func sameDayDifferentWeights() {
        let morning = [WeightEntry.fromPounds(179.4, date: at(1, 7))]
        let evening = [WeightEntry.fromPounds(182.6, date: at(1, 21))]
        let merged = ImportMerge.weighIns(existing: morning, imported: evening, calendar: cal)
        #expect(merged.added == 1)
        #expect(merged.entries.count == 2)
    }

    @Test("imported records land in date order among what was already here")
    func sorted() {
        let existing = [WeightEntry.fromPounds(180, date: at(5))]
        let imported = [
            WeightEntry.fromPounds(181, date: at(1)),
            WeightEntry.fromPounds(179, date: at(9)),
        ]
        let merged = ImportMerge.weighIns(existing: existing, imported: imported, calendar: cal)
        let dates = merged.entries.map(\.date)
        #expect(dates == dates.sorted())
    }

    // MARK: - Food

    @Test("a meal already logged is recognised by its Health sample")
    func mealsMatchOnHealthIdentifier() {
        let sample = UUID()
        let existing = [
            FoodEntry(
                date: at(2, 13), name: "Lunch", kilocalories: 640, meal: .lunch,
                source: .appleHealth, healthIdentifier: sample
            )
        ]
        // The export carries a row created locally with a different id but
        // the same Health sample behind it.
        let imported = [
            FoodEntry(
                date: at(2, 13), name: "Lunch", kilocalories: 640, meal: .lunch,
                source: .appleHealth, healthIdentifier: sample
            )
        ]
        let merged = ImportMerge.meals(existing: existing, imported: imported)
        #expect(merged.added == 0)
        #expect(merged.entries.count == 1)
    }

    @Test("two identical snacks an hour apart are two snacks")
    func identicalMealsAtDifferentTimes() {
        let existing = [FoodEntry(date: at(2, 15), name: "Apple", kilocalories: 95, meal: .snack)]
        let imported = [FoodEntry(date: at(2, 16), name: "Apple", kilocalories: 95, meal: .snack)]
        let merged = ImportMerge.meals(existing: existing, imported: imported)
        #expect(merged.added == 1)
    }

    // MARK: - Measurements and photographs

    @Test("the same tape measurement is not recorded twice")
    func measurementsDedupe() {
        let existing = [BodyMeasurement.fromInches(34, date: at(2, 8), site: .waist)]
        let imported = [BodyMeasurement.fromInches(34, date: at(2, 19), site: .waist)]
        let merged = ImportMerge.measurements(
            existing: existing, imported: imported, calendar: cal
        )
        #expect(merged.added == 0)

        // A different site on the same day is a different measurement.
        let chest = [BodyMeasurement.fromInches(34, date: at(2, 19), site: .chest)]
        #expect(
            ImportMerge.measurements(existing: existing, imported: chest, calendar: cal).added == 1
        )
    }

    @Test("photographs are matched by the file name the app minted")
    func photosDedupe() {
        let existing = [ProgressPhoto(date: at(2), filename: "abc.jpg")]
        let same = [ProgressPhoto(date: at(2), filename: "abc.jpg")]
        let other = [ProgressPhoto(date: at(2), filename: "def.jpg")]

        #expect(ImportMerge.photos(existing: existing, imported: same).toAdd.isEmpty)
        #expect(ImportMerge.photos(existing: existing, imported: same).alreadyHere == 1)
        #expect(ImportMerge.photos(existing: existing, imported: other).toAdd.count == 1)
    }

    // MARK: - Goals

    @Test("goals are restored into an empty app and never over a used one")
    func goalsOnlyOnARealRestore() {
        // A fresh install, restoring: take the goals.
        #expect(ImportMerge.shouldRestoreGoals(existingWeighIns: 0, existingMeals: 0))
        // An app in use: a six-month-old zip must not reset a target that
        // was moved last week.
        #expect(!ImportMerge.shouldRestoreGoals(existingWeighIns: 40, existingMeals: 0))
        #expect(!ImportMerge.shouldRestoreGoals(existingWeighIns: 0, existingMeals: 12))
    }

    // MARK: - What the user is told

    @Test("the summary counts what arrived, and admits when nothing did")
    func summary() {
        var report = ImportMerge.Report()
        report.weighInsAdded = 34
        report.photosAdded = 1
        report.weighInsAlreadyHere = 3
        let text = ImportReader.summary(report)
        #expect(text.contains("34 weigh-ins"))
        #expect(text.contains("1 photograph"))
        #expect(text.contains("3 were already here"))

        var nothingNew = ImportMerge.Report()
        nothingNew.weighInsAlreadyHere = 34
        #expect(ImportReader.summary(nothingNew).contains("already here"))

        #expect(ImportReader.summary(ImportMerge.Report()).contains("empty"))
    }
}

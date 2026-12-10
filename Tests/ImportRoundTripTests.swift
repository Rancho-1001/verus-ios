import Foundation
import Testing

@testable import Verus

/// Export to a real zip and read it back into real stores.
///
/// The unit tests above check the rules; this checks the plumbing between
/// them — the archive encoder, the zip writer iOS ships, the zip reader this
/// app had to write, the decoder, the merge and four stores that persist to
/// disk. Any one of those can be right while the chain is broken.
@MainActor
@Suite("Export and import, end to end")
struct ImportRoundTripTests {

    private static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("roundtrip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Stores that persist to a throwaway folder, with no Health and no
    /// sample data.
    private static func makeStores() throws -> (WeightStore, ActivityStore, ProgressStore, FoodStore) {
        let root = try temporaryDirectory()
        return (
            WeightStore(fileURL: root.appendingPathComponent("weight.json"), health: nil),
            ActivityStore(health: nil, pedometer: nil),
            ProgressStore(root: root.appendingPathComponent("progress"), health: nil),
            FoodStore(fileURL: root.appendingPathComponent("food.json"), health: nil)
        )
    }

    @Test("a filled app exports, and an empty one comes back with everything")
    func fullRoundTrip() throws {
        let (weight, activity, progress, food) = try Self.makeStores()

        weight.record(pounds: 179.4, on: Date(timeIntervalSince1970: 1_796_000_000))
        weight.record(pounds: 178.6, on: Date(timeIntervalSince1970: 1_796_200_000))
        food.add(
            FoodEntry(
                date: Date(timeIntervalSince1970: 1_796_040_000),
                name: "Jollof, \"party\" style",   // the CSV-hostile one
                kilocalories: 640, proteinGrams: 22, meal: .lunch
            )
        )
        progress.record(34, site: .waist, on: Date(timeIntervalSince1970: 1_796_000_000))
        let savedPhoto = progress.restore(
            photo: ProgressPhoto(
                date: Date(timeIntervalSince1970: 1_796_000_000), filename: "shot.jpg"
            ),
            data: Data("not really a jpeg, but bytes are bytes".utf8)
        )
        #expect(savedPhoto)

        weight.goalKilograms = 68.04
        activity.dailyStepGoal = 15_000

        let zip = try ExportWriter.makeArchive(
            weight: weight, activity: activity, progress: progress, food: food
        )
        #expect(FileManager.default.fileExists(atPath: zip.path))

        // A new phone: empty stores, pointed at a different folder.
        let (freshWeight, freshActivity, freshProgress, freshFood) = try Self.makeStores()
        #expect(freshWeight.entries.isEmpty)

        let report = try ImportReader.restore(
            from: zip, weight: freshWeight, activity: freshActivity,
            progress: freshProgress, food: freshFood
        )

        #expect(report.weighInsAdded == 2)
        #expect(report.mealsAdded == 1)
        #expect(report.measurementsAdded == 1)
        #expect(report.photosAdded == 1)
        #expect(report.goalsRestored)

        #expect(freshWeight.entries.count == 2)
        #expect(freshFood.entries.first?.name == "Jollof, \"party\" style")
        #expect(freshFood.entries.first?.proteinGrams == 22)
        #expect(freshProgress.measurements.first?.site == .waist)
        #expect(freshProgress.photos.count == 1)
        #expect(abs(freshWeight.goalKilograms - 68.04) < 0.001)
        #expect(freshActivity.dailyStepGoal == 15_000)

        // The photograph is not just a row: the bytes landed.
        let importedPhoto = try #require(freshProgress.photos.first)
        let restored = try #require(freshProgress.url(for: importedPhoto))
        let bytes = try Data(contentsOf: restored)
        #expect(!bytes.isEmpty)
    }

    @Test("importing the same zip twice changes nothing the second time")
    func importingTwice() throws {
        let (weight, activity, progress, food) = try Self.makeStores()
        weight.record(pounds: 180.0, on: Date(timeIntervalSince1970: 1_796_000_000))
        let zip = try ExportWriter.makeArchive(
            weight: weight, activity: activity, progress: progress, food: food
        )

        let (fresh, freshActivity, freshProgress, freshFood) = try Self.makeStores()
        let first = try ImportReader.restore(
            from: zip, weight: fresh, activity: freshActivity,
            progress: freshProgress, food: freshFood
        )
        #expect(first.weighInsAdded == 1)

        let second = try ImportReader.restore(
            from: zip, weight: fresh, activity: freshActivity,
            progress: freshProgress, food: freshFood
        )
        #expect(second.weighInsAdded == 0)
        #expect(second.weighInsAlreadyHere == 1)
        #expect(fresh.entries.count == 1)
        // Second time into a store that now has records: goals left alone.
        #expect(!second.goalsRestored)
    }

    @Test("a zip that is not a Verus export is refused by name, not by crash")
    func notAVerusExport() throws {
        let folder = try Self.temporaryDirectory()
        try Data("hello".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        var result: URL?
        NSFileCoordinator().coordinate(
            readingItemAt: folder, options: [.forUploading], error: nil
        ) { temporary in
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("stranger-\(UUID().uuidString).zip")
            try? FileManager.default.copyItem(at: temporary, to: destination)
            result = destination
        }
        let zip = try #require(result)

        let (weight, activity, progress, food) = try Self.makeStores()
        #expect(throws: (any Error).self) {
            try ImportReader.restore(
                from: zip, weight: weight, activity: activity,
                progress: progress, food: food
            )
        }
        #expect(weight.entries.isEmpty)
    }
}

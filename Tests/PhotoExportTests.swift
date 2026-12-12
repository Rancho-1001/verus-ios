import Foundation
import Testing
@testable import Verus

/// The name a photograph takes on its way out of the app.
@Suite("Naming an exported photo")
struct PhotoExportTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Detroit")!
        return c
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour
        ))!
    }

    @Test("The name carries the app and the day")
    func theName() {
        #expect(
            PhotoExport.name(for: date(2026, 12, 12), calendar: calendar)
                == "Verus 2026-12-12.jpg"
        )
    }

    @Test("Single-digit months and days are padded, so a folder sorts by date")
    func padding() {
        #expect(
            PhotoExport.name(for: date(2027, 1, 5), calendar: calendar)
                == "Verus 2027-01-05.jpg"
        )
        // The point of the padding: sorted as text, these come out in order.
        let names = [
            PhotoExport.name(for: date(2027, 1, 5), calendar: calendar),
            PhotoExport.name(for: date(2026, 12, 12), calendar: calendar),
            PhotoExport.name(for: date(2027, 1, 12), calendar: calendar),
        ]
        #expect(names.sorted() == [
            "Verus 2026-12-12.jpg",
            "Verus 2027-01-05.jpg",
            "Verus 2027-01-12.jpg",
        ])
    }

    @Test("Late in the evening is still that day, not the next one")
    func lateEvening() {
        // A photograph taken at 11pm in Detroit is already tomorrow in UTC.
        // Naming it from the user's own calendar is what keeps the file name
        // matching the date shown on the card.
        #expect(
            PhotoExport.name(for: date(2026, 12, 12, hour: 23), calendar: calendar)
                == "Verus 2026-12-12.jpg"
        )
    }

    @Test("A copy for sharing lands under the readable name, beside no others")
    func temporaryCopy() throws {
        let source = URL.temporaryDirectory
            .appendingPathComponent("source-\(UUID().uuidString).jpg")
        try Data("not really a jpeg".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }

        let first = try PhotoExport.temporaryCopy(of: source, named: "Verus 2026-12-12.jpg")
        let second = try PhotoExport.temporaryCopy(of: source, named: "Verus 2026-12-12.jpg")

        #expect(first.lastPathComponent == "Verus 2026-12-12.jpg")
        #expect(second.lastPathComponent == "Verus 2026-12-12.jpg")
        // Two photographs from the same day must not overwrite each other.
        #expect(first != second)
        #expect(FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))

        PhotoExport.discard(first)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        // Discarding one leaves the other alone.
        #expect(FileManager.default.fileExists(atPath: second.path))
        PhotoExport.discard(second)
    }
}

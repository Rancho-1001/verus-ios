import Foundation
import Observation
import UIKit

/// Progress photographs and body measurements.
///
/// Three decisions about storage, all of them deliberate, because section 9
/// of the concept asks for this to be designed before launch rather than
/// patched after it.
///
/// **Verus never sends the photographs anywhere.** They are written inside
/// the app's own container, not to the shared photo library and not to any
/// server. There is no upload path in this file to go wrong later. A
/// photograph leaves only when the user takes it out themselves, through the
/// share sheet or a copy into their own photo library — see `PhotoExport`.
/// The distinction matters: pictures somebody took of their own body should
/// move only on their say-so, and should still be theirs to keep if they
/// ever stop using this app.
///
/// **They are encrypted while the phone is locked.** Each file is written with
/// `.completeFileProtection`, so the bytes are unreadable until the device is
/// unlocked — the default is weaker, and the default is not good enough for
/// photographs somebody took of their own body.
///
/// **Deleting means deleting.** Removing an entry removes the file, not just
/// the row that points at it. Orphaned images in a container are the thing
/// that makes a "delete my data" promise a lie.
@MainActor
@Observable
final class ProgressStore {

    private(set) var photos: [ProgressPhoto] = []
    private(set) var measurements: [BodyMeasurement] = []
    private(set) var lastError: String?

    var calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    private let root: URL?
    /// Small copies for the timeline, keyed by file name. Not the stored
    /// photographs themselves — see `thumbnail(for:)`.
    private var thumbnails: [String: UIImage] = [:]
    private let health: HealthKitService?

    /// How many waist measurements the last sync brought across.
    private(set) var lastWaistImportCount = 0

    init(
        root: URL? = ProgressStore.defaultRoot,
        health: HealthKitService? = HealthKitService.isAvailable ? HealthKitService() : nil
    ) {
        self.root = root
        self.health = health
        createDirectories()
        load()
    }

    // MARK: - Apple Health

    /// Pulls waist measurements recorded elsewhere — a smart tape, the Health
    /// app, a scale that estimates it — into the tape measurements this
    /// screen already keeps.
    ///
    /// Only the waist. Health has no type for a chest or a thigh, so those
    /// stay hand-entered, and nothing here pretends otherwise. Matching is
    /// the same shape as the weigh-in rule: same day and the same figure to a
    /// millimetre is the same measurement, whichever app wrote it.
    @discardableResult
    func syncWaistFromHealth(since: Date? = nil) async -> Int {
        guard let health else { return 0 }
        let start = since
            ?? calendar.date(byAdding: .year, value: -1, to: .now)
            ?? .distantPast
        guard let samples = try? await health.waistSamples(from: start, to: .now),
              !samples.isEmpty
        else {
            lastWaistImportCount = 0
            return 0
        }

        var known = Set(measurements.filter { $0.site == .waist }.map(waistFingerprint))
        var added = 0
        for sample in samples {
            let measurement = BodyMeasurement(
                date: sample.date, site: .waist, centimetres: sample.value
            )
            let key = waistFingerprint(measurement)
            guard !known.contains(key) else { continue }
            known.insert(key)
            measurements.append(measurement)
            added += 1
        }

        if added > 0 {
            measurements.sort { $0.date < $1.date }
            save()
        }
        lastWaistImportCount = added
        return added
    }

    private func waistFingerprint(_ measurement: BodyMeasurement) -> String {
        let day = calendar.startOfDay(for: measurement.date).timeIntervalSince1970
        return "\(Int(day))|\((measurement.centimetres * 10).rounded())"
    }

    // MARK: - Locations

    static var defaultRoot: URL? {
        try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        .appendingPathComponent("Progress", isDirectory: true)
    }

    private var photosDirectory: URL? {
        root?.appendingPathComponent("Photos", isDirectory: true)
    }

    private var indexURL: URL? {
        root?.appendingPathComponent("index.json")
    }

    private func createDirectories() {
        guard let photosDirectory else { return }
        try? FileManager.default.createDirectory(
            at: photosDirectory, withIntermediateDirectories: true
        )
    }

    func url(for photo: ProgressPhoto) -> URL? {
        photosDirectory?.appendingPathComponent(photo.filename)
    }

    // MARK: - Timeline

    func timeline(trend: [TrendPoint]) -> [ProgressMoment] {
        ProgressTimeline.build(
            photos: photos, measurements: measurements, trend: trend, calendar: calendar
        )
    }

    var latestMeasurements: [BodyMeasurement] {
        ProgressTimeline.latestMeasurements(from: measurements)
    }

    func change(for site: MeasurementSite) -> Double? {
        ProgressTimeline.change(for: site, in: measurements)
    }

    // MARK: - Photos

    /// The longest edge a stored photograph keeps.
    ///
    /// 1600 points is sharp on every current iPhone at full width and about a
    /// tenth the bytes of an original. A timeline of fifty untouched camera
    /// photographs is hundreds of megabytes, and nothing on screen is better
    /// for it.
    private static let maxDimension: CGFloat = 1_600

    @discardableResult
    func addPhoto(_ image: UIImage, on date: Date = .now) -> ProgressPhoto? {
        guard let photosDirectory else { return nil }

        let scaled = Self.downscaled(image, maxDimension: Self.maxDimension)
        guard let data = scaled.jpegData(compressionQuality: 0.82) else {
            lastError = "Could not encode that photograph."
            return nil
        }

        let photo = ProgressPhoto(date: date, filename: "\(UUID().uuidString).jpg")
        let destination = photosDirectory.appendingPathComponent(photo.filename)

        do {
            try data.write(to: destination, options: [.atomic, .completeFileProtection])
        } catch {
            lastError = "Could not save that photograph: \(error.localizedDescription)"
            return nil
        }

        photos.append(photo)
        photos.sort { $0.date < $1.date }
        thumbnails[photo.filename] = Self.downscaled(
            scaled, maxDimension: Self.thumbnailDimension
        )
        save()
        lastError = nil
        return photo
    }

    /// The longest edge of a cached thumbnail.
    ///
    /// The timeline draws a day's photographs about a hundred points wide,
    /// which is a little over three hundred pixels on a current iPhone, so
    /// 400 is sharp there with room to spare.
    private static let thumbnailDimension: CGFloat = 400

    /// A small copy, for drawing the timeline.
    ///
    /// Kept apart from `image(for:)` because the two want opposite things. A
    /// stored photograph decodes to about seven megabytes in memory however
    /// few bytes it is on disk, and the timeline can now have thirty of them
    /// on screen in a single day's card — two hundred megabytes of pictures
    /// a hundred points wide. These are about four hundred kilobytes each.
    func thumbnail(for photo: ProgressPhoto) -> UIImage? {
        if let cached = thumbnails[photo.filename] { return cached }
        guard let full = image(for: photo) else { return nil }
        let small = Self.downscaled(full, maxDimension: Self.thumbnailDimension)
        thumbnails[photo.filename] = small
        return small
    }

    /// The photograph at full stored size, read fresh each time.
    ///
    /// Deliberately not cached: the only thing that asks for one is the
    /// full-screen viewer, which shows a single photograph at a time, and
    /// holding every one somebody has tapped through is how a photo app
    /// gets itself killed for using too much memory. Reading half a
    /// megabyte back off the disk is not worth avoiding.
    func image(for photo: ProgressPhoto) -> UIImage? {
        guard let url = url(for: photo),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return UIImage(data: data)
    }

    /// Removes the record *and* the file behind it.
    func delete(_ photo: ProgressPhoto) {
        if let url = url(for: photo) {
            try? FileManager.default.removeItem(at: url)
        }
        thumbnails[photo.filename] = nil
        photos.removeAll { $0.id == photo.id }
        save()
    }

    /// Shrinks a photograph so the longest edge is `maxDimension` *pixels*.
    ///
    /// The renderer's scale is pinned to 1 on purpose. Left to itself it
    /// takes the screen's — three on every current iPhone — so asking for
    /// 1600 handed back a 4800-pixel image: nine times the pixels and, in
    /// practice, a 4.8 MB file where half a megabyte was meant. It was
    /// invisible because the picture looked right; the only thing wrong was
    /// how much of the phone it quietly ate, which is exactly the kind of
    /// bug that only shows up once somebody has fifty of them.
    static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let pixels = CGSize(
            width: image.size.width * image.scale,
            height: image.size.height * image.scale
        )
        let longest = max(pixels.width, pixels.height)
        guard longest > maxDimension else { return image }
        let ratio = maxDimension / longest
        let size = CGSize(width: pixels.width * ratio, height: pixels.height * ratio)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - Measurements

    func record(_ inches: Double, site: MeasurementSite, on date: Date = .now) {
        measurements.append(.fromInches(inches, date: date, site: site))
        measurements.sort { $0.date < $1.date }
        save()
    }

    /// Replaces the measurements with a merged set after an import.
    func restore(measurements newMeasurements: [BodyMeasurement]) {
        measurements = newMeasurements
        save()
    }

    /// Writes an imported photograph back into the photos folder and
    /// records it.
    ///
    /// The bytes come from the export rather than from a `UIImage`, so this
    /// does not downscale or re-encode: the file that was exported is the
    /// file that lands, which keeps a restore lossless and keeps a second
    /// round of JPEG artefacts off somebody's progress photographs.
    @discardableResult
    func restore(photo: ProgressPhoto, data: Data) -> Bool {
        guard let photosDirectory else { return false }
        let destination = photosDirectory.appendingPathComponent(photo.filename)
        do {
            try data.write(to: destination, options: [.atomic, .completeFileProtection])
        } catch {
            lastError = "Could not restore a photograph: \(error.localizedDescription)"
            return false
        }
        photos.append(photo)
        photos.sort { $0.date < $1.date }
        save()
        return true
    }

    func delete(_ measurement: BodyMeasurement) {
        measurements.removeAll { $0.id == measurement.id }
        save()
    }

    // MARK: - Persistence

    private struct Index: Codable {
        struct StoredPhoto: Codable {
            let id: UUID
            let date: Date
            let filename: String
        }
        struct StoredMeasurement: Codable {
            let id: UUID
            let date: Date
            let site: MeasurementSite
            let centimetres: Double
        }
        var photos: [StoredPhoto] = []
        var measurements: [StoredMeasurement] = []
    }

    private func load() {
        guard let indexURL, let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let index = try? decoder.decode(Index.self, from: data) else { return }

        // A record whose file has gone is dropped rather than kept as a grey
        // box forever. Files do vanish — a restore from a partial backup, a
        // failed write — and a timeline full of placeholders is worse than a
        // shorter honest one.
        photos = index.photos
            .map { ProgressPhoto(id: $0.id, date: $0.date, filename: $0.filename) }
            .filter { photo in
                guard let url = url(for: photo) else { return false }
                return FileManager.default.fileExists(atPath: url.path)
            }
            .sorted { $0.date < $1.date }

        measurements = index.measurements
            .map { BodyMeasurement(id: $0.id, date: $0.date, site: $0.site, centimetres: $0.centimetres) }
            .sorted { $0.date < $1.date }
    }

    private func save() {
        guard let indexURL else { return }
        let index = Index(
            photos: photos.map { .init(id: $0.id, date: $0.date, filename: $0.filename) },
            measurements: measurements.map {
                .init(id: $0.id, date: $0.date, site: $0.site, centimetres: $0.centimetres)
            }
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(index) else { return }
        try? data.write(to: indexURL, options: [.atomic, .completeFileProtection])
    }
}

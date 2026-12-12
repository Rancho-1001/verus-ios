import Photos
import UIKit

/// Taking a progress photograph out of the app.
///
/// There are two ways out and both of them are the user's own doing: a copy
/// in the phone's photo library, or the share sheet. Verus still sends a
/// photograph nowhere by itself — no upload, no sync, no backup to anything
/// of ours. What changes is that a photograph is no longer trapped: somebody
/// who wants to send a before-and-after to their coach, or keep a copy when
/// they stop using this app, can.
///
/// That is a deliberate trade. A photograph you cannot get out is not really
/// yours, and an app that holds your pictures hostage has made a decision on
/// your behalf that it had no business making.
enum PhotoExport {

    /// The name a photograph takes when it leaves the app.
    ///
    /// Inside the container a photograph is a UUID, which is right for a file
    /// nobody ever sees and wrong for one that lands in Files, an email or
    /// somebody else's phone. Year first so a folder of them sorts by date,
    /// and the app's name in front so it is obvious months later where the
    /// picture came from.
    static func name(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else {
            return "Verus progress photo.jpg"
        }
        return String(format: "Verus %04d-%02d-%02d.jpg", year, month, day)
    }

    /// A copy of the stored file under that readable name.
    ///
    /// The share sheet shows the file's name, so handing it the UUID the app
    /// stores would put `9F3A…-…jpg` in front of whoever receives it. Each
    /// copy goes in a directory of its own so two photographs taken on the
    /// same day cannot collide, and so the whole thing can be removed in one
    /// call when the sheet closes.
    static func temporaryCopy(of source: URL, named name: String) throws -> URL {
        let directory = URL.temporaryDirectory
            .appendingPathComponent("Share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        let destination = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    /// Removes a directory made by `temporaryCopy(of:named:)`.
    static func discard(_ copy: URL) {
        try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
    }

    enum SaveResult: Equatable {
        case saved
        case denied
        case failed(String)
    }

    /// Writes a copy into the phone's photo library.
    ///
    /// Asks for add-only access rather than full access: Verus has no reason
    /// to read somebody's library here, and the narrower permission is the
    /// one the user should be asked for. The library copy is dated when the
    /// photograph was taken rather than now, so it lands in the right place
    /// in their own timeline instead of all of them piling up on today.
    static func saveToLibrary(fileAt url: URL, date: Date) async -> SaveResult {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = date
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: .photo, fileURL: url, options: options)
            }
            return .saved
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

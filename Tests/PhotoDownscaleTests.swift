import Foundation
import Testing
import UIKit
@testable import Verus

/// How big a stored progress photograph actually is.
///
/// Measured in pixels, not points, because the gap between the two is where
/// the bug was: a renderer left on the screen's scale turned a request for
/// 1600 into 4800 and a half-megabyte file into nearly five.
@MainActor
@Suite("Shrinking a stored photo")
struct PhotoDownscaleTests {

    private func image(width: CGFloat, height: CGFloat, scale: CGFloat = 1) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        return UIGraphicsImageRenderer(
            size: CGSize(width: width / scale, height: height / scale), format: format
        ).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: CGSize(width: width, height: height)))
        }
    }

    private func pixels(_ image: UIImage) -> (Int, Int) {
        guard let cg = image.cgImage else { return (0, 0) }
        return (cg.width, cg.height)
    }

    @Test("A big photo comes back at the asked-for number of pixels")
    func longestEdge() {
        let shrunk = ProgressStore.downscaled(image(width: 4000, height: 3000), maxDimension: 1600)
        #expect(pixels(shrunk) == (1600, 1200))
    }

    @Test("Portrait shrinks by its height, which is its longest edge")
    func portrait() {
        let shrunk = ProgressStore.downscaled(image(width: 3000, height: 4000), maxDimension: 1600)
        #expect(pixels(shrunk) == (1200, 1600))
    }

    @Test("A photo already small enough is handed back untouched")
    func alreadySmall() {
        let original = image(width: 900, height: 600)
        let shrunk = ProgressStore.downscaled(original, maxDimension: 1600)
        #expect(pixels(shrunk) == (900, 600))
    }

    /// The regression itself. A `UIImage` at scale 3 measures 1600 *points*
    /// and 4800 pixels; the old code read the points, decided it was already
    /// small enough, and stored all 4800.
    @Test("A retina-scaled photo is measured in pixels, not points")
    func retinaScaled() {
        let shrunk = ProgressStore.downscaled(
            image(width: 4800, height: 3600, scale: 3), maxDimension: 1600
        )
        #expect(pixels(shrunk) == (1600, 1200))
    }

    @Test("Shrinking is what makes the file small enough to keep fifty of")
    func fileSize() throws {
        let shrunk = ProgressStore.downscaled(image(width: 4800, height: 3600), maxDimension: 1600)
        let data = try #require(shrunk.jpegData(compressionQuality: 0.82))
        // A flat colour compresses far better than a photograph, so this is
        // a ceiling check, not a measurement: before the fix the same call
        // encoded nine times as many pixels.
        #expect(data.count < 1_000_000)
    }
}

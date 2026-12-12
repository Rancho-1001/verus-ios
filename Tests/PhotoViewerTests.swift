import Testing
@testable import Verus

@Suite("Paging through progress photos")
struct PhotoViewerTests {
    @Test("the middle of the timeline keeps three photos decoded")
    func middle() {
        let window = PhotoViewer.window(around: 4, count: 10)
        // Current first: the page being looked at is read before its
        // neighbours.
        #expect(window == [4, 3, 5])
    }

    @Test("neither end reaches past the timeline")
    func ends() {
        #expect(PhotoViewer.window(around: 0, count: 10) == [0, 1])
        #expect(PhotoViewer.window(around: 9, count: 10) == [9, 8])
    }

    @Test("a single photo is its own window")
    func lonely() {
        #expect(PhotoViewer.window(around: 0, count: 1) == [0])
    }

    @Test("no photos, and an index that is not there, give nothing")
    func nothing() {
        #expect(PhotoViewer.window(around: 0, count: 0).isEmpty)
        #expect(PhotoViewer.window(around: 10, count: 10).isEmpty)
        #expect(PhotoViewer.window(around: -1, count: 10).isEmpty)
    }

    @Test("deleting lands on the photo that slides into the gap")
    func deleteMiddle() {
        // Five photos, looking at the third. Delete it and the fourth takes
        // its place — same position on screen, so the next swipe still goes
        // the way you expect.
        #expect(PhotoViewer.indexAfterDeleting(2, count: 5) == 2)
    }

    @Test("deleting the last one steps backwards")
    func deleteLast() {
        // There is no next, so the fourth of five becomes the fourth of four.
        #expect(PhotoViewer.indexAfterDeleting(4, count: 5) == 3)
    }

    @Test("deleting the only photo leaves nowhere to go")
    func deleteOnly() {
        #expect(PhotoViewer.indexAfterDeleting(0, count: 1) == nil)
    }

    @Test("deleting the first of two lands on what is left")
    func deleteFirstOfTwo() {
        #expect(PhotoViewer.indexAfterDeleting(0, count: 2) == 0)
        #expect(PhotoViewer.indexAfterDeleting(1, count: 2) == 0)
    }
}

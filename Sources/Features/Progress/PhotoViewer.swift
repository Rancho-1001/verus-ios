/// The two bits of index arithmetic the photo viewer needs, kept apart from
/// the view so they can be tested without a screen.
///
/// Both look obvious and both have an off-by-one waiting in them: the window
/// at either end of the timeline, and where to land when the photograph you
/// were looking at is the one you just deleted.
enum PhotoViewer {
    /// The photographs worth holding decoded: the one on screen and its two
    /// neighbours, the current one first.
    ///
    /// Three is the whole point. A paging viewer over a year of photographs
    /// that decoded every page would be holding hundreds of megabytes before
    /// you had swiped once; one that decoded only the current page would show
    /// an empty frame for the length of a swipe. Three is the smallest number
    /// that makes a swipe in either direction land on a picture.
    ///
    /// Current first so the caller can load in that order — the page being
    /// looked at should sharpen before the ones that are not.
    static func window(around index: Int, count: Int) -> [Int] {
        guard count > 0, (0..<count).contains(index) else { return [] }
        return [index, index - 1, index + 1].filter { (0..<count).contains($0) }
    }

    /// Where to go when the photograph at `index` is deleted.
    ///
    /// `count` is how many there were *before* the deletion. `nil` means that
    /// was the last photograph and there is nothing left to show.
    ///
    /// Deleting keeps the position rather than the photograph: the next one
    /// down the timeline slides up into the same place, which is what the
    /// grid behind the viewer is about to look like too. Deleting the last
    /// one steps backwards instead, because there is no next.
    static func indexAfterDeleting(_ index: Int, count: Int) -> Int? {
        guard count > 1, (0..<count).contains(index) else { return nil }
        return min(index, count - 2)
    }
}

import Foundation

/// Today's step count, from two instruments that disagree on purpose.
///
/// Apple Health holds the merged truth — watch and phone, de-duplicated —
/// but the current day's figure lags, because the writes are batched and the
/// watch syncs when it feels like it. `CMPedometer` reads the phone's own
/// motion counter directly and is live to the second, but it only knows
/// about steps the **phone** took.
///
/// So neither is simply better:
///
/// - Phone in your pocket, watch on the charger → the pedometer is ahead.
/// - Watch on your wrist, phone on the desk → Health is ahead, by all the
///   steps the phone never saw.
///
/// The rule is to take the larger. It cannot invent a number, because both
/// figures are measurements and the answer is always one of them; it cannot
/// lose the watch's steps, because a merged Health figure that is already
/// higher wins; and it ticks up live whenever the phone is the thing moving.
enum LiveSteps {

    /// Today's reading with the live count folded in.
    ///
    /// Returns the Health reading untouched when there is no live count, and
    /// `nil` when Health has nothing at all — a live count alone is not
    /// enough to draw a day with, because the rest of a day (active energy,
    /// resting energy, distance) would have to be reported as zero, and zero
    /// is a claim this app does not make on no evidence.
    static func merge(reading: DailyActivity?, livePhoneSteps: Int?) -> DailyActivity? {
        guard let reading else { return nil }
        guard let live = livePhoneSteps, live > reading.steps else { return reading }
        return reading.withSteps(live)
    }
}

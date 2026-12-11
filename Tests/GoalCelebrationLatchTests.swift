import Foundation
import Testing

@testable import Verus

/// A clean preferences store per test, so one test's claimed day cannot
/// decide another's.
private func scratchDefaults() -> UserDefaults {
    let name = "goal-celebration-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private func calendar(_ zone: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone)!
    return c
}

private func moment(_ cal: Calendar, _ month: Int, _ day: Int, _ hour: Int) -> Date {
    DateComponents(
        calendar: cal, timeZone: cal.timeZone,
        year: 2026, month: month, day: day, hour: hour
    ).date!
}

@Suite("Celebrating once a day")
struct GoalCelebrationLatchTests {
    @Test func theFirstCrossingOfTheDayCelebratesAndTheRestDoNot() {
        let cal = calendar("America/Detroit")
        let latch = GoalCelebrationLatch(calendar: cal, defaults: scratchDefaults())

        #expect(latch.claimToday(at: moment(cal, 12, 11, 14)))
        // The step count keeps climbing all afternoon. None of that is news.
        #expect(!latch.claimToday(at: moment(cal, 12, 11, 15)))
        // Last of all the late evening, which under the GMT key had already
        // rolled into the 12th and celebrated the same day a second time.
        #expect(!latch.claimToday(at: moment(cal, 12, 11, 23)))
    }

    /// The bug this guards: the day was keyed in GMT, so a goal crossed in
    /// the evening west of Greenwich stored tomorrow's date and the real
    /// tomorrow was skipped for matching it.
    @Test func anEveningGoalDoesNotUseUpTheNextDay() {
        let cal = calendar("America/Detroit")
        let latch = GoalCelebrationLatch(calendar: cal, defaults: scratchDefaults())

        // 20:30 in Detroit is already the 12th in GMT.
        #expect(latch.claimToday(at: moment(cal, 12, 11, 20)))
        #expect(latch.claimToday(at: moment(cal, 12, 12, 10)))
    }

    /// East of Greenwich the old code happened to be right: a Tokyo morning
    /// is the previous day in GMT, but consecutive mornings still landed on
    /// consecutive keys. Kept anyway — the behaviour is now stated rather
    /// than lucky, and the next person to reach for a formatter here will
    /// have to break this test to do it.
    @Test func aMorningEastOfGreenwichIsItsOwnDay() {
        let cal = calendar("Asia/Tokyo")
        let latch = GoalCelebrationLatch(calendar: cal, defaults: scratchDefaults())

        #expect(latch.claimToday(at: moment(cal, 12, 11, 7)))
        #expect(latch.claimToday(at: moment(cal, 12, 12, 7)))
    }

    @Test func theKeyIsTheDayThePhoneIsLivingIn() {
        let cal = calendar("America/Detroit")
        let latch = GoalCelebrationLatch(calendar: cal, defaults: scratchDefaults())

        #expect(latch.dayKey(for: moment(cal, 12, 11, 20)) == "2026-12-11")
        #expect(latch.dayKey(for: moment(cal, 1, 9, 6)) == "2026-01-09")
    }

    /// The stored value keeps the shape the shipped build wrote, so a phone
    /// that already celebrated today does not celebrate again on upgrade.
    @Test func anAlreadyClaimedDayIsRecognisedAcrossALaunch() {
        let cal = calendar("America/Detroit")
        let defaults = scratchDefaults()
        defaults.set("2026-12-11", forKey: GoalCelebrationLatch.key)

        let latch = GoalCelebrationLatch(calendar: cal, defaults: defaults)
        #expect(!latch.claimToday(at: moment(cal, 12, 11, 14)))
    }
}

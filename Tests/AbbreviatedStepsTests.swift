import Testing
@testable import Verus

@MainActor
struct AbbreviatedStepsTests {
    @Test func belowAThousandIsWrittenWhole() {
        #expect(MonthCalendarView.abbreviated(0) == "0")
        #expect(MonthCalendarView.abbreviated(999) == "999")
    }

    @Test func thousandsKeepOneDecimalUntilTen() {
        #expect(MonthCalendarView.abbreviated(1_000) == "1.0k")
        #expect(MonthCalendarView.abbreviated(9_949) == "9.9k")
        #expect(MonthCalendarView.abbreviated(12_249) == "12k")
    }

    /// A week's total is six figures and a year's is seven. Before the
    /// millions tier a year came out as "4575k".
    @Test func totalsStayReadableAtEveryPeriodLength() {
        #expect(MonthCalendarView.abbreviated(78_875) == "79k")
        #expect(MonthCalendarView.abbreviated(390_000) == "390k")
        #expect(MonthCalendarView.abbreviated(4_575_000) == "4.6M")
        #expect(MonthCalendarView.abbreviated(12_300_000) == "12M")
    }

    @Test func theMillionBoundaryDoesNotFallThroughToThousands() {
        #expect(MonthCalendarView.abbreviated(999_999) == "1000k")
        #expect(MonthCalendarView.abbreviated(1_000_000) == "1.0M")
    }
}

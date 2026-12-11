import Foundation
import Testing

@testable import Verus

/// Counts how many times anything actually asks the source for days.
private final class CountingSource: ActivitySource, @unchecked Sendable {
    private let inner = SampleActivitySource()
    private(set) var reads = 0
    /// Long enough that a second call starting before the first finishes
    /// is a real overlap and not a race the test wins by luck.
    private let delay: Duration

    init(delay: Duration = .milliseconds(120)) { self.delay = delay }

    func dailyActivity(from start: Date, to end: Date) async throws -> [Date: DailyActivity] {
        reads += 1
        try? await Task.sleep(for: delay)
        return try await inner.dailyActivity(from: start, to: end)
    }

    func workouts(from start: Date, to end: Date) async throws -> [Workout] {
        try await inner.workouts(from: start, to: end)
    }
}

@MainActor
@Suite("Reading the history once")
struct HistoryReadTests {

    private func store(_ source: CountingSource) -> ActivityStore {
        ActivityStore(health: nil, sample: source, usesSampleData: true, pedometer: nil)
    }

    /// The bug this guards: the read took the length as an argument and
    /// never used it, so Week, Month and Year each paid for the same five
    /// years — three spinners for one read's worth of data.
    @Test("one read serves every length")
    func oneReadServesEveryLength() async {
        let source = CountingSource()
        let store = store(source)

        await store.loadHistory()

        #expect(store.hasHistory)
        #expect(!store.periods(.week).isEmpty)
        #expect(!store.periods(.month).isEmpty)
        #expect(!store.periods(.year).isEmpty)
        #expect(source.reads == 1)
    }

    @Test("asking again once it is read does not read again")
    func secondCallIsFree() async {
        let source = CountingSource()
        let store = store(source)

        await store.loadHistory()
        await store.loadHistory()
        await store.loadHistory()

        #expect(source.reads == 1)
    }

    /// The screen asks for it on appearing and the app asks for it at
    /// launch. Both must land on the same read.
    @Test("two askers mid-read wait on the one read")
    func overlappingCallsJoin() async {
        let source = CountingSource()
        let store = store(source)

        async let first: Void = store.loadHistory()
        async let second: Void = store.loadHistory()
        _ = await (first, second)

        #expect(store.hasHistory)
        #expect(source.reads == 1)
    }

    @Test("nothing is claimed before the read happens")
    func notLoadedUpFront() {
        let store = store(CountingSource())
        #expect(!store.hasHistory)
    }
}

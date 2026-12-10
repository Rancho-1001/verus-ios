import CoreMotion
import Foundation

/// The phone's own step counter, read live.
///
/// This is the only thing in the app that does not come through Apple
/// Health, and it is here for one reason: Health's figure for the day you
/// are standing in is batched, so it can sit several minutes behind your
/// legs. `CMPedometer` reads the motion coprocessor directly and updates as
/// you walk.
///
/// It counts the **phone's** steps only — it has never heard of the watch —
/// which is why nothing here decides what to display. `LiveSteps` does that,
/// and it takes whichever instrument is reporting more.
///
/// Two things are worth knowing about the permission. It is Motion &
/// Fitness, not Health: a different prompt, a different switch in Settings,
/// and if system-wide Fitness Tracking is off the phone records no steps at
/// all, for anybody. And `isStepCountingAvailable` is false on the
/// simulator, which is why this degrades to nothing rather than to an error.
final class PedometerService: @unchecked Sendable {

    private let pedometer = CMPedometer()
    private var isUpdating = false

    static var isAvailable: Bool { CMPedometer.isStepCountingAvailable() }

    /// Steps the phone has counted since midnight, as of now.
    func stepsToday(calendar: Calendar) async -> Int? {
        guard Self.isAvailable else { return nil }
        let start = calendar.startOfDay(for: .now)
        return await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: .now) { data, _ in
                continuation.resume(returning: data?.numberOfSteps.intValue)
            }
        }
    }

    /// Starts reporting steps since midnight, every time the count changes.
    ///
    /// The handler arrives on a background queue, so callers hop to the main
    /// actor themselves rather than this type pretending to be isolated.
    func startUpdates(calendar: Calendar, onChange: @escaping @Sendable (Int) -> Void) {
        guard Self.isAvailable, !isUpdating else { return }
        isUpdating = true
        pedometer.startUpdates(from: calendar.startOfDay(for: .now)) { data, _ in
            guard let data else { return }
            onChange(data.numberOfSteps.intValue)
        }
    }

    func stopUpdates() {
        guard isUpdating else { return }
        isUpdating = false
        pedometer.stopUpdates()
    }

    deinit { pedometer.stopUpdates() }
}

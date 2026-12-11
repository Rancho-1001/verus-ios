import SwiftUI
import UIKit

/// The moment today's steps cross the goal: a badge pops in and confetti
/// falls across the whole screen, then it all clears itself away.
///
/// It fires once a day. The step count keeps ticking past the goal all
/// evening, and a celebration that re-ran on every update would turn the
/// one good moment into noise. The day it last fired is remembered, so
/// relaunching the app does not celebrate the same day twice either.
struct GoalCelebrationModifier: ViewModifier {
    let activity: ActivityStore

    @State private var isCelebrating = false

    private var hitGoal: Bool {
        guard let steps = activity.today?.steps, activity.dailyStepGoal > 0 else { return false }
        return steps >= activity.dailyStepGoal
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isCelebrating {
                    // The goal stands in when there is no reading to show,
                    // which in practice is only the debug flag below: by
                    // the time this appears for real, the count that set
                    // it off is sitting in the store.
                    GoalCelebrationView(
                        steps: activity.today?.steps ?? activity.dailyStepGoal
                    ) {
                        isCelebrating = false
                    }
                    .transition(.opacity)
                }
            }
            .onChange(of: hitGoal, initial: true) { _, reached in
                if reached { celebrateIfNew() }
            }
            #if DEBUG
            // `-showGoalCelebration` on launch plays it without needing a
            // day's worth of steps, for checking how it looks.
            .task {
                if ProcessInfo.processInfo.arguments.contains("-showGoalCelebration") {
                    try? await Task.sleep(for: .seconds(1))
                    withAnimation { isCelebrating = true }
                }
            }
            #endif
    }

    private func celebrateIfNew() {
        let latch = GoalCelebrationLatch(calendar: activity.calendar)
        guard latch.claimToday(at: .now) else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeOut(duration: 0.2)) { isCelebrating = true }
    }
}

/// Remembers the day the celebration last ran, so that it runs once a day
/// rather than once an update.
///
/// The day has to be the day the phone is living in. The first version of
/// this built its key with `Date.formatted(.iso8601...)`, which formats in
/// GMT however the phone is set: crossing the goal at eight in the evening
/// in New York stored *tomorrow's* date, and the next day's celebration was
/// then skipped for matching it. Evening is when most days' steps are
/// finished, so the effect was that hitting your goal after dinner quietly
/// cost you the morning after.
struct GoalCelebrationLatch {
    let calendar: Calendar
    var defaults: UserDefaults = .standard

    static let key = "goalCelebration.lastDay"

    /// The date as this calendar reckons it, in its own time zone.
    ///
    /// Written out by hand rather than through a formatter: the stored
    /// value is a key to compare, never something anybody reads, and every
    /// date formatter has a time zone and a locale of its own opinion.
    func dayKey(for date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d",
                      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// True the first time it is asked on any given day, false every time
    /// after. Asking is what claims the day.
    func claimToday(at date: Date) -> Bool {
        let today = dayKey(for: date)
        guard defaults.string(forKey: Self.key) != today else { return false }
        defaults.set(today, forKey: Self.key)
        return true
    }
}

extension View {
    /// Celebrates the first time each day that today's steps reach the goal.
    func goalCelebration(_ activity: ActivityStore) -> some View {
        modifier(GoalCelebrationModifier(activity: activity))
    }
}

/// The overlay itself: confetti behind, the badge in front.
struct GoalCelebrationView: View {
    /// What you actually walked, not what you were aiming for. The badge
    /// used to print the goal — so a day that finished on 17,323 steps was
    /// congratulated with "15,000 steps today", quietly handing back the
    /// 2,323 that made it worth celebrating.
    let steps: Int
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var badgeShown = false
    @State private var start = Date.now
    @State private var pieces: [ConfettiPiece] = []

    private static let duration: TimeInterval = 4.2

    var body: some View {
        ZStack {
            if !reduceMotion {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSince(start)
                    Canvas { ctx, size in
                        for piece in pieces { piece.draw(in: &ctx, size: size, time: t) }
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            badge
                // Reduce Motion drops the confetti; it has to drop this
                // too, or the setting buys you a quieter screen with the
                // same thing lurching out of it. The badge arrives at
                // full size and only fades.
                .scaleEffect(reduceMotion || badgeShown ? 1 : 0.3)
                .opacity(badgeShown ? 1 : 0)
        }
        .contentShape(.rect)
        .onTapGesture(perform: finish)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Dismisses the celebration")
        .onAppear {
            start = .now
            // No sense building a hundred and forty scraps nothing draws.
            if !reduceMotion {
                pieces = (0..<140).map { _ in ConfettiPiece.random() }
            }
            withAnimation(entrance) { badgeShown = true }
            Task {
                try? await Task.sleep(for: .seconds(Self.duration))
                finish()
            }
        }
    }

    /// A fade when motion is unwelcome, a spring otherwise.
    private var entrance: Animation {
        reduceMotion
            ? .easeOut(duration: 0.25)
            : .spring(response: 0.45, dampingFraction: 0.55)
    }

    private var badge: some View {
        VStack(spacing: 8) {
            Text("🎉")
                .font(.system(size: 54))
            Text("Step goal hit!")
                .font(.system(size: 24, weight: .bold, design: .rounded))
            Text("\(HomeView.grouped(steps)) steps today")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 24)
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.15), radius: 20, y: 8)
    }

    private func finish() {
        withAnimation(.easeIn(duration: 0.25)) { onFinish() }
    }
}

/// One scrap of confetti. Everything about its path is decided up front, so
/// drawing a frame is arithmetic on time and nothing is stored per frame.
struct ConfettiPiece {
    var x: Double          // starting position, as a share of the width
    var delay: Double      // seconds before it starts falling
    var speed: Double      // share of the height per second
    var drift: Double      // sideways sway, in points
    var swayRate: Double
    var spin: Double       // radians per second
    var size: CGSize
    var color: Color
    var isCircle: Bool

    static let palette: [Color] = [.green, .orange, .pink, .yellow, .blue, .purple, .mint, .red]

    static func random() -> ConfettiPiece {
        ConfettiPiece(
            x: .random(in: 0...1),
            delay: .random(in: 0...0.9),
            speed: .random(in: 0.28...0.5),
            drift: .random(in: 10...40),
            swayRate: .random(in: 2...5),
            spin: .random(in: -8...8),
            size: CGSize(width: .random(in: 6...11), height: .random(in: 9...16)),
            color: palette.randomElement()!,
            isCircle: Bool.random() && Bool.random()
        )
    }

    func draw(in ctx: inout GraphicsContext, size canvas: CGSize, time: TimeInterval) {
        let t = time - delay
        guard t > 0 else { return }
        let y = -20 + t * speed * canvas.height
        guard y < canvas.height + 20 else { return }
        let x = self.x * canvas.width + sin(t * swayRate) * drift

        var piece = ctx
        piece.translateBy(x: x, y: y)
        piece.rotate(by: .radians(t * spin))
        // A flat scrap turning in the air shows its edge half the time.
        piece.scaleBy(x: 1, y: max(0.15, abs(cos(t * swayRate * 0.8))))
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2,
                          width: size.width, height: size.height)
        let path = isCircle ? Path(ellipseIn: rect.insetBy(dx: 0, dy: (size.height - size.width) / 2))
                            : Path(roundedRect: rect, cornerRadius: 1.5)
        piece.fill(path, with: .color(color))
    }
}

#Preview {
    GoalCelebrationView(steps: 17_323) {}
}

import SwiftUI

extension View {
    /// On a row's checkbox: when `completing` turns true (the list has started this row's completion
    /// animation), plays whatever `CompletionCelebration` the moment calls for: the holiday's burst from the
    /// checkbox's centre, and once in 10,000 the rare visitor across the top of the window; and the companion on
    /// screen cheers (brief 132).
    /// One line in `TaskRow`, so every list and the Mac board's cards get it.
    func completionDelight(completing: Bool) -> some View {
        modifier(CompletionDelightHook(completing: completing))
    }
}

private struct CompletionDelightHook: ViewModifier {
    let completing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Not observed: the frame changes on every scroll step, and only the moment of completion reads it. (On the Mac it is read only then.)
    @State private var anchor = Anchor()

    private final class Anchor {
        var frame: CGRect?
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        // Where the checkbox is, is asked once, as it is checked: told at every step of a scroll, a screen of rows took 6 ms of each frame.
        content.background {
            if completing {
                Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    guard anchor.frame == nil else { return }
                    anchor.frame = frame
                    celebrate()
                }
                .onDisappear { anchor.frame = nil }
            }
        }
        #else
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { anchor.frame = $0 }
            .onChange(of: completing) { _, isCompleting in
                if isCompleting { celebrate() }
            }
        #endif
    }

    private func celebrate() {
        // Brief 132: the companion on screen cheers (its own rules: one in any 6 seconds, Reduce Motion, asleep…).
        CompanionDirector.shared.cheer()
        let defaults = AppGroup.defaults
        let launch = DelightLaunchOptions.current
        let celebration = CompletionCelebration.decide(
            holiday: HolidayDelight.holiday(at: .now, launch: launch),
            holidayTouches: HolidayDelight.holidayTouchesEnabled(in: defaults),
            rareSurprises: HolidayDelight.rareSurprisesEnabled(in: defaults),
            calmMotion: reduceMotion || (defaults.object(forKey: Preferences.reduceEffects) as? Bool ?? false),
            visitorRoll: launch.forceRareVisitor || RareVisitor.rolls())
        guard celebration != .none, let frame = anchor.frame else { return }
        DelightStage.shared.play(celebration, at: CGPoint(x: frame.midX, y: frame.midY))
    }
}

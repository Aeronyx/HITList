import Foundation
import HITListCore

/// Brief 214 (second review): a reminder typed or said as a clock time ("!8:45am", "remind me at 8:45") on a task that
/// repeats and has a time, at or before that time on its day, is stored as the offset it is ("15 min before"; 0 for the
/// time itself), with no moment of its own, so every occurrence reminds. A moment goes off once (brief 48), and a time
/// alone reminds only while "Tasks with a time" is on, so kept as a moment it would ring for one occurrence only.
///
/// Decided where the parser says what was meant (`QuickAddResult.reminderClock`): never for a span from now ("!1h", "In 1
/// hour"), a pick under the card's "Remind me from now", or a snooze, which go off once. A task with an offset of its own
/// keeps it and the clock stays a moment; a task that does not repeat, has no time, or whose clock is after its time is
/// stored as before. Both places that turn a parse into stored fields ask this: `TaskActions.create` (quick add, Siri,
/// the Stream ring, the share extension, the Claude tools) and the editor's title (`TitlePhrases`).
///
/// Judged on the clock's own hour and minute on the due date's day (third review): the parser moves a clock already past
/// today to tomorrow ("!4pm" typed at 5 pm on "every day 9pm"), which is the moment it would ring once, not what the
/// person meant for the repeat. A clock typed with a day of its own ("!tomorrow 4pm") is judged on that moment.
enum RepeatClockReminder {
    /// The task's own offset and moment as they are stored: `offset` and `moment` as they would be, unless the rule above
    /// turns the clock into an offset.
    static func stored(offset: Int?, moment: Date?, clock: ReminderClock?, due: Date?, hasDueTime: Bool, repeats: Bool,
                       calendar: Calendar = .current) -> (offset: Int?, moment: Date?) {
        guard let clock, offset == nil, repeats, hasDueTime, let due, moment != nil else { return (offset, moment) }
        let at: Date?
        if clock.day != nil {
            at = moment.flatMap { calendar.isDate($0, inSameDayAs: due) ? $0 : nil }
        } else {
            at = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: calendar.startOfDay(for: due))
        }
        guard let at, at <= due else { return (offset, moment) }
        return (Int((due.timeIntervalSince(at) / 60).rounded()), nil)
    }
}

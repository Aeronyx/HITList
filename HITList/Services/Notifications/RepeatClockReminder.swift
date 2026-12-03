import Foundation

/// Brief 214 (second review): a reminder typed or said as a clock time ("!8:45am", "remind me at 8:45") on a task that
/// repeats and has a time, falling on its due day at or before that time, is stored as the offset it is ("15 min
/// before"; 0 for the time itself), with no moment of its own, so every occurrence reminds. A moment goes off once
/// (brief 48), and a time alone reminds only while "Tasks with a time" is on, so kept as a moment it would ring for the
/// first occurrence only.
///
/// Decided where the parser says what was meant (`QuickAddResult.reminderClock`): never for a span from now ("!1h", "In 1
/// hour"), a pick under the card's "Remind me from now", or a snooze, which go off once. A task with an offset of its own
/// keeps it and the clock stays a moment; a task that does not repeat, has no time, or whose clock is after its time or
/// on another day is stored as before. Both places that turn a parse into stored fields ask this: `TaskActions.create`
/// (quick add, Siri, the Stream ring, the share extension, the Claude tools) and the editor's title (`TitlePhrases`).
enum RepeatClockReminder {
    /// The task's own offset and moment as they are stored: `offset` and `moment` as they would be, unless the rule above
    /// turns the clock's moment into an offset.
    static func stored(offset: Int?, moment: Date?, isClock: Bool, due: Date?, hasDueTime: Bool, repeats: Bool,
                       calendar: Calendar = .current) -> (offset: Int?, moment: Date?) {
        guard isClock, offset == nil, repeats, hasDueTime, let due, let moment,
              calendar.isDate(moment, inSameDayAs: due), moment <= due else { return (offset, moment) }
        return (Int((due.timeIntervalSince(moment) / 60).rounded()), nil)
    }
}

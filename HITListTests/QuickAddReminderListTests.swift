import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 175: the quick-add card's side of the reminder list on "!". A pick replaces the typed "!…" with the row's words
/// and a space and lights at once; the chips write the same words; a phrase of several words switches off whole; a time
/// taken away holds a "before" reminder as it did; a clock time goes off on the card's day; the editor's title reads the
/// words too.
@MainActor
final class QuickAddReminderListTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    /// Saturday 31 October 2026, 2 pm.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 14))! }
    private var today: Date { calendar.startOfDay(for: now) }
    private func minutes(_ n: Int) -> Date { now.addingTimeInterval(TimeInterval(n * 60)) }
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: calendar.date(byAdding: .day, value: day, to: today)!)!
    }
    private func parser() -> QuickAddParser {
        QuickAddParser(now: now, calendar: calendar, knownProjects: ["Work"], knownLabels: ["calls"])
    }
    private func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// The rows the card would show for `draft` with the caret at the end, and the word they answer.
    private func list(_ draft: QuickAddDraft, _ p: QuickAddParser) -> (rows: [ReminderSuggestion], word: ReminderSuggestions.BangWord)? {
        guard let word = ReminderSuggestions.bangWord(in: draft.text, cursor: (draft.text as NSString).length) else { return nil }
        let chips = draft.chips(p)
        let rows = ReminderSuggestions.rows(hasTime: chips.hasDueTime, dueDate: chips.dueDate, now: now, calendar: calendar)
        return (ReminderSuggestions.narrowed(rows, for: word), word)
    }

    private func reminders(_ parsed: QuickAddResult) -> [String] {
        parsed.tokens.filter { $0.kind == .reminder && !$0.isSuperseded }.map(\.text)
    }

    // MARK: A pick

    func testAPickReplacesTheTypedBangAndLightsAtOnce() throws {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Call mom 9am !")
        let (rows, word) = try XCTUnwrap(list(draft, p))
        XCTAssertEqual(rows.first?.label, "At time of task", "the task has a time: At time of task first")
        let cursor = draft.pick(try XCTUnwrap(rows.first), for: word)
        XCTAssertEqual(draft.text, "Call mom 9am !At time of task ")
        XCTAssertEqual(cursor, (draft.text as NSString).length, "the caret after the space")
        XCTAssertEqual(reminders(draft.parsed(p)), ["!At time of task"], "lit in the live parse: no space to type")
        let chips = draft.chips(p)
        XCTAssertEqual(chips.reminderOffsetMinutes, 0)
        XCTAssertEqual(ReminderChipText.title(time: chips.dueDate, offsetMinutes: chips.reminderOffsetMinutes),
                       clock(at(9, day: 1)) + " · At time", "the chip says At time")
        let result = draft.result(p)
        XCTAssertEqual(result.title, "Call mom")
        XCTAssertEqual(result.dueDate, at(9, day: 1), "9 am has gone: tomorrow's")
        XCTAssertEqual(result.reminderOffsetMinutes, 0, "a reminder at 9:00")
    }

    func testTypingNarrowsAndAFromNowPickSetsItsMoment() throws {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Buy milk !1")
        let (rows, word) = try XCTUnwrap(list(draft, p))
        XCTAssertEqual(rows.map(\.label), ["In 15 minutes", "In 1 hour"])
        draft.pick(rows[0], for: word)
        XCTAssertEqual(draft.text, "Buy milk !In 15 minutes ")
        XCTAssertEqual(draft.chips(p).reminderDate, minutes(15))
        XCTAssertEqual(draft.chips(p).reminderFromNow, ReminderSpan(minutes: 15))
        XCTAssertEqual(draft.result(p).reminderDate, minutes(15), "Add saves it fifteen minutes on")
        XCTAssertEqual(draft.result(p).title, "Buy milk")
    }

    func testAPickInTheMiddleKeepsTheWordsAfterIt() {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Buy !1 milk")
        let word = ReminderSuggestions.BangWord(range: NSRange(location: 4, length: 2), query: "1")
        let row = ReminderSuggestions.rows(hasTime: false, now: now, calendar: calendar)[1]
        let cursor = draft.pick(row, for: word)
        XCTAssertEqual(draft.text, "Buy !In 15 minutes milk")
        XCTAssertEqual(cursor, 19)
        XCTAssertEqual(draft.result(p).title, "Buy milk")
        XCTAssertEqual(draft.result(p).reminderDate, minutes(15))
    }

    /// The same words switched off before are switched back on by a pick: it means they count.
    func testAPickSwitchesItsWordsBackOn() throws {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Call 5pm !10 minutes before ")
        let token = try XCTUnwrap(draft.parsed(p).tokens.first { $0.kind == .reminder })
        draft.disable(token)
        XCTAssertNil(draft.result(p).reminderOffsetMinutes)
        draft.text = "Call 5pm !"
        let (rows, word) = try XCTUnwrap(list(draft, p))
        draft.pick(try XCTUnwrap(rows.first { $0.label == "10 minutes before" }), for: word)
        XCTAssertEqual(draft.result(p).reminderOffsetMinutes, 10)
    }

    func testLaterWritesAClockTimeThatTheCardKeeps() throws {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Water plants !")
        let (rows, word) = try XCTUnwrap(list(draft, p))
        let later = try XCTUnwrap(rows.last)
        XCTAssertEqual(later.label, "Later")
        XCTAssertEqual(later.detail, "5:00 PM", "three hours on from 2 pm")
        draft.pick(later, for: word)
        XCTAssertEqual(draft.text, "Water plants !5:00 PM ")
        XCTAssertEqual(draft.result(p).reminderDate, at(17))
        XCTAssertEqual(ReminderChipText.title(time: nil, offsetMinutes: nil, reminderDate: draft.chips(p).reminderDate,
                                              fromNow: draft.chips(p).reminderFromNow, now: now, calendar: calendar),
                       "Remind " + clock(at(17)))
    }

    // MARK: The chips write the words

    func testTheChipsWriteWordsThatReadBack() {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Haircut tomorrow 11am")
        draft.setReminderOffset(30, p)
        XCTAssertEqual(draft.text, "Haircut tomorrow 11am !30 minutes before ")
        XCTAssertEqual(reminders(draft.parsed(p)), ["!30 minutes before"])
        draft.setReminderOffset(60, p)
        XCTAssertEqual(draft.text, "Haircut tomorrow 11am !1 hour before ", "replaces the words it wrote")
        draft.setReminderMoment(.span(ReminderSpan(minutes: 15)), p)
        XCTAssertEqual(draft.text, "Haircut tomorrow 11am !1 hour before !In 15 minutes ")
        XCTAssertEqual(draft.result(p).reminderOffsetMinutes, 60)
        XCTAssertEqual(draft.result(p).reminderDate, minutes(15))
        // And they replace a typed code or a typed clock time of their sort.
        var typed = QuickAddDraft(context: .inbox, text: "Call 5pm !15mb !4pm ")
        typed.setReminderOffset(10, p)
        XCTAssertEqual(typed.text, "Call 5pm !4pm !10 minutes before ")
        typed.setReminderMoment(.span(ReminderSpan(minutes: 60)), p)
        XCTAssertEqual(typed.text, "Call 5pm !10 minutes before !In 1 hour ")
        XCTAssertEqual(typed.result(p).reminderDate, minutes(60))
    }

    // MARK: Switching off

    func testAPhraseOfSeveralWordsSwitchesOffWhole() throws {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Call mom 5pm remind me 30 minutes before ")
        let token = try XCTUnwrap(draft.parsed(p).tokens.first { $0.kind == .reminder })
        XCTAssertEqual(token.text, "remind me 30 minutes before")
        draft.disable(token)
        XCTAssertEqual(draft.result(p).title, "Call mom remind me 30 minutes before")
        XCTAssertNil(draft.chips(p).reminderOffsetMinutes)
        XCTAssertEqual(reminders(draft.parsed(p)), [])
        draft.switchBackOn(token)
        XCTAssertEqual(draft.result(p).reminderOffsetMinutes, 30)
    }

    // MARK: A time taken away (brief 41's hold)

    func testATimeTakenAwayHoldsTheWordsReminderOnTheChip() {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Call 3pm !1 hour before ")
        XCTAssertEqual(draft.result(p).reminderOffsetMinutes, 60)
        draft.clearTime(p)
        XCTAssertEqual(draft.text.trimmingCharacters(in: .whitespaces), "Call", "the words leave the title with the time")
        XCTAssertEqual(draft.chips(p).reminderOffsetMinutes, 60, "the offset waits on the chip")
        XCTAssertNil(draft.result(p).reminderOffsetMinutes)
        draft.text = "Call 4pm"
        XCTAssertEqual(draft.result(p).reminderOffsetMinutes, 60, "a time typed picks it up again")
    }

    // MARK: A clock time on the card's day

    /// "!4pm" goes off on the task's due day: in an Upcoming day's row that is the row's day, not today.
    func testAClockTimeGoesOffOnTheRowsDay() {
        let p = parser()
        let thursday = calendar.date(byAdding: .day, value: 5, to: today)!
        let draft = QuickAddDraft(context: .day(thursday), text: "Call mom !4pm ")
        let result = draft.result(p)
        XCTAssertEqual(result.dueDate, thursday)
        XCTAssertEqual(result.reminderDate, at(16, day: 5))
        XCTAssertEqual(QuickAddDraft(context: .inbox, text: "Call mom !4pm ").result(p).reminderDate, at(16))
    }

    /// "at 1" to "at 6" with no am or pm beside a day is the afternoon (the review of brief 175, finding 2): an Upcoming
    /// day's row gives the task its day, and so does the editor's task. With no day, 1 to 4 are the afternoon too (1 PM
    /// gone at 2 PM: tomorrow's), and 5 or 6 the next one to come: at 10 PM "at 6" alone is 6 AM, on a day 6 PM.
    func testAShortHourOnARowsDayOrTheTasksOwnIsTheAfternoon() throws {
        let p = parser()
        let thursday = calendar.date(byAdding: .day, value: 5, to: today)!
        XCTAssertEqual(QuickAddDraft(context: .day(thursday), text: "Dentist at 1").result(p).dueDate, at(13, day: 5))
        XCTAssertEqual(QuickAddDraft(context: .today, text: "Dentist at 1").result(p).dueDate, at(13, day: 1),
                       "today's list: 1 PM has gone, tomorrow's")
        XCTAssertEqual(QuickAddDraft(context: .inbox, text: "Dentist at 3").result(p).dueDate, at(15))

        let late = QuickAddParser(now: at(22), calendar: calendar, knownProjects: ["Work"], knownLabels: ["calls"])
        XCTAssertEqual(QuickAddDraft(context: .inbox, text: "Run at 6").result(late).dueDate, at(6, day: 1), "the next 6 to come")
        XCTAssertEqual(QuickAddDraft(context: .day(thursday), text: "Run at 6").result(late).dueDate, at(18, day: 5),
                       "the row's day: 6 PM")

        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let friday = calendar.date(byAdding: .day, value: 6, to: today)!
        let task = TaskItem(title: "Call mom", dueDate: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: friday),
                            hasDueTime: true)
        context.insert(task)
        try context.save()
        var draft = TaskEditorDraft(task: task)
        draft.title += " at 1"
        XCTAssertEqual(draft.phrases(p, for: task).due?.date, calendar.date(bySettingHour: 13, minute: 0, second: 0, of: friday))
        var six = TaskEditorDraft(task: task)
        six.title += " at 6"
        XCTAssertEqual(six.phrases(late, for: task).due?.date, calendar.date(bySettingHour: 18, minute: 0, second: 0, of: friday),
                       "the task's own day: 6 PM")
        withExtendedLifetime(container) {}
    }

    /// "At time of task" is the task's own reminder: saved as an explicit 0 from quick add, the editor's title and Review
    /// Inbox, so a Settings default of 15 minutes before does not win over it, and the editor's row reads it (the review
    /// of brief 175, finding 7).
    func testAtTimeOfTaskIsSavedAsTheTasksOwn() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let p = parser()
        let task = try TaskActions.create(from: QuickAddDraft(context: .inbox, text: "Call mom 5pm !At time of task").result(p),
                                          defaultProject: nil, defaultLabel: nil, in: context)
        XCTAssertEqual(task.reminderOffsetMinutes, 0)
        let plan = NotificationPlan.make(tasks: [NotificationPlan.Item(task, now: now)], now: now, defaultOffsetMinutes: 15,
                                         calendar: calendar)
        XCTAssertEqual(plan.requests.map(\.triggerDate), [at(17)], "at the time, not the default's 4:45")

        let sam = TaskItem(title: "Call Sam", dueDate: at(18), hasDueTime: true)
        context.insert(sam)
        try context.save()
        var draft = TaskEditorDraft(task: sam)
        draft.title += " !at"
        XCTAssertEqual(EditorFields(task: sam).applying(draft.phrases(p, for: sam)).reminderOffsetMinutes, 0, "the row reads At time")
        XCTAssertTrue(try draft.commit(to: sam, in: context, parser: p))
        XCTAssertEqual(sam.title, "Call Sam")
        XCTAssertEqual(sam.reminderOffsetMinutes, 0)

        // A stored "!at" the editor sets when the task has a time (brief 127's wake).
        let stored = TaskItem(title: "Pack !at", dueDate: at(20), hasDueTime: true)
        context.insert(stored)
        try context.save()
        var wake = TaskEditorDraft(task: stored)
        XCTAssertTrue(try wake.landStoredReminder(on: stored, parser: p, in: context))
        XCTAssertEqual(stored.reminderOffsetMinutes, 0)
        XCTAssertEqual(stored.title, "Pack")

        let reviewed = TaskItem(title: "Pack")
        context.insert(reviewed)
        try context.save()
        ReviewTitleEdit.apply("Pack 9pm !at", parser: p, to: reviewed, in: context)
        XCTAssertEqual(reviewed.reminderOffsetMinutes, 0)
        withExtendedLifetime(container) {}
    }

    /// The Reminder card's "At time" chip is what a person taps for a reminder at the task's time, and the card has no
    /// "default" choice beside it ("No reminder" takes the time away): it writes "!At time of task", as the list does, and
    /// saves 0, so a Settings default of 15 minutes before does not replace what was tapped (the supervisor, after the
    /// review of brief 175). With no time yet it waits on the chip, as an offset does.
    func testTheCardsAtTimeChipWritesTheWords() throws {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Call mom 5pm")
        draft.setReminderOffset(0, p)
        XCTAssertEqual(draft.text, "Call mom 5pm !At time of task ")
        XCTAssertEqual(draft.result(p).reminderOffsetMinutes, 0)
        let container = ModelContainerFactory.preview()
        let task = try TaskActions.create(from: draft.result(p), defaultProject: nil, defaultLabel: nil, in: container.mainContext)
        XCTAssertEqual(task.reminderOffsetMinutes, 0)
        let plan = NotificationPlan.make(tasks: [NotificationPlan.Item(task, now: now)], now: now, defaultOffsetMinutes: 15,
                                         calendar: calendar)
        XCTAssertEqual(plan.requests.map(\.triggerDate), [at(17)], "at the time, not the default's 4:45")

        var untimed = QuickAddDraft(context: .inbox, text: "Call mom")
        untimed.setReminderOffset(0, p)
        XCTAssertEqual(untimed.text, "Call mom", "no time: nothing to write yet")
        XCTAssertEqual(untimed.chips(p).reminderOffsetMinutes, 0, "it waits on the chip")
        untimed.text = "Call mom 6pm"
        XCTAssertEqual(untimed.result(p).reminderOffsetMinutes, 0, "a time typed takes it")
        // A typed "!At time of task" held while the time goes keeps its 0 for the next time, too.
        var held = QuickAddDraft(context: .inbox, text: "Call 3pm !At time of task ")
        held.clearTime(p)
        XCTAssertEqual(held.chips(p).reminderOffsetMinutes, 0)
        held.text += " 4pm"
        XCTAssertEqual(held.result(p).reminderOffsetMinutes, 0)

        // The editor's card (`TaskPopout.setReminderOffset`): 0 is stored as 0; nil takes the task's own away.
        let sam = TaskItem(title: "Call Sam", dueDate: at(18), hasDueTime: true)
        container.mainContext.insert(sam)
        XCTAssertTrue(TaskActions.setReminderOffset(0, of: sam))
        XCTAssertEqual(sam.reminderOffsetMinutes, 0)
        XCTAssertFalse(TaskActions.setReminderOffset(0, of: sam), "no change")
        XCTAssertEqual(NotificationPlan.make(tasks: [NotificationPlan.Item(sam, now: now)], now: now, defaultOffsetMinutes: 15,
                                             calendar: calendar).requests.map(\.triggerDate), [at(18)])
        XCTAssertTrue(TaskActions.setReminderOffset(30, of: sam))
        XCTAssertEqual(sam.reminderOffsetMinutes, 30)
        XCTAssertTrue(TaskActions.setReminderOffset(nil, of: sam))
        XCTAssertNil(sam.reminderOffsetMinutes)
        withExtendedLifetime(container) {}
    }

    /// Opening the editor wakes only a stored "!" reminder ("Pack !30mb", brief 127): words said in a title ("Remind me 1
    /// day before the party", "Party! Reminder 1 day before") are the title's, and opening leaves them, unlit (the review
    /// of brief 175, finding 10: "Send reminder 1 day before the party" became "Send the party").
    func testOpeningTheEditorWakesOnlyAStoredCode() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let p = parser()
        for title in ["Send reminder 1 day before the party", "Remind me 1 day before the party", "Party! Reminder 1 day before"] {
            let task = TaskItem(title: title, dueDate: at(18, day: 2), hasDueTime: true)
            context.insert(task)
            try context.save()
            var draft = TaskEditorDraft(task: task)
            XCTAssertFalse(try draft.landStoredReminder(on: task, parser: p, in: context), title)
            XCTAssertEqual(task.title, title)
            XCTAssertNil(task.reminderOffsetMinutes, title)
            XCTAssertEqual(draft.title, title)
            XCTAssertFalse(draft.parsed(p, for: task).tokens.contains { $0.kind == .reminder }, "not lit: \(title)")
        }
        let pack = TaskItem(title: "Pack !30mb", dueDate: at(18, day: 2), hasDueTime: true)
        context.insert(pack)
        try context.save()
        var draft = TaskEditorDraft(task: pack)
        XCTAssertTrue(try draft.landStoredReminder(on: pack, parser: p, in: context), "a code wakes, as before")
        XCTAssertEqual(pack.title, "Pack")
        XCTAssertEqual(pack.reminderOffsetMinutes, 30)
        withExtendedLifetime(container) {}
    }

    /// A clock reminder on a repeating task that falls after the occurrence completed stays: "Water plants every day
    /// !8am" typed at 2 pm reminds tomorrow at 8:00, and completing today's took that away before it went off (the
    /// review of brief 175, finding 12). One for the occurrence done still goes with it, and Undo brings either back.
    /// Nothing moves it to each new occurrence: re-anchoring a clock reminder every day is not this round's.
    func testARepeatingTasksClockReminderAfterTheOccurrenceStays() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let p = parser()
        let plants = try TaskActions.create(from: QuickAddDraft(context: .inbox, text: "Water plants every day !8am").result(p),
                                            defaultProject: nil, defaultLabel: nil, in: context)
        XCTAssertEqual(plants.dueDate, today)
        XCTAssertEqual(plants.reminderDate, at(8, day: 1), "8 am has gone today: tomorrow's")
        let rollOver = TaskActions.RollOver(plants)
        TaskActions.toggleCompletion(plants, in: context, now: at(14, 10), calendar: calendar)
        XCTAssertEqual(plants.dueDate, calendar.date(byAdding: .day, value: 1, to: today), "rolled on to tomorrow")
        XCTAssertEqual(plants.reminderDate, at(8, day: 1), "kept: it goes off for tomorrow's")
        TaskActions.undo(rollOver, on: plants, in: context)
        XCTAssertEqual(plants.reminderDate, at(8, day: 1))

        // Brief 214 (second review): a clock on a timed repeat, on its day at or before its time, is saved as the offset
        // it is, so it reminds for every occurrence (`RepeatClockReminder`); it was a one-off moment until then.
        let pills = try TaskActions.create(from: QuickAddDraft(context: .inbox, text: "Pills every day 9pm !4pm").result(p),
                                           defaultProject: nil, defaultLabel: nil, in: context)
        XCTAssertNil(pills.reminderDate, "an offset, not a moment")
        XCTAssertEqual(pills.reminderOffsetMinutes, 5 * 60, "4 pm on a 9 pm task: 5 hours before")
        TaskActions.toggleCompletion(pills, in: context, now: at(14, 10), calendar: calendar)
        XCTAssertNil(pills.reminderDate)
        XCTAssertEqual(pills.reminderOffsetMinutes, 5 * 60, "and it stays for the occurrences to come")
        withExtendedLifetime(container) {}
    }

    /// An overdue repeating task's reminder moment, still to come but before the next occurrence's day, goes with the
    /// occurrence completed: "Pay rent every month on the 1st" due Oct 1, In 1 hour tapped at 2 PM on Oct 31, completed
    /// at 2:30: the next is Nov 1, and a reminder kept for 3 PM today would go off for it, its Complete rolling Nov 1 on
    /// to Dec 1 (the second review of brief 175). One on or after the next occurrence's day stays.
    func testAnOverdueRepeatingTasksReminderGoesWithTheOccurrenceDone() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let first = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        let rent = TaskItem(title: "Pay rent", dueDate: first, hasDueTime: false)
        rent.recurrenceRule = .monthly
        context.insert(rent)
        try context.save()
        rent.reminderDate = minutes(60)
        TaskActions.toggleCompletion(rent, in: context, now: minutes(30), calendar: calendar)
        XCTAssertEqual(rent.dueDate, calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)), "rolled on to Nov 1")
        XCTAssertNil(rent.reminderDate, "3 PM today is before Nov 1: it went with October's")

        // On the next occurrence's day, still to come: kept.
        let gym = TaskItem(title: "Gym", dueDate: today, hasDueTime: false)
        gym.recurrenceRule = .daily
        context.insert(gym)
        try context.save()
        gym.reminderDate = at(7, day: 1)
        TaskActions.toggleCompletion(gym, in: context, now: minutes(30), calendar: calendar)
        XCTAssertEqual(gym.dueDate, calendar.date(byAdding: .day, value: 1, to: today))
        XCTAssertEqual(gym.reminderDate, at(7, day: 1))
        withExtendedLifetime(container) {}
    }

    /// Saved as the task's own moment, and scheduled like any other reminder.
    func testAClockReminderReachesTheSavedTask() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        // ("remind me at 4:30 p.m." with no day is the due time since the review of brief 175: the next test.)
        let draft = QuickAddDraft(context: .inbox, text: "Call mom !4:30 p.m.")
        let task = try TaskActions.create(from: draft.result(parser()), defaultProject: nil, defaultLabel: nil, in: context)
        XCTAssertEqual(task.title, "Call mom")
        XCTAssertEqual(task.reminderDate, at(16, 30))
        XCTAssertNil(task.dueDate)
        withExtendedLifetime(container) {}
    }

    /// "Remind me at 4:30 p.m. to call mom" on the card: the task is due then, reminded at the time, in the Inbox and in
    /// Today; an Upcoming day's row gives the day, and the words are a reminder on it (the review of brief 175, finding 4).
    func testRemindMeAtATimeIsTheCardsDueTime() throws {
        let p = parser()
        let text = "Remind me at 4:30 p.m. to call mom"
        for context in [QuickAddContext.inbox, .today] {
            let draft = QuickAddDraft(context: context, text: text)
            let chips = draft.chips(p)
            XCTAssertEqual(chips.dueDate, at(16, 30), "\(context)")
            XCTAssertTrue(chips.hasDueTime, "\(context)")
            XCTAssertFalse(chips.dateIsDefault, "\(context)")
            XCTAssertEqual(chips.reminderOffsetMinutes, 0, "\(context)")
            XCTAssertEqual(ReminderChipText.title(time: chips.dueDate, offsetMinutes: chips.reminderOffsetMinutes),
                           clock(at(16, 30)) + " · At time")
            let result = draft.result(p)
            XCTAssertEqual(result.title, "Call mom")
            XCTAssertEqual(result.dueDate, at(16, 30))
            XCTAssertNil(result.reminderDate)
        }
        let thursday = calendar.date(byAdding: .day, value: 5, to: today)!
        let row = QuickAddDraft(context: .day(thursday), text: text).result(p)
        XCTAssertEqual(row.dueDate, thursday)
        XCTAssertFalse(row.hasDueTime)
        XCTAssertEqual(row.reminderDate, at(16, 30, day: 5))

        let container = ModelContainerFactory.preview()
        let task = try TaskActions.create(from: QuickAddDraft(context: .inbox, text: text).result(p), defaultProject: nil,
                                          defaultLabel: nil, in: container.mainContext)
        XCTAssertEqual(task.dueDate, at(16, 30))
        XCTAssertEqual(task.reminderOffsetMinutes, 0)
        XCTAssertNil(task.reminderDate)
        withExtendedLifetime(container) {}
    }

    // MARK: The list's height

    /// Six and a half rows at most; where the screen's room stops it, never cut on a row's edge (it would look whole).
    func testTheListEndsPartWayIntoARow() {
        let row: CGFloat = 44, inset = ReminderSuggestionList.inset
        func height(content rows: CGFloat, room: CGFloat?) -> CGFloat {
            ReminderSuggestionList.height(content: rows * row + inset, row: row, visibleRows: 6.5,
                                          maxHeight: room.map { $0 * row + inset })
        }
        XCTAssertEqual(height(content: 5, room: 9), 5 * row + inset, accuracy: 0.01, "all of them while they fit")
        XCTAssertEqual(height(content: 12, room: nil), 6.5 * row + inset, accuracy: 0.01, "six and a half at most")
        XCTAssertEqual(height(content: 12, room: 6.4), 6.4 * row + inset, accuracy: 0.01, "the room, a part row showing")
        XCTAssertEqual(height(content: 12, room: 4.1), 3.5 * row + inset, accuracy: 0.01, "not on a row's edge: half a row")
        XCTAssertEqual(height(content: 12, room: 1.1), 1.1 * row + inset, accuracy: 0.01, "too little for that: the room")
        XCTAssertEqual(height(content: 3, room: 3), 3 * row + inset, accuracy: 0.01, "exactly the rows there are")
    }

    // MARK: The editor's title

    func testTheEditorsTitleReadsTheWords() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let friday = calendar.date(byAdding: .day, value: 6, to: today)!
        let task = TaskItem(title: "Call mom", dueDate: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: friday),
                            hasDueTime: true)
        context.insert(task)
        try context.save()
        var draft = TaskEditorDraft(task: task)
        draft.title += " !10 minutes before"
        let p = parser()
        XCTAssertEqual(draft.phrases(p, for: task).reminderOffsetMinutes, 10, "the task's own time counts")
        XCTAssertEqual(draft.phrases(p, for: task).title, "Call mom")
        draft.title = "Call mom !4pm"
        let clock = draft.phrases(p, for: task)
        XCTAssertEqual(clock.reminderDate, calendar.date(bySettingHour: 16, minute: 0, second: 0, of: friday),
                       "on the task's own day")
        withExtendedLifetime(container) {}
    }

    /// Brief 180, item 1: the caret moved back into a reminder already whole as typed ("!1| hour before", "!|1 hour
    /// before") offers only that reminder's row, and picking it, as Return on the Mac does or a tap, leaves the card's
    /// text as typed; in the editor's title the same. Without the brief, "10 minutes before" came first and was written.
    func testTheCaretInsideAWholeReminderKeepsItInTheCardAndTheEditor() throws {
        let p = parser()
        var draft = QuickAddDraft(context: .inbox, text: "Call mom 5pm !1 hour before")
        let chips = draft.chips(p)
        let all = ReminderSuggestions.rows(hasTime: chips.hasDueTime, dueDate: chips.dueDate, now: now, calendar: calendar)
        for caret in [14, 15] {
            draft.text = "Call mom 5pm !1 hour before"
            let word = try XCTUnwrap(ReminderSuggestions.bangWord(in: draft.text, cursor: caret))
            let rows = ReminderSuggestions.narrowed(all, for: word)
            XCTAssertEqual(rows.map(\.label), ["1 hour before"], "caret \(caret)")
            XCTAssertNil(ReminderSuggestions.rowForReturn(shown: rows, highlighted: 0, current: rows, for: word),
                         "Return is the title's: it adds the task as typed (round 2)")
            XCTAssertEqual(draft.pick(try XCTUnwrap(rows.first), for: word), 28)
            XCTAssertEqual(draft.text, "Call mom 5pm !1 hour before ", "caret \(caret): as typed, and the one space")
            XCTAssertEqual(draft.chips(p).reminderOffsetMinutes, 60, "lit at once: the chip shows it")
            XCTAssertEqual(draft.result(p).reminderOffsetMinutes, 60)
        }
        // Switched off, then its own row picked: as typed, and on again.
        var off = QuickAddDraft(context: .inbox, text: "Call 5pm !30mb now")
        let token = try XCTUnwrap(off.parsed(p).tokens.first { $0.kind == .reminder })
        off.disable(token)
        XCTAssertNil(off.result(p).reminderOffsetMinutes)
        let word = try XCTUnwrap(ReminderSuggestions.bangWord(in: off.text, cursor: 11))
        let own = try XCTUnwrap(ReminderSuggestions.narrowed(all, for: word).first)
        off.pick(own, for: word)
        XCTAssertEqual(off.text, "Call 5pm !30mb now")
        XCTAssertEqual(off.result(p).reminderOffsetMinutes, 30, "a pick means the words count")

        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let task = TaskItem(title: "Call mom", dueDate: at(17, day: 1), hasDueTime: true)
        context.insert(task)
        try context.save()
        var editor = TaskEditorDraft(task: task)
        editor.title = "Call mom !In 15 minutes"
        let inWord = try XCTUnwrap(ReminderSuggestions.bangWord(in: editor.title, cursor: 12))
        let rows = ReminderSuggestions.narrowed(ReminderSuggestions.rows(hasTime: true, dueDate: task.dueDate, now: now,
                                                                         calendar: calendar), for: inWord)
        XCTAssertEqual(rows.map(\.label), ["In 15 minutes"], "!In| 15 minutes: never In 5 minutes")
        editor.pick(try XCTUnwrap(rows.first), for: inWord)
        XCTAssertEqual(editor.title, "Call mom !In 15 minutes ")
        withExtendedLifetime(container) {}
    }

    /// Brief 180, round 2 (the review: only a timing-dependent UI test held it): the list's request tells one word from
    /// the next by whether it is whole as typed too, so a caret reported a moment after the text, which changes only
    /// that, still hands the list a new word, and a tap picks for the word as it stands.
    func testTheListsSignatureHoldsWhetherTheWordIsWhole() {
        let rows = Array(ReminderSuggestions.rows(hasTime: true, now: now, calendar: calendar).prefix(1))
        let word = NSRange(location: 13, length: 3)
        let typing = ReminderListRequest(rows: rows, highlighted: 0, word: word, wordIsWhole: false, onPick: { _ in })
        let whole = ReminderListRequest(rows: rows, highlighted: 0, word: word, wordIsWhole: true, onPick: { _ in })
        XCTAssertNotEqual(typing.signature, whole.signature)
        XCTAssertEqual(typing.signature, ReminderListRequest(rows: rows, highlighted: 0, word: word, onPick: { _ in }).signature)
    }
}

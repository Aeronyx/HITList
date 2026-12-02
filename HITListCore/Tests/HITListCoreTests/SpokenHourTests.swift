import XCTest
@testable import HITListCore

/// A time said in words is a time (brief 185, George 2026-12-01: "I said 'tomorrow at four' to my Stream ring and it got
/// the 'Tomorrow' part but it didn't give the task a time, it just wrote 'at four'"). The rule: the reading with the words
/// equals the reading with the digits in their place, at any time of day; a number word that could start a name or a count
/// stays a word.
final class SpokenHourTests: XCTestCase {
    /// Wednesday 2026-10-21 (UTC) at four times of day.
    static let moments = [(7, 0), (13, 0), (18, 30), (23, 50)].map { Fixed.date(2026, 10, 21, $0.0, $0.1) }

    func parser(_ now: Date = Fixed.now) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    // MARK: George's sentence

    func testGeorgesSentenceGetsItsTime() {
        let text = SpokenTask.text(from: "Task, call the dentist tomorrow at four.")
        XCTAssertEqual(text, "Call the dentist tomorrow at four")
        let r = parser().parse(text ?? "")
        XCTAssertEqual(r.title, "Call the dentist")
        assertDate(r.dueDate, 2026, 10, 22, 16, 0)
        XCTAssertTrue(r.hasDueTime)
        XCTAssertEqual(r.tokens.map(\.text), ["tomorrow", "at four"])
        XCTAssertEqual(r.tokens.map(\.kind), [.date, .time])
    }

    /// The ring's line as `StreamInbox` reads it: `SpokenTask`, then the parser as of when it was said, at the hour "at 4"
    /// gives, whatever the time of day it was said.
    func testTheRingsLineEndToEnd() {
        for now in Self.moments {
            let p = parser(now)
            let spoken = p.parse(SpokenTask.text(from: "Task, call the dentist tomorrow at four.") ?? "")
            let typed = p.parse("Call the dentist tomorrow at 4")
            XCTAssertEqual(spoken.title, "Call the dentist")
            XCTAssertEqual(spoken.dueDate, typed.dueDate, "\(now)")
            XCTAssertTrue(spoken.hasDueTime)
            let onlyTask = p.parse(SpokenTask.text(from: "Call the dentist tomorrow at four thirty.", onlyStartingWithTask: false) ?? "")
            XCTAssertEqual(onlyTask.dueDate, p.parse("Call the dentist tomorrow at 4:30").dueDate)
        }
    }

    // MARK: The words read as their digits do

    /// Each form said in words, and the digits that stand in its place.
    static let forms: [(words: String, digits: String)] = {
        var forms: [(String, String)] = [
            ("at four", "at 4"), ("at four thirty", "at 4:30"), ("at four fifteen", "at 4:15"), ("at four oh five", "at 4:05"),
            ("at four forty-five", "at 4:45"), ("at four forty five", "at 4:45"), ("at four-thirty", "at 4:30"),
            ("at twelve thirty", "at 12:30"), ("at nine fifty nine", "at 9:59"), ("at eleven ten", "at 11:10"),
            ("four pm", "4 pm"), ("four p.m.", "4 p.m."), ("four PM", "4 PM"), ("four p. m.", "4 p. m."),
            ("four thirty pm", "4:30 pm"), ("at four pm", "at 4 pm"), ("at four thirty a.m.", "at 4:30 a.m."),
            ("seven am", "7 am"), ("at twelve am", "at 12 am"),
            ("four o'clock", "at 4"), ("at four o'clock", "at 4"), ("four o\u{2019}clock", "at 4"), ("at four oclock", "at 4"),
            ("at four in the afternoon", "at 4 in the afternoon"), ("at six in the morning", "at 6 in the morning"),
            ("half past four", "at 4:30"), ("at half past four", "at 4:30"), ("quarter past four", "at 4:15"),
            ("at a quarter past four", "at 4:15"), ("quarter to five", "at 4:45"), ("at a quarter to five", "at 4:45"),
            ("at quarter to one", "at 12:45"), ("at half past twelve", "at 12:30"),
        ]
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
        for (k, word) in words.enumerated() {
            forms.append(("at \(word)", "at \(k + 1)"))
            forms.append(("\(word) pm", "\(k + 1) pm"))
            forms.append(("at \(word) fifteen", "at \(k + 1):15"))
        }
        return forms
    }()

    /// Sentences around a time ("{t}"): days, a part of the day, a repeat, a priority, a Group, a label, a reminder, a mark.
    static let sentences = [
        "Call mom {t}", "Call mom tomorrow {t}", "Call mom {t} tomorrow", "Call mom on friday {t}", "Dinner tonight {t}",
        "Call mom tonight {t}", "Wake up {t}", "Take pills every night {t}", "Water plants every day {t}",
        "Call mom {t} p1 #Work @errand", "Call mom {t}, then dinner", "Call mom {t} - urgent", "Call mom {t} with Sam",
        "Remind me {t} to call mom", "Call mom, remind me {t}", "Call mom tomorrow {t} !10 minutes before",
        "Call mom tomorrow {t} remind me 30 minutes before", "Call mom {t} !15m", "Call mom {t} every weekday",
        "Breakfast {t}", "Lunch {t} for an hour", "Call mom {t} tomorrow 5pm", "Call mom 5pm {t}",
    ]

    func testEveryFormReadsAsItsDigits() {
        for now in Self.moments {
            let p = parser(now)
            for sentence in Self.sentences {
                for form in Self.forms {
                    let said = sentence.replacingOccurrences(of: "{t}", with: form.words)
                    let typed = sentence.replacingOccurrences(of: "{t}", with: form.digits)
                    let typedReading = p.parse(typed)
                    // A time later in the text supersedes it: its words go back to the title as said.
                    let title = typedReading.title.replacingOccurrences(of: form.digits, with: form.words)
                    assertSameReading(p.parse(said), typedReading, title: title, said: said, typed: typed, now: now)
                }
            }
        }
    }

    /// Reminders read the same forms wherever their digits are read: "!at four thirty", "remind me at four".
    func testAReminderReadsTheWords() {
        let pairs = [
            ("Call mom !at four", "Call mom !at 4"), ("Call mom !at four thirty", "Call mom !at 4:30"),
            ("Call mom !four pm", "Call mom !4 pm"), ("Call mom tomorrow 9am !at four", "Call mom tomorrow 9am !at 4"),
            ("Call mom tomorrow at 9am !at four thirty", "Call mom tomorrow at 9am !at 4:30"),
            ("Pay rent !at nine am tomorrow", "Pay rent !at 9 am tomorrow"), ("remind me at four", "remind me at 4"),
            ("Call mom remind me at four", "Call mom remind me at 4"), ("Remind me tomorrow at four to call Sam", "Remind me tomorrow at 4 to call Sam"),
            ("Call mom at 9am, remind me at eight thirty", "Call mom at 9am, remind me at 8:30"),
            ("Call mom !tomorrow at four", "Call mom !tomorrow at 4"), ("Call mom tonight !at twelve", "Call mom tonight !at 12"),
        ]
        for now in Self.moments {
            let p = parser(now)
            for (said, typed) in pairs {
                assertSameReading(p.parse(said), p.parse(typed), said: said, typed: typed, now: now)
            }
        }
        XCTAssertEqual(ReminderPhrase(token: "remind me at four"), ReminderPhrase(token: "remind me at 4"))
        XCTAssertEqual(ReminderPhrase(token: "!at four thirty"), ReminderPhrase(token: "!at 4:30"))
        XCTAssertEqual(ReminderPhrase(token: "!four pm"), ReminderPhrase(token: "!4 pm"))
        XCTAssertNotNil(ReminderPhrase(token: "!at four thirty"))
    }

    /// The "!" list's phrase is the whole of "!at four thirty", as of "!at 4:30": a pick replaces all of it.
    func testTheBangPhraseCoversTheWords() {
        let said = "Call mom !at four thirty tomorrow"
        let word = ReminderSuggestions.bangWord(in: said, cursor: 11)
        XCTAssertEqual(word?.range, NSRange(location: 9, length: 15))
        XCTAssertNotNil(word?.typed)
        XCTAssertEqual(word?.typed, ReminderSuggestions.bangWord(in: "Call mom !at 4:30 tomorrow", cursor: 11)?.typed)
    }

    // MARK: The highlight and the tap

    func testTheHighlightCoversTheWordsAsTyped() {
        let text = "Call mom tomorrow at four thirty"
        let r = parser().parse(text)
        let time = r.tokens.first { $0.kind == .time }
        XCTAssertEqual(time?.text, "at four thirty")
        XCTAssertEqual(time.map { String(text[$0.range]) }, "at four thirty")
        assertDate(r.dueDate, 2026, 10, 22, 16, 30)
        for (said, lit) in [("Pick up half past four", "half past four"), ("Call mom four o'clock", "four o'clock"),
                            ("Call mom four p.m. tomorrow", "four p.m."), ("Call  mom at  four   thirty", "at  four   thirty")] {
            XCTAssertEqual(parser().parse(said).tokens.first { $0.kind == .time }?.text, lit, said)
        }
        // While it is typed: lit as soon as the hour is whole, as "at 4" is.
        XCTAssertEqual(parser().parse("Call mom at four", mode: .live).tokens.map(\.text), ["at four"])
    }

    func testATapMakesThemPlainWordsAgain() throws {
        let text = "Call mom tomorrow at four thirty"
        let p = parser()
        let time = try XCTUnwrap(p.parse(text).tokens.first { $0.kind == .time })
        let off = try XCTUnwrap(QuickAddDisabledPhrase(time, in: text))
        let r = p.parse(text, switchedOff: [off])
        XCTAssertEqual(r.title, "Call mom at four thirty")
        XCTAssertFalse(r.hasDueTime)
        assertDate(r.dueDate, 2026, 10, 22)
        XCTAssertEqual(r.tokens.map(\.text), ["tomorrow"])
        // A superseded spelled time goes back to the title as said.
        let later = p.parse("Call mom at half past four tomorrow 5pm")
        XCTAssertEqual(later.title, "Call mom at half past four")
        assertDate(later.dueDate, 2026, 10, 22, 17, 0)
    }

    // MARK: A name or a count stays

    /// Words that start a name or a count, whatever their capitals: nothing in them is read as a time.
    func testNamesAndCountsStay() {
        let lines = [
            "Dinner at Five Guys", "Dinner at five guys", "dinner at FIVE GUYS", "Stay at Four Seasons tomorrow",
            "Stay at four seasons tomorrow", "Meet at Six Flags", "Meet at six flags", "Decide at one point", "at one time",
            "two at a time", "look at three options", "Sell at ten percent", "be at one with it", "Be at one with nature",
            "Feel at one with the world", "Chapter four", "pick four numbers", "Pay rent at Four", "Lunch at One",
            "Grab snacks at seven eleven", "Work nine to five", "Open at nine to five", "Meeting at two to three",
            "Meet at one and the same time", "Buy four thirty dollar tickets", "Call mom at four fifteen people",
            "Five o'clock shadow trim", "shave the five o'clock shadow", "Prep the four o'clock meeting",
            "Book table for four people", "Run four miles", "Call at ten to five", "Call at five past six",
        ]
        for now in Self.moments {
            for line in lines {
                let r = parser(now).parse(line)
                XCTAssertFalse(r.hasDueTime, line)
                XCTAssertNil(r.reminderClock, line)
                XCTAssertFalse(r.tokens.contains { $0.kind == .time || $0.kind == .reminder }, line)
                XCTAssertEqual(r.title.split(separator: " ").count + r.tokens.flatMap { $0.text.split(separator: " ") }.count,
                               line.split(separator: " ").count, line)
            }
        }
    }

    /// Between an opening "remind me" and its "to", the words are read as typed: a name there is still a name.
    func testANameBetweenRemindMeAndToStays() {
        let r = parser().parse("Remind me tomorrow at Four to call mom")
        XCTAssertEqual(r.title, "Remind me at Four to call mom")
        assertDate(r.dueDate, 2026, 10, 22)
        XCTAssertFalse(r.hasDueTime)
        let said = parser().parse("Remind me tomorrow at four to call mom")
        XCTAssertEqual(said.title, "Call mom")
        assertDate(said.dueDate, 2026, 10, 22, 16, 0)
    }

    /// A number word with nothing that makes it a time is never read; am, pm or o'clock after it make it one without "at".
    func testBareFormsAreNotRead() {
        for line in ["four", "Four", "see four people", "Call mom four", "standup tom nine", "Call mom tomorrow four",
                     "Call mom four thirty", "Dinner tonight eight", "Call mom tonight at four sharp knives"] {
            let r = parser().parse(line)
            XCTAssertFalse(r.hasDueTime, line)
            XCTAssertFalse(r.tokens.contains { $0.kind == .time }, line)
        }
        XCTAssertTrue(parser().parse("standup tom nine am").hasDueTime)
        XCTAssertTrue(parser().parse("Four pm call with Sam").hasDueTime)
        XCTAssertTrue(parser().parse("Call mom four o'clock").hasDueTime)
    }

    /// What may follow an hour said with "at": the end, a mark, a minute, o'clock, am or pm, a part of the day, a day, another
    /// phrase, or a joining word; then it is a time.
    func testWhatMayFollow() {
        let read = [
            "Call mom at four", "Call mom at four.", "Call mom at four, then dinner", "Call mom at four - urgent",
            "Call mom at four tomorrow", "Call mom at four on friday", "Call mom at four next week", "Call mom at four in 2 days",
            "Call mom at four every day", "Call mom at four p1", "Call mom at four priority 2", "Call mom at four #Work",
            "Call mom at four @errand", "Call mom at four !10mb", "Call mom at four remind me 10 minutes before",
            "Call mom at four with Sam", "Call mom at four for an hour", "Call mom at four about the trip",
            "Call mom at four to plan", "Call mom at four and dad", "Call mom at four then dinner", "Meet at four at the cafe",
            "Call mom at four before dinner", "Call mom at four please", "Call mom at four in the afternoon",
            "Call mom at four in the morning", "Call mom at eleven at night", "Call mom at four this afternoon",
            "Lunch at one with Sam", "Call mom at twelve noon", "Call mom at four tonight",
        ]
        for line in read {
            XCTAssertTrue(parser().parse(line).hasDueTime, line)
            XCTAssertTrue(parser().parse(line).tokens.contains { $0.text.hasPrefix("at ") }, line)
        }
        let unread = ["Call mom at four sharp knives", "Call mom at four people", "Call mom at four guys tomorrow",
                      "Call mom at four in a row", "Call mom at four to five", "Ask at Four tomorrow"]
        for line in unread {
            XCTAssertFalse(parser().parse(line).tokens.contains { $0.kind == .time }, line)
        }
        // A mark ends the time: no minute is read after it.
        let marked = parser().parse("Call mom at four, thirty people coming")
        assertDate(marked.dueDate, 2026, 10, 21, 16, 0)
        XCTAssertEqual(marked.title, "Call mom thirty people coming")
        // A capital on a number word at the start of the text or of a sentence is not a name.
        XCTAssertTrue(parser().parse("Four pm call mom").hasDueTime)
        XCTAssertTrue(parser().parse("Call mom. Four pm, then dinner").hasDueTime)
    }

    func assertSameReading(_ said: QuickAddResult, _ typed: QuickAddResult, title: String? = nil, said s: String, typed t: String,
                           now: Date, file: StaticString = #filePath, line: UInt = #line) {
        let context = "\(s) | \(t) | \(now)"
        XCTAssertEqual(said.dueDate, typed.dueDate, context, file: file, line: line)
        XCTAssertEqual(said.hasDueTime, typed.hasDueTime, context, file: file, line: line)
        XCTAssertEqual(said.title, title ?? typed.title, context, file: file, line: line)
        XCTAssertEqual(said.priority, typed.priority, context, file: file, line: line)
        XCTAssertEqual(said.projectName, typed.projectName, context, file: file, line: line)
        XCTAssertEqual(said.labelNames, typed.labelNames, context, file: file, line: line)
        XCTAssertEqual(said.recurrence, typed.recurrence, context, file: file, line: line)
        XCTAssertEqual(said.reminderOffsetMinutes, typed.reminderOffsetMinutes, context, file: file, line: line)
        XCTAssertEqual(said.reminderFromNow, typed.reminderFromNow, context, file: file, line: line)
        XCTAssertEqual(said.reminderClock, typed.reminderClock, context, file: file, line: line)
        XCTAssertEqual(said.reminderDate, typed.reminderDate, context, file: file, line: line)
        XCTAssertEqual(said.tokens.map(\.kind), typed.tokens.map(\.kind), context, file: file, line: line)
        XCTAssertEqual(said.tokens.map(\.isSuperseded), typed.tokens.map(\.isSuperseded), context, file: file, line: line)
    }
}

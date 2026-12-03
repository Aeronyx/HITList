import XCTest
@testable import HITListCore

/// A bare hour said in words that opens a sentence (brief 195): round 38 read "four o'clock" and "four thirty" inside a
/// sentence and left the opening position alone, where a capital number word may be a name or a count. Worked out from
/// a corpus (`round-39/195/corpus/`):
/// - am or pm after it make it a time (read since round 38: "Four thirty pm call the bank");
/// - "o'clock" after it makes it a time where what follows may follow a time inside a sentence (the end, a mark, a day, a
///   phrase, a joining word), or where a day or repeat stands anywhere in the text ("Four o'clock dentist tomorrow"); not
///   before "shadow", "flowers", "news" or "somewhere" ("Five o'clock shadow trim");
/// - a minute after it makes it a time only where the end, a mark, a dash, a day or another phrase comes right after it
///   ("Five thirty tomorrow pick up the kids"; a mark or the end only with a day elsewhere, "Ten fifteen, call Sam
///   tomorrow"): never before a word ("One twenty page report",
///   "Four fifty cent stamps", "Three fifty for parking");
/// - a bare "Four" never is.
/// Each reads as "at" before its digits does: "Four o'clock dentist tomorrow" as "At 4 dentist tomorrow".
final class SpokenOpeningHourTests: XCTestCase {
    static let moments: [Date] = [(2026, 10, 21), (2026, 12, 31)]
        .flatMap { day in [(7, 0), (13, 0), (18, 30), (23, 50)].map { Fixed.date(day.0, day.1, day.2, $0.0, $0.1) } }

    func parser(_ now: Date = Fixed.now) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    func testTheListNamesEveryWord() {
        XCTAssertEqual(QuickAddParser.oclockNames, ["shadow", "shadows", "flower", "flowers", "news", "somewhere"])
    }

    /// Each sentence said, and the same with "at" and digits.
    static let pairs: [(said: String, typed: String)] = [
        ("Four o'clock dentist tomorrow", "At 4 dentist tomorrow"), ("Nine o'clock standup every weekday", "At 9 standup every weekday"),
        ("Eleven o'clock coffee with Ana on Friday", "At 11 coffee with Ana on Friday"), ("Six o'clock, dinner", "At 6, dinner"),
        ("Three o'clock call mom tomorrow p1", "At 3 call mom tomorrow p1"), ("One o'clock tomorrow haircut", "At 1 tomorrow haircut"),
        ("Lunch. Two o'clock dentist tomorrow", "Lunch. At 2 dentist tomorrow"), ("Eight o'clock", "At 8"),
        ("Tomorrow four o'clock dentist", "Tomorrow at 4 dentist"), ("Five thirty tomorrow pick up the kids", "At 5:30 tomorrow pick up the kids"),
        ("Ten fifteen, call Sam tomorrow", "At 10:15, call Sam tomorrow"),
        ("Twelve thirty - lunch with the team on Friday", "At 12:30 - lunch with the team on Friday"),
        ("Seven forty five p1 standup", "At 7:45 p1 standup"), ("Four thirty pm call the bank", "4:30 pm call the bank"),
        ("Seven am gym", "7 am gym"), ("Two o'clock with Sam tomorrow", "At 2 with Sam tomorrow"),
        ("Four o'clock dentist, remind me 30 minutes before tomorrow", "At 4 dentist, remind me 30 minutes before tomorrow"),
    ]

    func testEachReadsAsAtAndItsDigits() {
        for now in Self.moments {
            let p = parser(now)
            for (said, typed) in Self.pairs {
                SpokenHourTests().assertSameReading(p.parse(said), p.parse(typed), said: said, typed: typed, now: now)
            }
        }
    }

    func testTheBriefsSentences() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        let dentist = p.parse(SpokenTask.text(from: "Task, four o'clock dentist tomorrow.") ?? "")
        XCTAssertEqual(dentist.title, "dentist")
        assertDate(dentist.dueDate, 2026, 10, 22, 16, 0)
        XCTAssertEqual(dentist.tokens.map(\.text), ["Four o'clock", "tomorrow"])
        let bank = p.parse(SpokenTask.text(from: "Task, four thirty pm call the bank.") ?? "")
        XCTAssertEqual(bank.title, "call the bank")
        assertDate(bank.dueDate, 2026, 10, 21, 16, 30)
    }

    /// What is no time: a bare number, a count, a price, a name.
    func testWhatIsNoTime() {
        for line in ["Four", "Four people for dinner", "Four thirty call the bank", "One twenty page report", "Four fifty cent stamps",
                     "Six thirty gallon bags", "Two thirty second clips", "Three fifty for parking", "Two twenty dollar bills",
                     "Five ten pound weights", "Twelve fifteen year olds", "Ten twelve packs of soda", "Five o'clock shadow trim",
                     "Five o'clock shadow trim tomorrow", "Four o'clock flowers to plant", "Five o'clock news recap",
                     "Nine o'clock standup", "Seven eleven snacks", "Nine to five shift", "One on one with Sam",
                     "Two forty hour weeks", "Four-thirty call the bank", "Lunch. Four thirty call the bank"] {
            for now in Self.moments {
                let r = parser(now).parse(line)
                XCTAssertFalse(r.tokens.contains { $0.kind == .time }, line)
                XCTAssertFalse(r.hasDueTime, line)
            }
        }
    }

    /// Every word the parser reads in place of words as said stands for at least one of them, and together they are all
    /// of the time's words (review round 1, T3 and T7: without the one-word refusal or the "at" split the parser crashed
    /// on these sentences). A regression reads them wrong, in words, rather than crash.
    func testEveryStandInStandsForWordsAsSaid() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for line in ["Four-thirty tomorrow call the bank", "Five thirty tomorrow pick up the kids", "Four o'clock dentist tomorrow",
                     "Half past four tomorrow call mom", "Four-thirty pm call the bank", "Seven forty five p1 standup",
                     "Five o clock tomorrow run", "Quarter to five tomorrow call"] {
            let said = line.split(separator: " ").map(String.init)
            for time in p.spokenTimes(in: said) {
                XCTAssertFalse(time.standIns.isEmpty, line)
                for standIn in time.standIns { XCTAssertFalse(standIn.covers.isEmpty, line) }
                XCTAssertEqual(time.standIns.first?.covers.lowerBound, time.range.lowerBound, line)
                XCTAssertEqual(time.standIns.last?.covers.upperBound, time.range.upperBound, line)
            }
        }
        let oneWord = p.parse("Four-thirty tomorrow call the bank")
        XCTAssertEqual(oneWord.title, "Four-thirty call the bank")
        XCTAssertFalse(oneWord.hasDueTime)
        let split = p.parse("Five thirty tomorrow pick up the kids")
        XCTAssertEqual(split.tokens.map(\.text), ["Five thirty", "tomorrow"])
        assertDate(split.dueDate, 2026, 10, 22, 17, 30)
    }
}

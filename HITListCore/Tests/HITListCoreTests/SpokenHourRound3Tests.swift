import XCTest
@testable import HITListCore

/// Brief 185, third round (`round-38/185/ROUND-3.md` in the notes folder): the leading-time rule reads no count, age or
/// measure; the cooking rule is a temperature rule; a capital after a leading time is no name but an address; and every
/// member of every list the rule keeps is named by a test.
final class SpokenHourRound3Tests: XCTestCase {
    func parser(_ now: Date = Fixed.now) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    func read(_ text: String) -> QuickAddResult { parser().parse(SpokenTask.text(from: text) ?? text) }

    func assertNoTime(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in lines {
            let r = read(text)
            XCTAssertFalse(r.hasDueTime, text, file: file, line: line)
            XCTAssertFalse(r.tokens.contains { $0.kind == .time || $0.kind == .reminder }, text, file: file, line: line)
        }
    }

    func assertTime(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in lines {
            XCTAssertTrue(read(text).hasDueTime, text, file: file, line: line)
        }
    }

    // MARK: 1 (N1) A leading time reads no count, age or measure

    func testALeadingTimeReadsNoCountAgeOrMeasure() {
        assertNoTime(["Task, at six months, start solids.", "Task, at twelve years old, kids need a passport.",
                      "Task, at five years, renew the passport.", "Task, at ten weeks, book the scan.",
                      "Task, at three locations, check the stock.",
                      "at four corners meet Sam", "at two pounds", "at ten miles", "at four players", "at four people per table",
                      "at two each", "at one dollar each", "at one side of the house", "at one level", "At one with nature, plan a hike"])
        // After a leading day a plural is the task (the last refinement, `SpokenHourLastTests`).
        assertTime(["Task, tomorrow at two locations check stock.", "Task, on Friday at two shops look for a gift.",
                    "Task, every day at two tablets."])
        assertTime(["tomorrow at nine pick up Sam", "every Monday at nine team call", "tonight at eight watch the game",
                    "at seven, gym", "Tomorrow at four call the dentist", "Tomorrow at one with Sam lunch"])
    }

    /// Every word the rule names, and every spelling of a unit the parser reads.
    func testEachWordAfterALeadingTimeThatMakesItACount() {
        let units = ["years", "year", "yrs", "yr", "y", "months", "month", "mo", "mos", "weeks", "week", "wk", "wks", "w", "days",
                     "day", "d", "hours", "hour", "hrs", "hr", "minutes", "minute", "mins", "min"]
        let words = ["old", "each", "per", "dollar", "pound", "mile", "people", "side", "level"]
        for word in units + words {
            assertNoTime(["Tomorrow at two \(word) check stock", "At two \(word) check stock"])
        }
        // "place" is a verb as often ("tomorrow at three place the order"; the last refinement).
        assertTime(["Tomorrow at three place the order"])
        // A plural noun is a count where the time opens the text; these words ending in "s" are not plurals, and "'s" is a
        // name's.
        for word in ["dollars", "pounds", "miles", "players", "classes", "sales"] {
            assertNoTime(["At two \(word) check stock"])
        }
        for word in ["is", "was", "has", "does", "goes"] {
            assertTime(["At two \(word) fine"])
        }
        assertTime(["Tomorrow at four Sam's party"])
    }

    // MARK: 2 (N2) The cooking rule is a temperature rule

    func testOnlyATemperatureAfterACookingVerbIsNoTime() {
        assertNoTime(["Bake the cookies at three fifty for twelve minutes", "Roast the chicken at four twenty five for an hour",
                      "Preheat the oven at four fifty", "bake at three fifty", "Task, preheat at four twenty five."])
        for verb in ["bake", "baked", "roast", "roasted", "broil", "broiled", "preheat", "preheated"] {
            assertNoTime(["\(verb) the cookies at three twenty five", "\(verb) it at two fifty"])
            // An hour alone, or minutes that are no oven's, after the same verb: a time.
            assertTime(["\(verb) the cookies at four", "\(verb) the cookies at four thirty"])
        }
        // Every real time of the review's N2 list reads.
        assertTime(["Task, bake sale at ten thirty tomorrow.", "Task, pick up the roast at four thirty.",
                    "Task, roast dinner at six thirty.", "Task, baking class at seven thirty.",
                    "Task, bake a cake, then call mom at four thirty.", "Task, preheat the oven and call mom at five fifteen.",
                    "Task, oven timer at seven fifteen.", "Task, oven repair guy at two thirty tomorrow.",
                    "Task, Roast the turkey, guests arrive at five thirty.", "Task, turn on the oven at five.",
                    "Task, start selling at nine on Saturday.", "Task, garage sale, start selling at nine.",
                    "Task, bake at four tomorrow.", "Task, preheat oven at five thirty.", "Task, check the oven at six oh five."])
        // "oven" counts as a cooking word for a temperature (the last refinement).
        assertNoTime(["Put it in the oven at three fifty"])
        // A cooking word after a determiner is a thing, not a verb: "the roast".
        assertTime(["Pick up the roast at four fifty"])
        // Another clause between the verb and the time, or more than three words: a time.
        assertTime(["Bake the bread, then call mom at three fifty", "Bake it, call at three fifty",
                    "Bake the bread and then call Sam at three fifty"])
        // Hours from two to five only, minutes 25 or 50 only.
        assertTime(["Bake the cookies at one fifty", "Bake the cookies at six fifty", "Bake the cookies at three forty"])
    }

    // MARK: 3 A capital after a leading time; an address

    func testACapitalAfterALeadingTimeIsReadButAnAddressIsNot() {
        assertTime(["Tomorrow at four Sam's party", "On Friday at nine Zoom with the team", "tomorrow at two Dr. Patel",
                    "At four Mom's birthday call", "tomorrow at one Lunch with Sam", "tomorrow at nine drive to work"])
        for street in ["Street", "St", "Road", "Rd", "Lane", "Ln", "Avenue", "Ave", "Drive", "Way", "Boulevard", "Blvd", "Court",
                       "Place"] {
            assertNoTime(["tomorrow at five Main \(street) drop off the keys"])
            // The street word itself next: no address ("tomorrow at two Court hearing"; the last refinement).
            assertTime(["tomorrow at ten \(street) party"])
        }
        assertNoTime(["tomorrow at five main street drop off the keys", "tomorrow at ten Downing Street"])
        // The number words' own capitals, and the nouns, still protect names.
        assertNoTime(["Tomorrow at Four Seasons brunch", "Friday at five guys with Sam"])
    }

    // MARK: 4 (N3) Every member of every list

    func testEachDeterminerKeepsOclockAndMeridiemWords() {
        for word in ["the", "a", "an", "my", "your", "his", "her", "our", "their", "this", "that", "next", "each", "every"] {
            assertNoTime(["Prep for \(word) four o'clock", "Call \(word) one PM candidate", "Catch \(word) half past four"])
        }
        assertTime(["Prep for four o'clock", "Call mom four pm"])
    }

    func testEachJoiningWordJoins() {
        for (word, rest) in [("with", "Sam"), ("for", "an hour"), ("to", "plan"), ("and", "dad"), ("about", "the trip"),
                             ("then", "dinner"), ("at", "the cafe"), ("before", "dinner"), ("please", ""), ("sharp", ""),
                             ("if", "possible"), ("or", "so")] {
            assertTime(["Call mom at four \(word) \(rest)".trimmingCharacters(in: .whitespaces)])
        }
        // And nothing else: a word that is none of these and no phrase leaves the hour as words.
        assertNoTime(["Call mom at four apples"])
    }

    func testEachBeingWordAndContractionMakesASaying() {
        for word in ["be", "is", "am", "are", "was", "were", "been", "being", "feel", "feels", "felt", "feeling", "become",
                     "becomes", "became", "becoming", "I'm", "he's", "we're", "I\u{2019}m", "he\u{2019}s", "we\u{2019}re"] {
            assertNoTime(["Sam \(word) at one with it"])
        }
        assertTime(["Lunch at one with Sam"])
    }

    func testEachWordBeforeAtMakesACount() {
        for word in ["look", "looking", "looked", "tied", "leading", "trailing", "sell", "sold", "priced", "capped"] {
            assertNoTime(["Game \(word) at two"])
        }
        for word in ["selling", "oven", "baking", "bake", "roast"] {
            assertTime(["Start \(word) at nine"])
        }
    }

    func testEachSayingNounAfterALeadingTime() {
        for noun in ["point", "time", "go", "once", "first", "stage", "of", "or", "a", "an", "the", "end", "glance", "sitting",
                     "percent", "hundred", "thousand", "seasons", "guys", "flags", "remove", "step"] {
            assertNoTime(["Tomorrow at one \(noun) xyzzy", "At one \(noun) xyzzy"])
        }
        // Words ending in "s" are held by the plural rule where the time opens the text (after a leading day, the task).
        for noun in ["points", "times", "dollars", "bucks", "cents", "plus", "minus", "steps"] {
            assertNoTime(["At one \(noun) xyzzy"])
        }
        // "am" there is the verb ("At one am I right"), not the morning.
        assertNoTime(["At one am I right"])
    }

    func testEachNarrowedJoin() {
        for rest in ["and two", "and 3", "and a half", "and under", "and up", "and over", "at once", "at a time", "to five", "to 5"] {
            assertNoTime(["Call mom at four \(rest)"])
        }
    }
}

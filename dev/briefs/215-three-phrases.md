# 215: three phrases the parser reads wrongly

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 39 record and its line on words said aloud,
the Round 40 block), then brief 195 and its record in `dev/briefs/ROUND-39.md`, then core's `DateExpression.swift`,
`QuickAddParser.swift`, `QuickAddParser+Repeats.swift`, `QuickAddParser+SpokenDays.swift`,
`QuickAddParser+Weekdays.swift` and their tests (`SpokenSpan*Tests`, `QuickAddParserTests`).

Round 39's speech review confirmed three readings that 0.9.21 already had wrong, and they are still wrong:

| Typed or said | Read today | Should be |
|---|---|---|
| "Water plants every third day" | monthly, on the 3rd | every 3 days |
| "Call Sam a week from Friday" | this Friday | the Friday after the coming one (the coming Friday plus 7 days) |
| "Renew pass 21 days from today" | today | today plus 21 days |

## The rule

A wrong date is worse than a date missed: what the rules below do not name stays words in the title, as brief 195
left it.

1. **An ordinal before a unit is a count.** "every third day", "every 3rd day", "every second week", "every fourth
   month", "every 2nd year": every N of that unit. An ordinal alone or before the month's day stays what it is
   ("every 3rd", "every third" → monthly on the 3rd, as Todoist reads it), and an ordinal before a weekday stays what
   it is today ("every third Friday": say what that is today and leave it). "every other day" is unchanged.
2. **A span from a day.** `<span> from <day>` is that day plus the span, where the span is "a", "an", "one" or a
   number (digits, or the number words brief 195 reads) with day(s), week(s) or month(s), and the day is "today",
   "tomorrow", "now" (as today) or a weekday's name (read as that name alone is read, then moved). "a week from
   Friday", "two weeks from Monday", "3 days from tomorrow", "21 days from today", "a month from today". A time after
   it still attaches ("a week from Friday at 3pm"). Anything else after "from" ("a week from the meeting") is words.
3. **The whole phrase is one box** in the title, so tapping it off gives the words back, and Quick Add's suggestions
   do not offer half of it.
4. **Typed and said alike**: the keyboard, dictation, Siri's and the ring's path (`SpokenTask`: do not edit that file;
   if the spoken path needs a change there, write the diff into your scratchpad folder and say so).
5. **Nothing else changes its reading.** Prove it with a corpus, old beside new (brief 195 and the handbook say how:
   `git archive` of master and of your tree into a throwaway package each), a few hundred realistic titles at several
   moments (a Friday, a Sunday night, the last day of a month, across a clock change), every field compared. List
   every title whose reading changed; each must be one this brief names.
6. Every list in the parser has a test naming each member: a word you add to one is added to its test.

## Yours, and not

Yours: core's `DateExpression.swift` and `QuickAddParser*.swift`, their tests; one example line of
`HITList/Views/Help/QuickAddGuide.swift` if an example there is now wrong or worth adding (214 has that file's lines
on reminders: keep to yours and name it).

Not yours: `SpokenTask.swift`, `RecurrenceRule.swift` beyond reading it, anything in the app but that one line.

## Proof

- A failing test first for each of the three rows of the table.
- Tests for each form in items 1 and 2, at the moments item 5 names, and for what must stay words.
- The corpus's result, with the number of titles, the moments, and the list of changed readings.
- `swift test --package-path HITListCore` whole, and the app's parser tests on the iPhone simulator if a file outside
  core changed.

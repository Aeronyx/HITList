import Foundation

// What quick add's microphone hears is a sentence as a transcriber writes it (round 44, brief 237). Two of its habits hid a task's time
// from the parser, or left a mark in its title.
extension QuickAddParser {
    /// Clock times as quick add reads them. Apple's transcribers write "nine thirty" as "9:30", "9.30" or "930", by the model:
    /// "9.30 a.m." → "9:30 am", "at 5.30" → "at 5:30", "at 745 p.m." → "at 7:45 pm".
    ///
    /// Only what can be nothing but a clock: with am or pm after it, or, for "5.30", after "at". "Costs 5.30", "at 745 Main Street" and
    /// "version 9.15" stay. So do two numbers with a space between them: "January 5 10 AM" is a day and an hour.
    public static func clocksReadable(in text: String) -> String {
        var text = text
        for (pattern, template) in [
            // The dots of "p.m." first: they would keep the rest from ending where a word does.
            (#"(?<=\d)(\s?)([AaPp])\.\s?[Mm](?:\.|\b)"#, "$1$2m"),
            (#"(?<![\d.:])(1[0-2]|0?[1-9])\.?([0-5]\d)(\s?[AaPp][Mm])\b"#, "$1:$2$3"),
            (#"(?<=\b[Aa]t )([01]?\d|2[0-3])\.([0-5]\d)(?![\d%:]|\.\d)"#, "$1:$2"),
        ] {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return text
    }

    /// `text` without the full stop a pause left at the end of its title: "Buy milk. Tomorrow at 4 pm" is "Buy milk", as it is without
    /// the pause. A stop inside a title stays ("Buy milk. And eggs"), and so does everything where the reading would change.
    public func droppingPause(in text: String) -> String {
        let reading = parse(text)
        guard reading.title.last == ".", reading.title.dropLast().last != "." else { return text }
        var search = text.startIndex..<text.endIndex
        while let stop = text.range(of: ". ", options: .backwards, range: search) {
            var without = text
            without.remove(at: stop.lowerBound)
            var check = parse(without)
            if check.title == reading.title.dropLast() {
                check.title = reading.title
                check.tokens = reading.tokens
                return check == reading ? without : text
            }
            search = text.startIndex..<stop.lowerBound
        }
        return text
    }
}

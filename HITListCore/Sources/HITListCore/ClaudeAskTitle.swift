import Foundation

/// A title as "Ask HITList" compares it (brief 216, second round).
///
/// The rule above all: a request that names a task changes that very task or nothing. So a title is a task's only when it
/// is the same text, whatever its capital letters, its spaces and the marks at its ends. Emoji, symbols, accents, "my"
/// and "the" all count: "📞 Mom" is not "🎁 Mom", "Study C#" is not "Study C++", "My taxes" are not "Taxes".
public struct ClaudeAskTitle: Equatable, Sendable {
    /// Lower case, one space at a time, without the characters that draw nothing.
    public let whole: String
    /// `whole` without the marks a sentence has at its ends, which people leave out and assistants add ("Buy milk." for
    /// "Buy milk"); all of it when there is nothing else.
    public let bare: String

    public init(_ title: String) {
        var text = Self.plain(title).lowercased()
        // Three dots at the end are one mark, and it stays: it ends what a reply cut short, which is not the whole title.
        if text.hasSuffix("...") { text = String(text.reversed().drop { $0 == "." }.reversed()) + "…" }
        whole = text
        let inner = text.trimmingCharacters(in: Self.endMarks)
        bare = inner.isEmpty ? whole : inner
    }

    /// Never "#", "+", "%" or a bracket: those are part of a name.
    private static let endMarks = CharacterSet(charactersIn: " .,;:!?¿¡\"“”„«»'‘’`")

    private static func plain(_ title: String) -> String {
        // Most titles, by the thousand: nothing in them needs a closer look.
        let isPlain = title.utf8.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
        return ClaudeAskReader.oneLine(isPlain ? title : ClaudeAskMask.visible(title, lines: false))
    }
}

/// One change "Ask HITList" itself made, kept for an hour: Duet waits 45 seconds and may ask the same again, and what was
/// done is then told as done, never done to another task of that title, nor twice to one that repeats. By the task's id
/// and two numbers made from its title, never by its words.
public struct ClaudeAskWrite: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case done, moved, renamed }

    public static let lifetime: TimeInterval = 60 * 60
    /// More than anyone asks for in an hour.
    static let most = 200

    public let id: String
    public let kind: Kind
    public let at: Date
    /// The date the task had before, as the connector writes it: on it again, the task was put back by Undo.
    public let due: String?
    let whole: UInt64
    let bare: UInt64

    /// `title`: the one the task had before the change.
    public init(_ kind: Kind, id: String, title: String, due: String?, at: Date) {
        let key = ClaudeAskTitle(title)
        self.id = id
        self.kind = kind
        self.at = at
        self.due = due
        whole = Self.number(of: key.whole)
        bare = Self.number(of: key.bare)
    }

    /// Either way of the clock: one set back does not make an old change a new one's.
    public func isLate(at now: Date) -> Bool { abs(now.timeIntervalSince(at)) > Self.lifetime }

    /// `writes` and one more, without the ones an hour old.
    public static func adding(_ write: ClaudeAskWrite, to writes: [ClaudeAskWrite], at now: Date) -> [ClaudeAskWrite] {
        (writes.filter { !$0.isLate(at: now) } + [write]).suffix(most)
    }

    func hasTitle(_ title: ClaudeAskTitle, _ level: ClaudeAskMeaning.Level) -> Bool {
        level == .whole ? whole == Self.number(of: title.whole) : bare == Self.number(of: title.bare)
    }

    /// FNV-1a: the same number for the same text in every run of the app, which Swift's own hash is not.
    private static func number(of text: String) -> UInt64 {
        text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }
}

/// What a title asked for means, among the tasks Claude may see. One title on two tasks is never settled here, and a
/// likeness is only ever offered.
public enum ClaudeAskMeaning: Equatable, Sendable {
    /// The one open task of that title, by its place in `open`.
    case one(Int)
    /// Open tasks of that title, for the person to choose from: several of them; or `isAfterAnother`, any number, when a
    /// task of that very title was done, moved or renamed within the hour, which may be the one that is meant.
    case choose([Int], isAfterAnother: Bool)
    /// No open task has it, and one that is done does, by its place in `completed`.
    case done(Int)
    /// No open task has it any more: what this action itself did to the one that had.
    case changed(ClaudeAskWrite)
    /// No task has it. These open ones come close, the likeliest first.
    case near([Int])
    case none

    public struct Candidate: Equatable, Sendable {
        public let id: String
        public let title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    enum Level: CaseIterable { case whole, bare }

    /// At most this many likely ones are offered.
    public static let nearLimit = 5

    /// `lately`: the tasks done within the hour, by anyone. `writes`: what this action changed within the hour.
    /// `completed`: every task that is done, the last one done first; asked for only when no open one has the title.
    public static func of(_ asked: String, open: [Candidate], lately: [Candidate], writes: [ClaudeAskWrite],
                          completed: () throws -> [Candidate]) rethrows -> ClaudeAskMeaning {
        let title = ClaudeAskTitle(asked), titles = open.map { ClaudeAskTitle($0.title) }
        guard !title.whole.isEmpty else { return .none }
        var done: [ClaudeAskTitle]?
        // To the letter first: "Mom!" that is done is not "Mom?" that is open.
        for level in Level.allCases {
            let same = titles.indices.filter { titles[$0].isSame(as: title, level) }
            let ids = Set(same.map { open[$0].id })
            let written = writes.last { !ids.contains($0.id) && $0.hasTitle(title, level) }
            if !same.isEmpty {
                let isAfterAnother = written != nil
                    || lately.contains { !ids.contains($0.id) && ClaudeAskTitle($0.title).isSame(as: title, level) }
                return same.count == 1 && !isAfterAnother ? .one(same[0]) : .choose(same, isAfterAnother: isAfterAnother)
            }
            if let written { return .changed(written) }
            let finished = try done ?? completed().map { ClaudeAskTitle($0.title) }
            done = finished
            if let index = finished.firstIndex(where: { $0.isSame(as: title, level) }) { return .done(index) }
        }
        let near = near(asked, among: open.map(\.title))
        return near.isEmpty ? .none : .near(near)
    }

    // MARK: Likenesses

    /// The titles that come close to `asked`, in their order, after those a reply shows as `asked` itself: all of its
    /// words in the title, or all of the title's in it. Both as they are and as a reply writes them (`ClaudeAskMask`),
    /// which is all Claude has seen of them.
    public static func near(_ asked: String, among titles: [String]) -> [Int] {
        let wanted = ClaudeAskTitle(asked), words = words(in: ClaudeAskMask.withoutMasks(asked))
        var shownAsIt: [Int] = [], close: [Int] = []
        for (index, title) in titles.enumerated() {
            let shown = ClaudeAskMask.plain(title)
            if ClaudeAskReply.titleLengths.contains(where: { ClaudeAskTitle(ClaudeAskMask.cut(shown, to: $0)) == wanted }) {
                shownAsIt.append(index)
            } else if isClose(words, self.words(in: title)) || isClose(words, self.words(in: ClaudeAskMask.withoutMasks(shown))) {
                close.append(index)
            }
        }
        return Array((shownAsIt + close).prefix(nearLimit))
    }

    private static func isClose(_ asked: Set<String>, _ title: Set<String>) -> Bool {
        !asked.isEmpty && !title.isEmpty && (asked.isSubset(of: title) || title.isSubset(of: asked))
    }

    /// The words that say something, whatever their accents.
    static func words(in text: String) -> Set<String> {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = folded.filter { !"'’ʼ`".contains($0) }.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        return Set(words).subtracting(smallWords)
    }

    private static let smallWords: Set<String> = [
        "the", "a", "an", "to", "my", "of", "for", "and", "in", "on", "at", "with", "is", "it", "task", "tasks", "item", "please",
    ]
}

extension ClaudeAskTitle {
    func isSame(as other: ClaudeAskTitle, _ level: ClaudeAskMeaning.Level) -> Bool {
        level == .whole ? whole == other.whole : bare == other.bare
    }
}

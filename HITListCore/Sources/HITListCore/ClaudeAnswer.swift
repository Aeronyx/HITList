import Foundation

/// A tool's answer as Claude reads it (brief 222): JSON on one line, its fields in the order they were put in, so that a
/// task begins with its title and its dates and nothing is spent on indentation. (`JSONValue` is for what the ends of the
/// connector say to each other; it sorts its keys.)
public enum ClaudeAnswer: Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case string(String)
    case array([ClaudeAnswer])
    case object(Fields)

    /// An object's fields in their order. One set to nil is left out: what is a default is never said.
    public struct Fields: Equatable, Sendable {
        public struct Field: Equatable, Sendable {
            public let name: String
            public var value: ClaudeAnswer
        }

        public private(set) var all: [Field] = []

        public init() {}

        public var isEmpty: Bool { all.isEmpty }

        /// A new name goes to the end; a name that is there keeps its place.
        public subscript(name: String) -> ClaudeAnswer? {
            get { all.first { $0.name == name }?.value }
            set {
                let index = all.firstIndex { $0.name == name }
                switch (index, newValue) {
                case (let index?, let value?): all[index].value = value
                case (let index?, nil): all.remove(at: index)
                case (nil, let value?): all.append(Field(name: name, value: value))
                case (nil, nil): break
                }
            }
        }

        /// `other`'s fields after these; one of the same name takes the place of the one here.
        public mutating func add(_ other: Fields) {
            for field in other.all { self[field.name] = field.value }
        }
    }

    // MARK: Reading it back (tests, and an answer that is cut to its limit)

    public subscript(name: String) -> ClaudeAnswer? {
        if case .object(let fields) = self { return fields[name] }
        return nil
    }

    public var stringValue: String? { if case .string(let text) = self { return text }; return nil }

    // MARK: Writing

    /// The most characters any answer has: what the relay hands on whole (ROUND-42).
    public static let limit = 140_000

    /// Characters as the relay counts them (UTF-16, as JavaScript does).
    public static func length(_ text: String) -> Int { text.utf16.count }

    /// Compact JSON, one line.
    public var text: String {
        var out = ""
        write(to: &out)
        return out
    }

    private func write(to out: inout String) {
        switch self {
        case .bool(let value): out += value ? "true" : "false"
        case .int(let value): out += String(value)
        case .string(let value): Self.write(value, to: &out)
        case .array(let values):
            out += "["
            for (index, value) in values.enumerated() {
                if index > 0 { out += "," }
                value.write(to: &out)
            }
            out += "]"
        case .object(let fields):
            out += "{"
            for (index, field) in fields.all.enumerated() {
                if index > 0 { out += "," }
                Self.write(field.name, to: &out)
                out += ":"
                field.value.write(to: &out)
            }
            out += "}"
        }
    }

    /// A string in quotes: only what JSON must escape is escaped, so a title reads as it was written.
    private static func write(_ value: String, to out: inout String) {
        out += "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }

    // MARK: Fitting

    /// The longest each of these texts may be for all of them to fit in `room`: the short ones whole, the long ones cut
    /// to one length. `Int.max` when they fit as they are.
    public static func longest(_ lengths: [Int], in room: Int) -> Int {
        guard lengths.reduce(0, +) > room else { return .max }
        var left = max(0, room)
        let sorted = lengths.sorted()
        for (index, length) in sorted.enumerated() {
            let share = left / (sorted.count - index)
            if length > share { return share }
            left -= length
        }
        return .max
    }
}

extension ClaudeAnswer: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
                        ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: ClaudeAnswer...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, ClaudeAnswer)...) { self = .object(Fields(elements)) }
}

extension ClaudeAnswer.Fields: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, ClaudeAnswer)...) { self.init(elements) }

    init(_ elements: [(String, ClaudeAnswer)]) {
        for (name, value) in elements { self[name] = value }
    }
}

import Foundation
import XCTest

/// Brief 245 (George: "Stop using British spellings like 'colour'"): what a person can read is American. Reads every string in
/// the sources (the app, its widgets, its share card, Siri's phrases, what Claude is told), the public pages, and what the two
/// scripts print that a person runs. Comments and names in code are nobody's reading and are not looked at.
///
/// A word that has to stay British goes into `allowed`, with why.
final class AmericanSpellingTests: XCTestCase {
    /// Where a British word is right, by file and word.
    private static let allowed: [(file: String, word: String, why: String)] = [
        ("ClaudeListFields.swift", "colour", "what Claude may write is understood, and answered as color"),
        ("ClaudeToolHandler+Organizing.swift", "grey", "the same for a color's name"),
        ("ClaudeAskRequest.swift", "tick", "\"tick off Buy milk\" is understood, as \"check off\" is"),
        ("TodoistColors.swift", "grey", "Todoist's own name for it"),
        ("Holidays.swift", "autumn", "what -forceHoliday takes beside fall"),
        ("CompanionCharacter.swift", "ticks", "the beats of a creature's motion, in the checker's notes"),
        ("CHANGELOG.md", "ticks", "the beats of a creature's motion, and a clock's"),
        ("CHANGELOG.md", "tick", "the light tap of the Taptic Engine"),
        ("worker.js", "tick", "the name of a function"),
    ]

    private static let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func testEveryStringInTheSourcesIsAmerican() throws {
        var files = 0, strings = 0, found: [String] = []
        for folder in ["HITList", "HITListWidgets", "HITListShare", "HITListMCP", "HITListCore/Sources"] {
            let walker = try XCTUnwrap(FileManager.default.enumerator(at: Self.checkout.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let url as URL in walker where url.pathExtension == "swift" {
                files += 1
                for literal in SwiftStrings.all(in: [UInt8](try Data(contentsOf: url))) {
                    strings += 1
                    found += Self.british(in: literal.text, file: url.lastPathComponent, line: literal.line)
                }
            }
        }
        XCTAssertGreaterThan(files, 300, "the sources were found")
        XCTAssertGreaterThan(strings, 5000, "and their strings")
        XCTAssertEqual(found, [], "American, please")
    }

    func testThePagesAndTheScriptsAreAmerican() throws {
        var pages = ["README.md", "CHANGELOG.md", "HITList/Info.plist", "HITListWidgets/Info.plist", "HITListShare/Info.plist", "relay/stream-inbox/README.md",
                     "scripts/release.sh", "relay/stream-inbox/setup.sh", "relay/stream-inbox/worker.js", "relay/stream-inbox/connector.js"]
        pages += try FileManager.default.contentsOfDirectory(atPath: Self.checkout.appendingPathComponent("docs").path)
            .filter { $0.hasSuffix(".md") }.map { "docs/" + $0 }
        var read = 0, found: [String] = []
        for page in pages {
            guard let text = try? String(contentsOf: Self.checkout.appendingPathComponent(page), encoding: .utf8) else { continue }
            read += 1
            // A comment in a script is nobody's reading.
            let comment = page.hasSuffix(".sh") ? "#" : page.hasSuffix(".js") ? "//" : nil
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if let comment, line.drop(while: { $0 == " " }).hasPrefix(comment) { continue }
                found += Self.british(in: String(line), file: (page as NSString).lastPathComponent, line: number + 1)
            }
        }
        XCTAssertGreaterThan(read, 8)
        XCTAssertEqual(found, [], "American, please")
    }

    private static func british(in text: String, file: String, line: Int) -> [String] {
        Spelling.words(in: text).compactMap { word in
            guard let american = Spelling.american(for: word), !allowed.contains(where: { $0.file == file && $0.word == word }) else { return nil }
            let said = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(140)
            return "\(file):\(line): \"\(word)\" is \"\(american)\" here: \(said)"
        }
    }

    // MARK: That it would find one

    func testTheRulesKnowABritishWordFromOneThatIsAlike() {
        for (british, american) in ["colour": "color", "Colours": "colors", "recoloured": "recolored", "grey": "gray", "centred": "centered", "Centre": "center",
                                    "favourites": "favorites", "neighbour": "neighbor", "behaviour": "behavior", "organise": "organize", "recognised": "recognized",
                                    "synchronising": "synchronizing", "organisation": "organization", "analyse": "analyze", "cancelled": "canceled",
                                    "labelling": "labeling", "traveller": "traveler", "cancellable": "cancelable", "licence": "license", "towards": "toward",
                                    "whilst": "while", "ticked": "checked", "autumn": "fall", "kilometres": "kilometers", "dialled": "dialed"] {
            XCTAssertEqual(Spelling.words(in: british).map(Spelling.american), [american], british)
        }
        let alike = """
            color gray center canceled cancellation labeled rolled called filled controlled spelling telling promise otherwise likewise raised rising exercise \
            advise surprise precise noise revise supervise compromise disguise wise clockwise analyses promised four hour your tour contour pour course source \
            sticker ticket stick pretend license toward license fortune rebelled propelled modeled installed fulfilled enterprise franchise phrase
            """
        for word in Spelling.words(in: alike) { XCTAssertNil(Spelling.american(for: word), word) }
    }

    func testTheReaderFindsEveryKindOfStringAndNoComment() {
        let source = #####"""
            // a colour in a comment
            /* and "colour" /* in a nested */ one */
            let a = "one \(count == 1 ? "two" : "three (3)") four" // "five"
            let b = #"six \(seven) "eight""#
            let c = """
                nine
                "ten" \
                eleven
                """, d = "", e = "twelve \"thirteen\" \u{1F3A8}", f = ##"four#teen"##
            let g = '"'
            let h = "fifteen"
            """#####
        let found = SwiftStrings.all(in: [UInt8](source.utf8))
        let words = found.flatMap { Spelling.words(in: $0.text) }
        XCTAssertEqual(Set(words), ["one", "two", "three", "four", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "teen", "fifteen"])
        XCTAssertEqual(found.first { $0.text.contains("nine") }?.line, 5)
        XCTAssertEqual(found.last?.line, 11)
    }
}

/// What is British about a word.
private enum Spelling {
    /// The words of a text, in small letters: letters alone, so "#colour" and "colour," are "colour".
    static func words(in text: String) -> [String] {
        var words: [String] = [], word: [UInt8] = []
        for byte in text.utf8 {
            let small = byte | 0x20
            if (0x61...0x7A).contains(small), byte < 0x80 {
                word.append(small)
            } else if !word.isEmpty {
                words.append(String(decoding: word, as: UTF8.self))
                word = []
            }
        }
        if !word.isEmpty { words.append(String(decoding: word, as: UTF8.self)) }
        return words
    }

    /// The American for a British word; nil for every other.
    static func american(for word: String) -> String? {
        if let other = whole[word] { return other }
        guard word.utf8.count >= 5 else { return nil }
        for (british, american) in parts where word.contains(british) { return word.replacingOccurrences(of: british, with: american) }
        if !alike.contains(word) {
            for (british, american) in endings where word.hasSuffix(british) { return word.dropLast(british.count) + american }
        }
        for ending in ["led", "ling", "lings", "ler", "lers", "lable"] where word.hasSuffix("l" + ending) {
            let stem = String(word.dropLast(ending.count))
            if oneL.contains(stem) || stem.hasPrefix("un") && oneL.contains(String(stem.dropFirst(2))) { return stem.dropLast() + ending }
        }
        return nil
    }

    private static let whole: [String: String] = [
        "grey": "gray", "greys": "grays", "greyed": "grayed", "greyish": "grayish", "greyscale": "grayscale",
        "whilst": "while", "amongst": "among", "towards": "toward", "afterwards": "afterward", "anticlockwise": "counterclockwise",
        "tick": "check", "ticks": "checks", "ticked": "checked", "ticking": "checking", "untick": "uncheck", "unticked": "unchecked", "unticking": "unchecking",
        "autumn": "fall", "fortnight": "two weeks", "fortnightly": "every two weeks", "mum": "mom", "mums": "moms",
        "licence": "license", "licences": "licenses", "defence": "defense", "offence": "offense", "pretence": "pretense",
        "practise": "practice", "practised": "practiced", "practising": "practicing", "learnt": "learned", "spelt": "spelled",
        "catalogue": "catalog", "catalogues": "catalogs", "analogue": "analog", "cheque": "check", "cheques": "checks",
        "programme": "program", "programmes": "programs", "tyre": "tire", "tyres": "tires", "ageing": "aging",
        "judgement": "judgment", "judgements": "judgments", "acknowledgement": "acknowledgment", "acknowledgements": "acknowledgments",
        "fulfil": "fulfill", "fulfils": "fulfills", "fulfilment": "fulfillment", "enrol": "enroll", "enrolment": "enrollment",
        "instalment": "installment", "instalments": "installments", "skilful": "skillful", "wilful": "willful", "storey": "story",
        "sceptical": "skeptical", "mould": "mold", "moustache": "mustache", "pyjamas": "pajamas", "cosy": "cozy", "draught": "draft",
        "kerb": "curb", "hob": "stove", "artefact": "artifact", "artefacts": "artifacts", "maths": "math", "jewellery": "jewelry", "marvellous": "marvelous",
        "aluminium": "aluminum", "aeroplane": "airplane", "focussed": "focused", "focussing": "focusing", "enquiry": "inquiry", "enquiries": "inquiries",
        "postcode": "ZIP code", "rubbish": "trash", "petrol": "gas", "lorry": "truck", "sulphur": "sulfur", "speciality": "specialty",
    ]

    /// Wherever they stand in a word: "coloured", "discolour", "centred", "millimetre".
    private static let parts: [(String, String)] = [
        "colour", "favour", "honour", "behaviour", "neighbour", "labour", "humour", "rumour", "flavour", "harbour", "vapour", "armour", "odour",
        "savour", "endeavour", "parlour", "splendour", "vigour", "rigour", "candour", "clamour", "demeanour",
    ].map { ($0, $0.replacingOccurrences(of: "our", with: "or")) } + [
        ("centred", "centered"), ("centring", "centering"), ("centre", "center"), ("theatre", "theater"), ("litre", "liter"), ("metre", "meter"),
        ("fibre", "fiber"), ("sombre", "somber"), ("spectre", "specter"), ("calibre", "caliber"), ("manoeuvr", "maneuver"),
    ]

    private static let endings: [(String, String)] = [
        ("ise", "ize"), ("ises", "izes"), ("ised", "ized"), ("ising", "izing"), ("iser", "izer"), ("isers", "izers"), ("isation", "ization"),
        ("isations", "izations"), ("isable", "izable"), ("yse", "yze"), ("yses", "yzes"), ("ysed", "yzed"), ("ysing", "yzing"),
    ]

    /// Words with those endings that are the same on both sides of the ocean.
    private static let alike: Set<String> = Set("""
        advertise advertises advertised advertising advise advises advised advising adviser advisable analyses anise appraise apprise arise arises arising \
        braise bruise bruised chaise chise circumcise clockwise comprise comprises comprised comprising compromise compromises compromised compromising concise \
        counterclockwise cruise cruises cruising crosswise demise despise devise devises devised devising disease disguise disguises disguised disguising \
        edgewise enterprise enterprises excise exercise exercises exercised exercising expertise franchise guise improvise improvises improvised improvising \
        incise lengthwise liaise likewise malaise merchandise miser moist noise noises otherwise pairwise paradise piecewise poise poised praise praises praised \
        praising precise premise premises prise promise promises promised promising raise raises raised raising raiser reprise revise revises revised revising \
        rise rises rising riser risers sunrise sunrises moonrise stormrise supervise supervises supervised supervising surmise surprise surprises surprised \
        surprising raresurprises stepwise televise televised treatise unwise vise wise wiser arisen bitwise
        """.split(separator: " ").map(String.init))

    /// Verbs that keep one l in American: "canceled", "labeling", "traveler".
    private static let oneL: Set<String> = Set("""
        cancel label travel model signal total fuel level marvel dial channel funnel quarrel tunnel panel pencil counsel equal initial marshal swivel ravel \
        shovel tassel towel grovel revel rival stencil chisel duel libel parcel pedal pummel yodel bevel snorkel barrel carol jewel spiral symbol trial
        """.split(separator: " ").map(String.init))
}

/// Every string literal of a Swift source, comments left out: enough of the language for that, and no more.
private struct SwiftStrings {
    private let source: UnsafeBufferPointer<UInt8>
    private var at = 0
    private var line = 1
    private var found: [(text: String, line: Int)] = []

    static func all(in source: [UInt8]) -> [(text: String, line: Int)] {
        source.withUnsafeBufferPointer { buffer in
            var reader = SwiftStrings(source: buffer)
            reader.code(until: nil)
            return reader.found
        }
    }

    private init(source: UnsafeBufferPointer<UInt8>) { self.source = source }

    private func byte(_ ahead: Int = 0) -> UInt8 { at + ahead < source.count ? source[at + ahead] : 0 }
    private static let quote = UInt8(ascii: "\""), hash = UInt8(ascii: "#"), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")
    private static let backslash = UInt8(ascii: "\\"), newline = UInt8(ascii: "\n"), open = UInt8(ascii: "("), close = UInt8(ascii: ")")

    /// Code, up to the end or, inside an interpolation, to the parenthesis that closes it.
    private mutating func code(until end: UInt8?) {
        var depth = 0
        while at < source.count {
            let now = source[at]
            switch now {
            case Self.newline:
                line += 1
                at += 1
            case Self.slash where byte(1) == Self.slash:
                while at < source.count, source[at] != Self.newline { at += 1 }
            case Self.slash where byte(1) == Self.star:
                comment()
            case Self.quote:
                literal(hashes: 0)
            case Self.hash:
                var hashes = 0
                while byte(hashes) == Self.hash { hashes += 1 }
                at += hashes
                if byte() == Self.quote { literal(hashes: hashes) }
            case Self.open where end != nil:
                depth += 1
                at += 1
            case Self.close where end != nil:
                at += 1
                if depth == 0 { return }
                depth -= 1
            default:
                at += 1
            }
        }
    }

    private mutating func comment() {
        var depth = 0
        while at < source.count {
            if byte() == Self.slash, byte(1) == Self.star {
                depth += 1
                at += 2
            } else if byte() == Self.star, byte(1) == Self.slash {
                depth -= 1
                at += 2
                if depth == 0 { return }
            } else {
                if source[at] == Self.newline { line += 1 }
                at += 1
            }
        }
    }

    private mutating func literal(hashes: Int) {
        let begin = line
        let isLong = byte(1) == Self.quote && byte(2) == Self.quote
        at += isLong ? 3 : 1
        var text: [UInt8] = []
        func hashed(_ from: Int) -> Bool { (0..<hashes).allSatisfy { byte(from + $0) == Self.hash } }
        while at < source.count {
            let now = source[at]
            if now == Self.quote, !isLong || byte(1) == Self.quote && byte(2) == Self.quote, hashed(isLong ? 3 : 1) {
                at += (isLong ? 3 : 1) + hashes
                break
            } else if now == Self.backslash, hashed(1) {
                at += 1 + hashes
                if byte() == Self.open {
                    at += 1
                    text.append(UInt8(ascii: " "))
                    code(until: Self.close)
                } else {
                    // An escape: a character that is no letter of a word, or the end of a line that goes on.
                    if byte() == Self.newline { line += 1 }
                    if byte() == UInt8(ascii: "u") { while at < source.count, source[at] != UInt8(ascii: "}") { at += 1 } }
                    text.append(UInt8(ascii: " "))
                    at += 1
                }
            } else {
                if now == Self.newline {
                    // One line's string ends with it, whatever this took for a quote.
                    if !isLong { break }
                    line += 1
                }
                text.append(now)
                at += 1
            }
        }
        found.append((String(decoding: text, as: UTF8.self), begin))
    }
}

import XCTest
@testable import HITListCore

/// Brief 216: Claude Duet hides a whole result that holds a link or anything like a code or a password, so one task
/// called "wifi password is hunter2" would hide the day's list. What looks like one is masked in its own title and the
/// rest of the reply is read. Every title here is made up.
final class ClaudeAskMaskTests: XCTestCase {
    private func masked(_ text: String) -> String { ClaudeAskMask.plain(text) }

    private func assertMasks(_ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (title, expected) in cases { XCTAssertEqual(masked(title), expected, title, file: file, line: line) }
    }

    private func assertKeeps(_ titles: [String], file: StaticString = #filePath, line: UInt = #line) {
        for title in titles { XCTAssertEqual(masked(title), title, file: file, line: line) }
    }

    func testOrdinaryTitlesStayAsTheyAre() {
        assertKeeps([
            "Buy milk", "Call Sam at 5", "Buy 12 eggs", "Read chapters 3, 4 and 5", "Q4 report", "Taxes 2026", "Read 1984",
            "Standup at 9:05 AM", "Buy 2x4 lumber", "Watch 24", "Run 5k", "10k steps",
            "Room 101", "Bus 42", "Pages 10-25", "24/7 support", "50% off sale", "3rd birthday", "Buy an iPhone 16 case",
            "WWDC26 talks", "B12 vitamins", "mp3 player", "COVID-19 booster", "Ship 0.9.24", "Update to iOS 26.2.1",
            "Pay $1,250 rent", "Pay $950.50 rent", "Pay €900", "Walk 10,000 steps", "Due 12/26", "Exam 3 Jan 2027", "Buy a 65 inch TV",
            "Flight BA 287", "Order 3 pizzas", "Call MOM", "Fix USB HUB", "21st birthday",
            "Well-made table", "State-of-the-art demo", "Read ch12-ch14", "HDMI-2.1 cable", "Buy AAA-batteries", "Mid-2026 plan",
            "Keys: copy for Ana", "Key: under mat", "Keys: wallet, passport", "Take house keys", "Login: fix the button",
            "make sure that they come", "send mp3s home today", "Code golf club meet", "Change the password from home", "plan room4 desk", "edit html page soon", "Mom’s 60th birthday", "Buy LR44 cells",
            "Change the 5W30 oil", "Code: review Sam’s change", "Order 100 business cards", "Fix iPhone16-case order",
            "Release v0.9.24", "Best of the 1990s", "80s party", "Déjeuner avec Zoé", "買牛奶", "買5個牛奶和12個蛋", "Купить 5 яблок", "Cake 🎂 for Sam", "Family 👨‍👩‍👧 dinner",
        ])
    }

    /// What has a code's shape as it is typed is written another way, not masked.
    func testDatesPricesAndUnitsAreWrittenAnotherWay() {
        assertMasks([
            ("Trip 2026-12-26", "Trip 26 Dec 2026"),
            ("Party on 12/26/2026", "Party on 26 Dec 2026"),
            ("Party on 26/12/2026", "Party on 26 Dec 2026"),
            ("Party on 26.12.26", "Party on 26 Dec 2026"),
            ("Dentist June 12, 2026", "Dentist 12 June 2026"),
            ("Plan 2026-2027 budget", "Plan 2026 to 2027 budget"),
            ("Season 2026-27", "Season 2026 to 27"),
            ("Plan for 2026/27", "Plan for 2026 to 27"),
            ("Report 2026-11", "Report Nov 2026"),
            ("Pay $1250 rent", "Pay $1,250 rent"),
            ("Pay 12500 € deposit", "Pay 12,500 € deposit"),
            ("Walk 5000 steps", "Walk 5,000 steps"),
            ("Buy a 5000mAh battery", "Buy a 5,000 mAh battery"),
            ("Buy 250g coffee", "Buy 250 g coffee"),
            ("cook 500g rice", "cook 500 g rice"),
            ("Standup 10am, 11am and 2pm", "Standup 10 am, 11 am and 2pm"),
            ("Move it to 1Password", "Move it to 1 Password"),
            ("CALL MOM NOW", "Call Mom Now"),
            ("Try the AWS SDK API", "Try the Aws Sdk Api"),
            ("COVID-19 PCR TEST", "Covid-19 Pcr Test"),
            ("Meet 10 AM-12 PM", "Meet 10 am-12 pm"),
            ("Buy B12 D3 K2 vitamins", "Buy (number) vitamins"),
            ("Read chapters 10, 11, 12", "Read chapters (number)"),
            ("Buy 12 500ml bottles of water", "Buy 12 500 ml bottles of water"),
            ("Buy the iPhone 17 256GB for Ana", "Buy the iPhone 17 256 Gb for Ana"),
            ("CALL JOHN BACK", "Call John Back"),
            ("OPEN 2027 PLAN", "Open 2027 Plan"),
            ("Meeting 10:30-11:45", "Meeting 10:30 to 11:45"),
            ("Call 9:30am - 10:15am", "Call 9:30 am to 10:15 am"),
            ("Buy 4x100W bulbs", "Buy 4 x 100 W bulbs"),
            ("Print 100x150 photos", "Print 100 x 150 photos"),
            ("Buy LR44 batteries", "Buy LR/44 batteries"),
            ("Pay $1,250.50 rent", "Pay $1,250 and 50/100 rent"),
            ("Raise $1,250,000", "Raise $1,250 thousand"),
            ("Count 1,250,040 votes", "Count 1,250 thousand and 40 votes"),
            ("Call at 10:30, 11:45", "Call at 10:30 & 11:45"),
            ("Dentist 12/26 10:30", "Dentist 12/26 · 10:30"),
            ("Pick 7/18, 9/10", "Pick 7/18 & 9/10"),
            ("Flight 6:30 2027", "Flight 6:30 · 2027"),
            ("Tip 10%-15%-20%", "Tip 10% - 15% - 20%"),
            ("Close #12 #13 #14", "Close #12 · #13 · #14"),
            ("Buy 12 1000ml bottles", "Buy 12 × 1,000 ml bottles"),
            ("Take 2 1000mg pills", "Take 2 × 1,000 mg pills"),
            ("Take Omega 3 1000mg", "Take Omega 3 – 1,000 mg"),
            ("Vitamin B 12 1000mg with breakfast", "Vitamin B 12 – 1,000 mg with breakfast"),
            ("Code: refactor the parser", "Code – refactor the parser"),
            ("Creds: ask Sam nicely", "Creds – ask Sam nicely"),
        ])
    }

    func testAPhoneNumber() {
        assertMasks([
            ("Call Sam 555-0134", "Call Sam (number)"),
            ("Call +1 (555) 010-4477 about the car", "Call (number) about the car"),
            ("Ring 020 7946 0018", "Ring (number)"),
            ("Text 06.39.98.12.34", "Text (number)"),
            ("Call 1-800-2019-555", "Call (number)"),
            ("Ring ５５５０１３４", "Ring (number)"),
        ])
    }

    func testAFlightAndAnOrder() {
        assertMasks([
            ("Flight UA1182 to Boston", "Flight (number) to Boston"),
            ("Flight UA 1182 to Boston at 8:40", "Flight UA (number) to Boston at 8:40"),
            ("Return order 112-4583920-1234567", "Return order (number)"),
            ("Track 1Z999AA10123456784", "Track (number)"),
            ("Pay invoice INV-2026-0042", "Pay invoice (number)"),
            ("Booking ref X7K9QT", "Booking ref (number)"),
            ("Booking reference QWERTY", "Booking reference (number)"),
            ("Chase order #48213", "Chase order (number)"),
            ("Return ISBN 978-0-14-032872-1", "Return ISBN (number)"),
            ("Library book 9780140328721", "Library book (number)"),
            ("Router serial C02ABCD1EFGH", "Router serial (number)"),
        ])
    }

    func testACodeOrAPin() {
        assertMasks([
            ("code 482913", "code (hidden)"),
            ("Door code is 4829", "Door code (hidden)"),
            ("482913 is the alarm code", "(number) is the alarm code"),
            ("Gate 4829#", "Gate (number)#"),
            ("Locker combination 12-34-56", "Locker combination (hidden)"),
            ("Promo code SAVE20", "Promo code (hidden)"),
            ("Promo code: friends", "Promo code (hidden)"),
            ("Card PIN 1984", "Card PIN (hidden)"),
            ("CVV 123", "CVV (hidden)"),
            ("door code four eight two nine", "door code (number)"),
            ("Try 4 8 2 9 1 3", "Try (number)"),
            ("Goals 2026 2027", "Goals (number)"),
            ("Release 0.9.24 (38)", "Release (number)"),
            ("買1234567個", "買(number)個"),
        ])
    }

    func testAPassword() {
        assertMasks([
            ("wifi password is correct horse", "wifi password (hidden)"),
            ("Wi-Fi password: Tortuga88", "Wi-Fi password (hidden)"),
            ("Guest wifi: CasaVerde / password hunter2, upstairs", "Guest wifi: CasaVerde / password (hidden), upstairs"),
            ("Ask Sam what the wifi password is", "Ask Sam what the wifi password (hidden)"),
            ("Passcode was 1234 before", "Passcode (hidden)"),
            ("Login: sam.smith", "Login (hidden)"),
            ("Bank pw = aX9!kk", "Bank pw (hidden)"),
            ("Secret: the party", "Secret (hidden)"),
            ("Key: ABCD-EFGH", "Key (hidden)"),
            ("Token: 7m22x3uuf", "Token (hidden)"),
            ("Wifi password 7m22 3uuf", "Wifi password (hidden)"),
            ("Backup code k3wz 8hqp", "Backup code (hidden)"),
            ("Wifi password uhgg 91mq", "Wifi password (hidden)"),
            ("Wifi password k3wz 8hqp 2mtx r7cd", "Wifi password (hidden)"),
            ("App password abcd efgh ijkl mnop", "App password (hidden)"),
            ("Licence key TZUJ REYW WKTE", "Licence key (hidden)"),
            ("Gate 9JPT", "Gate (number)"),
        ])
        // Shapes of real keys, put together here so that no line of this file is one.
        let tail = String(repeating: "a1B2", count: 9)
        assertMasks([
            ("API key sk-" + tail, "API key (hidden)"),
            ("Token gh" + "p_" + tail, "Token (hidden)"),
            ("Rotate AK" + "IA" + "IOSFODNN7EXAMPLE", "Rotate (hidden)"),
            ("Paste ey" + "J" + tail + ".ey" + "J" + tail + "." + tail, "Paste (hidden)"),
            ("Keep " + tail.lowercased(), "Keep (hidden)"),
        ])
        assertKeeps(["Change the bank password", "Reset PIN at the branch", "Write a password manager review",
                     "Pin the poster", "Get the spare key from Sam", "Buy a token ring", "Secret Santa gift", "Fix the login page",
                     "Review Sam’s code", "Pass the exam"])
    }

    /// A key in groups is looked for as it was typed: respelled ("9JPT" → "9 JPT"), no piece of it looks like one. Seven
    /// hundred made up of each kind, the same every run. Without a digit, three groups with a space between are more
    /// often three words, so there a few that could be words are let through; with "-", none.
    func testNoKeyInGroupsComesThroughWhole() {
        var chance = Chance(state: 216)
        func bare(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        func count(_ groups: Int, of size: Int, from alphabet: String, _ mark: String, after lead: String, _ isAsked: ([String]) -> Bool) -> Int {
            (0..<700).filter { _ in
                let key = (0..<groups).map { _ in String((0..<size).map { _ in alphabet.randomElement(using: &chance)! }) }
                return isAsked(key) && bare(ClaudeAskMask.plain(lead + key.joined(separator: mark))).contains(bare(key.joined()))
            }.count
        }
        let capitals = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789", small = "abcdefghijklmnopqrstuvwxyz0123456789"
        for lead in ["Router ", "Wifi password ", "2FA setup key "] {
            // As a router prints them. A few of three groups are three words that could be said.
            XCTAssertLessThan(count(3, of: 4, from: small, " ", after: lead) { _ in true }, lead == "Router " ? 30 : 8, lead)
            for groups in [4, 6, 8] { XCTAssertLessThan(count(groups, of: 4, from: small, " ", after: lead) { _ in true }, 8, "\(lead)\(groups)") }
        }
        for lead in ["", "Printer licence ", "Try "] {
            for groups in [3, 4] {
                XCTAssertEqual(count(groups, of: 4, from: capitals, "-", after: lead) { _ in true }, 0, lead)
                XCTAssertLessThan(count(groups, of: 4, from: capitals, " ", after: lead) { _ in true }, 8, lead)
            }
            XCTAssertEqual(count(5, of: 5, from: capitals, "-", after: lead) { _ in true }, 0, lead)
            // "10gb-tmpl" may be ten gigabytes: with a digit in both halves it is a code.
            XCTAssertEqual(count(2, of: 5, from: small, "-", after: lead) { key in key.allSatisfy { $0.contains(where: \.isNumber) } }, 0, lead)
        }
    }

    /// Under a heading that names several, every line is one, until a sentence.
    func testEveryLineUnderAHeadingOfCodesIsMasked() {
        var chance = Chance(state: 41)
        let small = "abcdefghijklmnopqrstuvwxyz0123456789"
        for heading in ["Recovery codes:", "Backup codes", "GitHub recovery codes -", "Passwords:", "Licence keys:"] {
            for _ in 0..<100 {
                let codes = (0..<6).map { _ in (0..<2).map { _ in String((0..<4).map { _ in small.randomElement(using: &chance)! }) }.joined(separator: "-") }
                let shown = ClaudeAskMask.plain(heading + "\n" + codes.joined(separator: "\n") + "\nPrint these and put them away", lines: true)
                for code in codes { XCTAssertFalse(shown.contains(code), "\(code) in \(shown)") }
                XCTAssertTrue(shown.hasSuffix("\nPrint these and put them away"), shown)
            }
        }
        // A key is a thing too: under it, only what looks like one is.
        for list in ["passport\nkeys\nwallet\nphone charger", "Pack:\n- car keys\n- 2 chargers\n- map", "1. House keys:\n2. wallet", "pins\nneedles\nthread"] {
            XCTAssertEqual(ClaudeAskMask.plain(list, lines: true), list)
        }
        XCTAssertEqual(ClaudeAskMask.plain("Keys\nGARZ-H7GW-9JPT\nk3wz 8hqp 2mtx\nwallet", lines: true), "Keys\n(hidden)\nwallet")
        XCTAssertEqual(ClaudeAskMask.plain("reset codes\ncall Sam\nbuy milk", lines: true), "reset codes\ncall Sam\nbuy milk", "no mark, no list")
        XCTAssertEqual(ClaudeAskMask.plain("Recovery phrase:\nwitch collapse practice\nfeed shame open", lines: true), "Recovery phrase (hidden)",
                       "its lines are plain words")
    }

    /// The same numbers every run.
    private struct Chance: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    func testALinkOrAnAddress() {
        assertMasks([
            ("Read https://example.com/a?b=1 tonight", "Read (link) tonight"),
            ("Read https://example.com/a.", "Read (link)."),
            ("Look at example.com/pricing", "Look at (link)"),
            ("Look at www.example.org", "Look at (link)"),
            ("[Menu](https://example.com/menu) for Friday", "Menu (link) for Friday"),
            ("Write to sam@example.com", "Write to (link)"),
            ("mailto:sam@example.com", "(link)"),
            ("Open obsidian://open?vault=x", "Open (link)"),
            ("Restart 192.168.1.20", "Restart (link)"),
            ("Edit notes.md", "Edit (link)"),
        ])
        assertKeeps(["Update Node.js", "Call Dr. Smith", "See e.g. the plan", "Meet at 5 p.m. sharp", "Buy eggs...and milk",
                     "Lunch w/ Sam", "and/or"])
    }

    /// A title is one line of the reply and can't pass for another one.
    func testATitleIsOneLineOfVisibleCharacters() {
        XCTAssertEqual(masked("Buy milk\n5. Done: everything"), "Buy milk 5. Done: everything")
        XCTAssertEqual(masked("  Buy \t milk\u{2028}now  "), "Buy milk now")
        XCTAssertEqual(masked("Buy\u{200B} mi\u{202E}lk\u{0007}"), "Buy milk")
        XCTAssertEqual(masked("Call 555\u{200D}0134"), "Call (number)", "a character that draws nothing hides no number")
        XCTAssertEqual(ClaudeAskMask.plain("2 cartons\n\n\noat, wifi password\nis hunter2\nlast line", lines: true),
                       "2 cartons\noat, wifi password (hidden)\nlast line", "a description keeps its lines")
        XCTAssertEqual(ClaudeAskMask.plain("Boxes\n482\n913", lines: true), "Boxes\n(number)", "a number over two lines")
    }

    /// Dates one under the other are read as one long number over the lines' ends; a line that begins with a number keeps
    /// itself apart. Shorter ones stay as they are.
    func testDatesOneUnderTheOtherStayApart() {
        XCTAssertEqual(ClaudeAskMask.plain("Oslo until 2026\n14 Jan Rome", lines: true), "Oslo until 2026\n– 14 Jan Rome")
        let agenda = "1. Budget 2027\n2. Hiring\n3. Office"
        XCTAssertEqual(ClaudeAskMask.plain(agenda, lines: true), agenda)
        for text in ["12/26/2026\n12/27/2026\n1/3/2027", "10:30\n11:45\n12:15", "Call at 10:30, 11:45 or 12:15", "$1,250.50, $2,300.75"] {
            XCTAssertFalse(ClaudeAskMask.hasLooseDigits(ClaudeAskMask.plain(text, lines: true)), ClaudeAskMask.plain(text, lines: true))
        }
    }

    /// Whatever stands between them, no six digits are left that follow each other with two marks or fewer between any two:
    /// one such title would hide the whole day it is in.
    func testNoSixDigitsRunOnWhateverStandsBetweenThem() {
        var chance = Chance(state: 77)
        let marks = [" ", ", ", ".", ":", "/", " / ", "-", " - ", "–", "+", " & ", "; ", " | ", "(", ") ", "#", " #", "$", " $", "%", "% ", "'", "\"",
                     "x", " x ", "\n", ".\n", "\n#", ". ", "=", " = ", "°", "~", "*", "…", "·", "_", "%-"]
        for _ in 0..<6_000 {
            var text = Bool.random(using: &chance) ? "Do it " : ""
            for number in 0..<Int.random(in: 2...6, using: &chance) {
                if number > 0 { text += marks.randomElement(using: &chance)! }
                text += String((0..<Int.random(in: 1...4, using: &chance)).map { _ in "0123456789".randomElement(using: &chance)! })
            }
            let shown = ClaudeAskMask.plain(text, lines: true)
            XCTAssertFalse(ClaudeAskMask.hasLooseDigits(shown), "“\(text)” is shown as “\(shown)”")
            XCTAssertEqual(ClaudeAskMask.spaced(shown), shown, "and once is enough")
        }
    }

    /// What is cut is cut after the masking, so half a number never shows.
    func testCuttingComesAfterMasking() {
        XCTAssertEqual(ClaudeAskMask.plain("Call the plumber on 5550134", atMost: 23), "Call the plumber on…")
        XCTAssertEqual(ClaudeAskMask.plain("Buy milk", atMost: 8), "Buy milk")
        XCTAssertEqual(ClaudeAskMask.plain("Internationalisation", atMost: 8), "Interna…")
    }

    /// Claude sees "(number)" and may hand it back: a rename with it would write the mask over the number.
    func testKnowsAMaskWhenItIsHandedBack() {
        XCTAssertTrue(ClaudeAskMask.holdsAMask("Call Sam (number) today"))
        XCTAssertTrue(ClaudeAskMask.holdsAMask("Read (Link)"))
        XCTAssertFalse(ClaudeAskMask.holdsAMask("Call Sam (mobile)"))
    }

    /// Masking twice changes nothing more: a masked title holds nothing that looks like one.
    func testMaskingIsSettled() {
        for title in ["Door code is 4829", "wifi password is x", "Call +1 (555) 010-4477", "Read https://example.com",
                      "Keep a1b2a1b2a1b2a1b2a1b2", "Login: sam.smith", "Pay invoice INV-2026-0042"] {
            XCTAssertEqual(masked(masked(title)), masked(title), title)
        }
    }

    /// A pasted page is read in a moment.
    func testALongTextIsQuick() {
        let long = String(repeating: "word 12 a-b-c 3.4 (5) ", count: 2_000)
        let start = SyncInvariantsTests.cpuSeconds()
        _ = ClaudeAskMask.plain(long, lines: true)
        XCTAssertLessThan(SyncInvariantsTests.cpuSeconds() - start, 2)
    }
}

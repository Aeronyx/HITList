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
            "Plan 2026-2027 budget", "Meeting 10:30-11:45", "Standup at 9:05 AM", "Watch 24", "Run 5k", "10k steps",
            "Room 101", "Bus 42", "Pages 10-25", "24/7 support", "50% off sale", "3rd birthday", "Buy an iPhone 16 case",
            "WWDC26 talks", "B12 vitamins", "mp3 player", "COVID-19 booster", "Ship 0.9.24", "Update to iOS 26.2.1",
            "Pay $1,250.50 rent", "Pay €900", "Walk 10,000 steps", "Due 12/26", "Party on 12/26/2026", "Trip 2026-12-26",
            "Dentist June 12 2026", "Exam 3 Jan 2027", "Buy a 65 inch TV", "Flight BA 287", "Order 3 pizzas",
            "Déjeuner avec Zoé", "買牛奶", "Cake 🎂 for Sam", "Family 👨‍👩‍👧 dinner",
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
        let start = Date()
        _ = ClaudeAskMask.plain(long, lines: true)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
}

import XCTest
@testable import HITListCore

/// The third reading of brief 216, the half that needs no app. Every test here failed at c79d0691. All made up.
final class Review216ThirdTests: XCTestCase {
    /// "Pass:" is how most people write a password down, and since "Keys: wallet, passport" is shown, so is what follows it
    /// ("Wifi pass – Tortuga88"). The second round masked every one of these. By Duet's own pattern for a key after its
    /// mark, some would have the whole answer hidden as well.
    func testWhatIsWrittenAfterPassKeyOrTokenIsMasked() {
        for (title, secret) in [("Wifi pass: Tortuga88", "Tortuga88"), ("Pass: hunter2", "hunter2"), ("Netflix pass: bluebird7", "bluebird7"),
                                ("Key: A4F9", "A4F9"), ("Token: abc12", "abc12"), ("Gate combo: 1942", "1942"), ("Combo: left 12 right 34 left 5", "34")] {
            let shown = ClaudeAskMask.plain(title)
            XCTAssertFalse(shown.contains(secret), "“\(title)” is shown as “\(shown)”")
        }
        for title in ["Keys: wallet, passport", "Key: under mat"] { XCTAssertFalse(ClaudeAskMask.plain(title).contains(ClaudeAskMask.hidden), title) }
    }

    /// A description that says "Passwords" and then lists them, a service and its password to a line. With a colon after the
    /// heading they are masked, without one they are shown; the second round masked both.
    func testPasswordsUnderAHeadingWithoutAColonAreMasked() {
        for heading in ["Passwords", "Logins", "Wifi passwords"] {
            let shown = ClaudeAskMask.plain(heading + "\nGmail hunter2\nNetflix bluebird7", lines: true)
            XCTAssertFalse(shown.contains("hunter2") || shown.contains("bluebird7"), shown)
        }
    }

    // MARK: - The other side of the mends: what must not be lost by them

    /// What is no secret after those words is still shown, and a single word after one key is not.
    func testWhatIsAboutAThingIsShown() {
        for title in ["Keys: 2 copies for Ana", "Keys: Ana", "Tokens: arcade, subway", "Combo: burger and fries", "Boarding pass:", "Pass: study every single day"] {
            XCTAssertFalse(ClaudeAskMask.plain(title).contains(ClaudeAskMask.hidden), title)
        }
        for title in ["Key: swordfish", "Pass: swordfish", "Wifi pass: Tortuga", "Key: 4 5 9 2", "Combination: 7 left"] {
            XCTAssertTrue(ClaudeAskMask.plain(title).contains(ClaudeAskMask.hidden), title)
        }
        for list in ["Backup codes\n1. Print them\n2. Put them away", "reset codes\ncall Sam at 5pm\nbuy milk", "keys\n2 chargers\nroom4 map"] {
            XCTAssertEqual(ClaudeAskMask.plain(list, lines: true), list)
        }
        XCTAssertEqual(ClaudeAskMask.plain("Passwords\nGmail swordfish", lines: true), "Passwords\n(hidden)", "a word is one as well, under that heading")
    }

    /// A title that only sounds like two requests is one title, and in quotes it always is.
    func testATitleOfTwoStepsIsOneTitle() {
        for title in ["Boil the pasta, then add salt", "Call Sam and move the meeting to friday", "Soak the beans, then move them to the pot", "Print the photos. Add captions",
                      "Fix the file, then rename it to final", "Make pancakes and add syrup", "Mark the calendar and call Sam", "Clean up; also rest"] {
            guard case .add(let text, nil) = ClaudeAskRequest("add " + title) else { XCTFail(title); continue }
            XCTAssertEqual(text, title)
        }
        guard case .add(let text, nil) = ClaudeAskRequest("add \"Buy milk, then move Call Sam to friday\"") else { return XCTFail("in quotes") }
        XCTAssertTrue(text.contains("Buy milk, then move Call Sam to friday"), text)
        for two in ["add Buy milk, then move it to friday", "add \"Buy milk\" and mark Call Sam as done", "add Buy milk. Also add Buy eggs", "add Buy milk and add \"Buy eggs\""] {
            XCTAssertEqual(ClaudeAskRequest(two), .severalAtOnce(.add), two)
        }
    }

    func testARenameMayBeAskedPolitely() {
        for more in ["", ".", ", please", " please!", ". Thanks!"] {
            guard case .rename(let changes) = ClaudeAskRequest("rename \"Buy milk\" to \"Buy oat milk\"" + more) else { XCTFail(more); continue }
            XCTAssertEqual(changes.map(\.value), ["Buy oat milk"], more)
        }
        XCTAssertEqual(ClaudeAskRequest("rename 1 to \"Buy oat milk\" and move it to friday"), .severalAtOnce(.rename))
    }

    /// With a number too; a title that ends in a question mark can still be done, in quotes.
    func testDoneWithAQuestionMarkOnlyLooks() {
        XCTAssertEqual(ClaudeAskRequest("Done with Buy milk?"), .find("Buy milk"))
        XCTAssertEqual(ClaudeAskRequest("done 2?"), .show(ClaudeAskTarget("2")))
        XCTAssertEqual(ClaudeAskRequest("done \"What’s for dinner?\""), .done(ClaudeAskTarget("\"What’s for dinner?\"")))
        XCTAssertEqual(ClaudeAskRequest("Can you mark Buy milk as done?"), .done(ClaudeAskTarget("Buy milk")))
    }

    // MARK: - The last look

    /// A dash is how a password is written down as often as a colon; and a dash stands in many a title.
    func testAPasswordAfterADashIsMasked() {
        for (title, secret) in [("Wifi password - Tortuga88", "Tortuga88"), ("Netflix password - bluebird7", "bluebird7"), ("Password – hunter2", "hunter2"),
                                ("Password — Tortuga", "Tortuga"), ("Netflix pass - hunter2", "hunter2"), ("Alarm code - 4415", "4415"), ("Gate key – A4F9", "A4F9")] {
            XCTAssertFalse(ClaudeAskMask.plain(title).contains(secret), ClaudeAskMask.plain(title))
        }
        for title in ["Bus pass - renew online", "Login - fix the button", "Code review - part 2", "Keys - wallet, passport", "Wifi password - ask the landlord again",
                      "Boarding pass - print", "Change the password-reset page"] {
            XCTAssertFalse(ClaudeAskMask.plain(title).contains(ClaudeAskMask.hidden), ClaudeAskMask.plain(title))
        }
    }

    /// A line of words among passwords neither shows itself nor lets out what follows; a sentence is still told.
    func testALineOfWordsDoesNotEndAListOfPasswords() {
        for heading in ["Passwords", "Passwords:", "Logins"] {
            let list = ClaudeAskMask.plain(heading + "\nHome wifi sunflower\nGmail hunter2\nNetflix bluebird7", lines: true)
            XCTAssertFalse(["sunflower", "hunter2", "bluebird7"].contains(where: list.contains), list)
            let shown = ClaudeAskMask.plain(heading + "\nchange them every single month\nGmail hunter2\nNetflix bluebird7", lines: true)
            // Right under a colon the first line goes whatever it is.
            XCTAssertEqual(shown.contains("change them every single month"), !heading.hasSuffix(":"), shown)
            XCTAssertFalse(shown.contains("hunter2") || shown.contains("bluebird7"), shown)
        }
        for list in ["Secrets:\nGmail hunter2\nNetflix bluebird7", "Keys:\nGmail hunter2\nNetflix bluebird7", "Tokens\ngithub abc12"] {
            let shown = ClaudeAskMask.plain(list, lines: true)
            XCTAssertFalse(["hunter2", "bluebird7", "abc12"].contains(where: shown.contains), shown)
        }
        XCTAssertEqual(ClaudeAskMask.plain("Tokens\narcade\nsubway", lines: true), "Tokens\narcade\nsubway")
    }

    /// HITList's own answers write a title in single quotes, and Claude may hand one back so.
    func testSingleQuotesSayThatItIsOneTitle() {
        for said in ["add ‘Call Sam and add Ana to the group’", "add 'Call Sam and add Ana to the group'", "add ‘Sam’s list; add Ana’"] {
            guard case .add = ClaudeAskRequest(said) else { XCTFail(said); continue }
        }
        XCTAssertEqual(ClaudeAskRequest("add Sam's milk; add Ana's eggs"), .severalAtOnce(.add), "two apostrophes are no quotes")
    }
}

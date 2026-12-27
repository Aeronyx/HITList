import XCTest
@testable import HITListCore

/// The second reading of brief 216, the half that needs no app. Every test here failed on the builder's branch (8ccb3b2d).
/// Every key in it is made up.
final class Review216SecondTests: XCTestCase {
    /// Settings takes any name for the label that hides, and takes the spaces out of it; HITList's own label card makes
    /// "Not for Claude" as it is typed, and a Todoist section becomes a label with its spaces. The two never meet, and every
    /// task the person marked with it is Claude's.
    func testAHiddenLabelOfSeveralWordsHides() {
        for mode in ClaudeAccessRule.Mode.allCases {
            let rule = ClaudeAccessRule(mode: mode, hiddenLabel: "Not for Claude")
            XCTAssertFalse(rule.allows(labelNames: ["Not for Claude", "claude"]), mode.rawValue)
        }
    }

    /// The way a router prints its key and an account shows the one for two-step sign-in: small letters and digits, four and
    /// four. About three in four came through whole, and with "password" before them only the first four are hidden.
    func testAKeyInSmallLettersAndSpacesIsMaskedWhole() {
        for key in ["7m22 3uuf xpwm tcpg", "k3wz 8hqp 2mtx r7cd 4jyn 6bvs"] {
            for title in ["Router \(key)", "Wifi password \(key)", "2FA setup key \(key)"] {
                let shown = ClaudeAskMask.plain(title), bare = shown.filter { !$0.isWhitespace }
                let left = key.split(separator: " ").filter { bare.contains($0) }
                XCTAssertEqual(left, [], "“\(title)” is shown as “\(shown)”")
            }
        }
    }

    /// Two of the patterns Duet's app carries side by side: a word like "code" or "pin", and letters and digits together. By
    /// them (they can't be tried here) a day with a code review and a sixtieth birthday in it is hidden whole.
    func testACodeReviewAndABirthdayDoNotHideTheDay() {
        let word = #"(?<![\p{L}\p{N}])(?i:code|pin|otp|passcode|combination)s?(?![\p{L}])"#
        let shape = #"(?<![A-Za-z\p{Nd}])(?=[A-Za-z\p{Nd}]{4,12}(?![A-Za-z\p{Nd}]))(?:[A-Za-z]*+\p{Nd}++[A-Za-z][A-Za-z\p{Nd}]*+|[A-Z]{3,}+\p{Nd}{3,}+)"#
        let reply = ClaudeAskReply(rule: ClaudeAccessRule(mode: .allExceptHidden), now: Fixed.now, calendar: Fixed.calendar)
        for titles in [["Code review", "Mom’s 60th birthday"], ["Learn to code", "Meet at 42nd St"], ["Pin the poster", "Change the 5W30 oil"]] {
            let items = titles.compactMap { ClaudeAskItem(["id": "x", "title": .string($0), "completed": false], calendar: Fixed.calendar) }
            let text = reply.list(.inbox, items, total: 2).text
            let found = [word, shape].compactMap { text.range(of: $0, options: .regularExpression).map { String(text[$0]) } }
            XCTAssertLessThan(found.count, 2, "\(found) in \(text)")
        }
    }

    /// "keys" on a line of its own is taken for a heading, and what stands under it for the keys.
    func testAPackingListWithKeysInItIsNoListOfSecrets() {
        let list = "passport\nkeys\nwallet\nphone charger"
        XCTAssertEqual(ClaudeAskMask.plain(list, lines: true), list)
    }

    /// "Omega 3 1000mg" is one capsule of it, and is told as three.
    func testADoseIsNotMultiplied() {
        for title in ["Take Omega 3 1000mg", "Vitamin B 12 1000mg with breakfast"] {
            let shown = ClaudeAskMask.plain(title)
            XCTAssertFalse(shown.contains("×"), "“\(title)” is shown as “\(shown)”")
        }
    }
}

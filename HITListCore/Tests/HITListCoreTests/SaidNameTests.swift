import XCTest
import HITListCore

/// Round 45: what is said to Siri names a task or a Group by its words.
final class SaidNameTests: XCTestCase {
    func testWordsAndNotLetters() {
        for (said, name) in [("milk", "Buy milk"), ("buy milk", "Buy oat milk"), ("BILL", "Pay the bills"), ("bills", "Pay the bill"), ("grocery", "Groceries for Sunday"),
                             ("Sam", "Sam's birthday"), ("sam's birthday", "Birthday of Sam"), ("creme brulee", "Crème brûlée"), ("牛乳", "牛乳を買う"),
                             ("box", "Empty the boxes"), ("wi-fi", "Mend the Wi-Fi"), ("5", "Call at 5")] {
            XCTAssertTrue(SaidName.isSaid(said, of: name), "\(said): \(name)")
        }
        for (said, name) in [("tea", "Call the team"), ("tea", "Steam the shirts"), ("art", "Party"), ("old", "Household"), ("milk eggs", "Buy milk"),
                             ("pay rent", "Pay the bills"), ("", "Buy milk"), ("!", "Buy milk!"), ("bill", "Buy milk")] {
            XCTAssertFalse(SaidName.isSaid(said, of: name), "\(said): \(name)")
        }
    }
}

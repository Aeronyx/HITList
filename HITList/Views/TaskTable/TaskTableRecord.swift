#if DEBUG && os(macOS)
/// What the tables have done, for the tests.
@MainActor
enum TaskTableRecord {
    /// The live rows that were not as tall as they had been reckoned.
    static var corrections: [String] = []
    /// How often a picture was drawn.
    static var pictures = 0
    /// The pages draw the system's `List` again, to lay the two over each other.
    static var usesTheSystemsList = false
    /// No row is ever ink: what the pictures are worth.
    static var isAlwaysLive = false
    /// System Settings → Keyboard → Keyboard navigation, whatever this Mac has.
    static var goesByKeyboard: Bool?
}
#endif

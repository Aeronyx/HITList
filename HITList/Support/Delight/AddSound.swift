import Foundation

/// The sound of a task added in quick add (round 44; George: "Adding a task should have a small sound!"), chosen in
/// Settings → Extras and stored by name under `delight.addSound`. Played by `CompletionFeedback.taskAdded`; a task
/// that comes from anywhere else (Siri, the ring, Claude, the share sheet, an import, sync), a sub-task and a switch
/// make none.
///
/// `HITList/Resources/Sounds/`, 44.1 kHz mono .caf:
/// `load`, the default, and `pump`: two of the five that `dev/sounds/cartoon.py` draws (1.0.5). The default is 1.0.4's own,
///   which "felt like it fit in a Todolist app" (George), with its two clacks the other way round, as they had asked: the deep
///   one first, the light one second. As with `CompletionSound`, the raw values stay, and the script writes the names.
/// `drop` 150 ms, the default of 1.0.3. `tap` 90 ms, drier. Both 7 dB under Bubble.
enum AddSound: String, CaseIterable, Identifiable {
    case load, pump, drop, tap, none

    nonisolated static let key = "delight.addSound"
    static let fallback = AddSound.load

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .load: "Load"
        case .pump: "Double drop"
        case .drop: "Drop"
        case .tap: "Tap"
        case .none: "None"
        }
    }

    /// The bundled file, nil for `none`.
    var bundleURL: URL? {
        self == .none ? nil : Bundle.main.url(forResource: rawValue, withExtension: "caf")
    }

    /// The stored choice. Unset, or a name this version doesn't know: `load`.
    static func selected(in defaults: UserDefaults) -> AddSound {
        defaults.string(forKey: key).flatMap(AddSound.init) ?? fallback
    }
}

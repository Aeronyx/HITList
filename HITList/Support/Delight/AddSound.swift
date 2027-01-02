import Foundation

/// The sound of a task added in quick add (round 44; George: "Adding a task should have a small sound!"), chosen in
/// Settings → Extras and stored by name under `delight.addSound`. Played by `CompletionFeedback.taskAdded`; a task
/// that comes from anywhere else (Siri, the ring, Claude, the share sheet, an import, sync), a sub-task and a switch
/// make none.
///
/// `HITList/Resources/Sounds/`, 44.1 kHz mono .caf:
/// `load`, the default, and `pump`: two of the four ways of loading a gun that `dev/sounds/guns.py` cuts and layers from
///   recordings of real ones (brief 250, 1.0.5; George on 1.0.4's, computed ones: "underwater, a bit too quiet, and the clacks
///   are in the wrong order"). The deep, full clack comes first and the bright one second. 230 to 290 ms, to the ear as loud as
///   the shot and no louder: adding comes in runs. As with `CompletionSound`, the raw values stay, and the script writes the names.
/// `drop` 150 ms, the default of 1.0.3. `tap` 90 ms, drier. Both 7 dB under Bubble.
enum AddSound: String, CaseIterable, Identifiable {
    case load, pump, drop, tap, none

    nonisolated static let key = "delight.addSound"
    static let fallback = AddSound.load

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .load: "Slide"
        case .pump: "Magazine"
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

import Foundation

/// The sound of a task added in quick add (round 44; George: "Adding a task should have a small sound!"), chosen in
/// Settings → Extras and stored by name under `delight.addSound`. Played by `CompletionFeedback.taskAdded`; a task
/// that comes from anywhere else (Siri, the ring, Claude, the share sheet, an import, sync), a sub-task and a switch
/// make none.
///
/// `HITList/Resources/Sounds/`, 44.1 kHz mono .caf, 7 dB under the completion's: adding is the smaller of the two
/// moments, and comes in runs.
/// `drop` 150 ms, the default. `tap` 90 ms, drier.
enum AddSound: String, CaseIterable, Identifiable {
    case drop, tap, none

    nonisolated static let key = "delight.addSound"
    static let fallback = AddSound.drop

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .drop: "Drop"
        case .tap: "Tap"
        case .none: "None"
        }
    }

    /// The bundled file, nil for `none`.
    var bundleURL: URL? {
        self == .none ? nil : Bundle.main.url(forResource: rawValue, withExtension: "caf")
    }

    /// The stored choice. Unset, or a name this version doesn't know: `drop`.
    static func selected(in defaults: UserDefaults) -> AddSound {
        defaults.string(forKey: key).flatMap(AddSound.init) ?? fallback
    }
}

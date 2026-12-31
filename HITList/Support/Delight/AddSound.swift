import Foundation

/// The sound of a task added in quick add (round 44; George: "Adding a task should have a small sound!"), chosen in
/// Settings → Extras and stored by name under `delight.addSound`. Played by `CompletionFeedback.taskAdded`; a task
/// that comes from anywhere else (Siri, the ring, Claude, the share sheet, an import, sync), a sub-task and a switch
/// make none.
///
/// `HITList/Resources/Sounds/`, 44.1 kHz mono .caf, 5 to 7 dB under the completion's: adding is the smaller of the two
/// moments, and comes in runs.
/// `load` 270 ms, the default since 1.0.4 (brief 245): "chk-chk", something small drawn back and let go. `pump` 290 ms, the
/// same, larger and lower. Both are made by `dev/sounds/make.py`, which says how and why.
/// `drop` 150 ms, the default of 1.0.3. `tap` 90 ms, drier.
enum AddSound: String, CaseIterable, Identifiable {
    case load, pump, drop, tap, none

    nonisolated static let key = "delight.addSound"
    static let fallback = AddSound.load

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .load: "Load"
        case .pump: "Pump"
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

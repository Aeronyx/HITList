import Foundation

/// Settings → Extras → Sound set (brief 245, 1.0.4; George: "our various sound effects match the brand. Keep the current
/// sound effects as an alternative"): both sounds in one go, the ones that fit HITList's name or the ones of 1.0.3. Each
/// can still be chosen by itself below. Since 1.0.5 HITList's own are cut from recordings of real guns (brief 250); whoever had
/// 1.0.4's has those now, under the same stored names.
///
/// Nothing is stored for the set itself: which one is on follows from the two sounds, so the two can't disagree. The
/// Flipboard's click is chosen by itself (`FlipSound.Choice`) and belongs to neither.
enum SoundSet: String, CaseIterable, Identifiable {
    case hitlist, classic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hitlist: "HITList"
        case .classic: "Classic"
        }
    }

    /// What picking the set chooses for a completed task.
    var completing: CompletionSound { self == .hitlist ? .shot : .bubble }
    /// And for an added one.
    var adding: AddSound { self == .hitlist ? .load : .drop }

    /// The set both sounds are from. A sound that is off, or the person's own, is from neither and doesn't decide; two from
    /// different sets, or nothing from any, are no set.
    static func of(completing: CompletionSound, adding: AddSound) -> SoundSet? {
        let sets = [set(of: completing), set(of: adding)].compactMap { $0 }
        guard let first = sets.first, sets.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private static func set(of sound: CompletionSound) -> SoundSet? {
        switch sound {
        case .shot, .whiz: .hitlist
        case .bubble, .swish: .classic
        case .custom, .none: nil
        }
    }

    private static func set(of sound: AddSound) -> SoundSet? {
        switch sound {
        case .load, .pump: .hitlist
        case .drop, .tap: .classic
        case .none: nil
        }
    }

    // MARK: The step to 1.0.4

    /// Set once this installation has taken the step below.
    nonisolated static let adoptedKey = "delight.soundsOf104"

    /// Once, at the first start of a version with the new sounds: whoever had the ones HITList came with, Bubble and Drop,
    /// gets the new ones; whoever had chosen another sound, a file of their own or none keeps it. Each sound by itself.
    /// Both were the default whether or not anything was stored (`CompletionSound.select` stores a name when somebody
    /// tries others and comes back), so a stored name of an old default goes, and what is unset is the new default.
    /// From then on Bubble or Drop is somebody's choice, and stays.
    static func adoptOnce(in defaults: UserDefaults = AppGroup.defaults) {
        guard !defaults.bool(forKey: adoptedKey) else { return }
        defaults.set(true, forKey: adoptedKey)
        if defaults.string(forKey: CompletionSound.key) == SoundSet.classic.completing.rawValue {
            defaults.removeObject(forKey: CompletionSound.key)
        }
        if defaults.string(forKey: AddSound.key) == SoundSet.classic.adding.rawValue {
            defaults.removeObject(forKey: AddSound.key)
        }
    }
}

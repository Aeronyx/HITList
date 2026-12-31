import Foundation
import HITListCore

/// Settings → Claude's choices (brief 43), kept in `AppGroup.defaults` so the `hitlist-mcp` helper can
/// read the switch too. Per store: a Debug build on its side store (`HITLIST_STORE_SUFFIX`) has its
/// own switch and rule, so trying the connector there never opens the TestFlight app's tasks. Device-local,
/// like every preference: each Mac and iPhone is set on its own.
struct ClaudeSettings {
    let defaults: UserDefaults
    let storeSuffix: String?

    init(defaults: UserDefaults = AppGroup.defaults,
         storeSuffix: String? = ProcessInfo.processInfo.environment[SyncStoreGuard.suffixVariable]) {
        self.defaults = defaults
        self.storeSuffix = ClaudeWire.cleanSuffix(storeSuffix)
    }

    /// The master switch "Claude integration" (0.6.0 called it "Allow Claude"; same key, so whoever turned
    /// that on keeps it on): off by default. Off, the app keeps no port open and offers no Copy for Claude.
    var allowedKey: String { ClaudeWire.allowedKey(storeSuffix: storeSuffix) }
    var modeKey: String { key(Preferences.claudeMode) }
    var hiddenLabelKey: String { key(Preferences.claudeHiddenLabel) }
    var sharedLabelKey: String { key(Preferences.claudeSharedLabel) }

    private func key(_ base: String) -> String { base + (storeSuffix.map { ".\($0)" } ?? "") }

    var isAllowed: Bool {
        get { defaults.bool(forKey: allowedKey) }
        nonmutating set {
            defaults.set(newValue, forKey: allowedKey)
            // Switched off, no number of the last list means anything, and nothing is kept (brief 216).
            if !newValue { lastList = nil; lastWrites = [] }
            HiddenFromClaude.settingsChanged()
        }
    }

    var mayOrganizeKey: String { key(Preferences.claudeMayOrganize) }

    /// "Let Claude delete and organize" (brief 222): delete_tasks, restore_tasks, save_lists and delete_lists. False until it is
    /// switched on, on each device: up to 1.0.0 the page promised that Claude never deletes a task, and an update alone changes
    /// that for nobody.
    var mayOrganize: Bool {
        get { defaults.bool(forKey: mayOrganizeKey) }
        nonmutating set { defaults.set(newValue, forKey: mayOrganizeKey) }
    }

    var lastListKey: String { key(Preferences.claudeLastList) }

    /// The last list "Ask HITList" gave on this device: the tasks' ids and dates, never their words
    /// (`ClaudeAskLastList`), so that "done 2" and "more" mean something for an hour.
    var lastList: ClaudeAskLastList? {
        get { defaults.data(forKey: lastListKey).flatMap { try? JSONDecoder().decode(ClaudeAskLastList.self, from: $0) } }
        nonmutating set {
            guard let list = newValue, let data = try? JSONEncoder().encode(list) else { return defaults.removeObject(forKey: lastListKey) }
            defaults.set(data, forKey: lastListKey)
        }
    }

    var lastWritesKey: String { key(Preferences.claudeLastWrites) }

    /// What "Ask HITList" itself changed on this device within the hour (`ClaudeAskWrite`: ids, moments and numbers made
    /// from titles, never their words), so that the same request asked again is told so. A change of rule leaves it: it
    /// only ever stops a change, and a task hidden since is answered for as one that never was.
    var lastWrites: [ClaudeAskWrite] {
        get { defaults.data(forKey: lastWritesKey).flatMap { try? JSONDecoder().decode([ClaudeAskWrite].self, from: $0) } ?? [] }
        nonmutating set {
            guard !newValue.isEmpty, let data = try? JSONEncoder().encode(newValue) else { return defaults.removeObject(forKey: lastWritesKey) }
            defaults.set(data, forKey: lastWritesKey)
        }
    }

    /// Which tasks Claude (and the export) may see. With nothing stored: only tasks with @claude (brief 55;
    /// until 0.7.0 it was everything but @private). A choice once made is stored and stays.
    var rule: ClaudeAccessRule {
        get {
            ClaudeAccessRule(mode: defaults.string(forKey: modeKey).flatMap(ClaudeAccessRule.Mode.init(rawValue:)) ?? .onlyShared,
                             hiddenLabel: defaults.string(forKey: hiddenLabelKey) ?? ClaudeAccessRule.defaultHiddenLabel,
                             sharedLabel: defaults.string(forKey: sharedLabelKey) ?? ClaudeAccessRule.defaultSharedLabel)
        }
        nonmutating set {
            defaults.set(newValue.mode.rawValue, forKey: modeKey)
            defaults.set(newValue.hiddenLabel, forKey: hiddenLabelKey)
            defaults.set(newValue.sharedLabel, forKey: sharedLabelKey)
            // A list given under another rule is no list any more.
            lastList = nil
            HiddenFromClaude.settingsChanged()
        }
    }
}

/// The connector's preference keys (brief 43). `ClaudeSettings` adds the store suffix for a side store;
/// The switch is `ClaudeWire.allowedKey`, which the helper reads as well.
extension Preferences {
    static let claudeMode = "claude.mode"
    static let claudeHiddenLabel = "claude.hiddenLabel"
    static let claudeSharedLabel = "claude.sharedLabel"
    static let claudeMayOrganize = "claude.mayOrganize"
    static let claudeLastList = "claude.lastList"
    static let claudeLastWrites = "claude.lastWrites"
}

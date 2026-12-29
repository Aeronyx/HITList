import Foundation
import Observation
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The calendar events Today and Upcoming show (brief 77), read-only and on the device. Off by default: while off it
/// loads nothing and never prompts (Settings only reads the permission to say what it is), and every day has no
/// events, so every screen is as it was. Switched on (Settings → Calendar → Calendar events, brief 136) it asks for full access once, then keeps the events of
/// the days ahead in memory only, reloading when the calendars change (`EKEventStoreChanged`), at midnight, when the
/// app becomes active and when the setting or the choice of calendars changes. A load never blocks a list: the
/// events arrive after the tasks if they must.
@MainActor
@Observable
final class CalendarEvents {
    /// `var` for the tests, which put a day of made-up events here.
    static var shared = CalendarEvents(source: CalendarEvents.defaultSource(), onForTheRun: CalendarEvents.isDemo())

    /// EventKit on a device; the demo day under `-seedDemoEvents YES` (Debug builds).
    static func defaultSource(arguments: [String] = CommandLine.arguments) -> any CalendarEventSource {
        #if DEBUG
        if DemoEventSource.isRequested(arguments: arguments) { return DemoEventSource() }
        #endif
        return EventKitSource()
    }

    /// The demo switches the setting on for the run without saving it.
    static func isDemo(arguments: [String] = CommandLine.arguments) -> Bool {
        #if DEBUG
        DemoEventSource.isRequested(arguments: arguments)
        #else
        false
        #endif
    }

    /// Where events come from; `CalendarAdds` writes through the same one (brief 136).
    @ObservationIgnored let source: any CalendarEventSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let calendarProvider: () -> Calendar
    @ObservationIgnored private let clock: () -> Date

    /// The setting (`Preferences.calendarEvents`).
    private(set) var isOn: Bool
    private(set) var access: CalendarAccess = .notDetermined
    /// The device's calendars, once access allows reading them.
    private(set) var calendars: [CalendarInfo] = []
    /// Calendars the person switched off (`Preferences.calendarEventsHidden`); new calendars show.
    private(set) var hidden: Set<String>
    /// Where Add to Calendar puts a task (`Preferences.calendarAddTarget`); nil is the device's default calendar.
    private(set) var addTarget: String?
    /// The device's default calendar for new events, read with the calendars.
    private(set) var defaultCalendarID: String?
    /// Every occurrence from the start of today up to `horizon`.
    private(set) var loaded: [CalendarEvent] = []
    /// How many loads have finished (tests wait on it).
    private(set) var loads = 0

    /// The end of the days loaded; a list that reaches further asks for more (`cover(through:)`).
    @ObservationIgnored private(set) var horizon: Date?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var started = false
    @ObservationIgnored private var dayCache: [String: [DayEvent]] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Days loaded past today at first, and each time a list reaches the end of them.
    static let pageDays = 62

    /// `onForTheRun`: on whatever the setting says, without saving it (the demo).
    init(source: any CalendarEventSource, defaults: UserDefaults = AppGroup.defaults,
         calendar: @escaping () -> Calendar = { .current }, now: @escaping () -> Date = Date.init, onForTheRun: Bool = false) {
        self.source = source
        self.defaults = defaults
        self.calendarProvider = calendar
        self.clock = now
        isOn = onForTheRun || (defaults.object(forKey: Preferences.calendarEvents) as? Bool ?? Preferences.calendarEventsDefault)
        hidden = Set(defaults.stringArray(forKey: Preferences.calendarEventsHidden) ?? [])
        addTarget = defaults.string(forKey: Preferences.calendarAddTarget)
    }

    /// The device has a Google account among its calendars' accounts (known only while HITList may read them).
    var hasGoogleAccount: Bool { calendars.contains(where: \.isGoogle) }

    /// The calendars Add to Calendar may write to, by account then title.
    var writableCalendars: [CalendarInfo] { calendars.filter(\.allowsChanges) }

    /// The calendar picked for Add to Calendar, while it is still there and takes events.
    var addTargetCalendar: CalendarInfo? {
        guard let addTarget else { return nil }
        return writableCalendars.first { $0.id == addTarget }
    }

    /// The device's default calendar, by name, while it can be read.
    var defaultCalendar: CalendarInfo? { calendars.first { $0.id == defaultCalendarID } }

    /// Picks where Add to Calendar puts a task; nil goes back to the device's default calendar.
    func setAddTarget(_ calendarID: String?) {
        addTarget = calendarID
        if let calendarID { defaults.set(calendarID, forKey: Preferences.calendarAddTarget) }
        else { defaults.removeObject(forKey: Preferences.calendarAddTarget) }
    }

    /// Showing events: switched on and allowed to read.
    var isShowing: Bool { isOn && access.canRead }

    /// The events `day` shows, in order (`CalendarDay`); none while off or not allowed.
    func events(on day: Date, calendar: Calendar = .current) -> [DayEvent] {
        // Read the observed state first so a view that asks is redrawn when it changes.
        guard isShowing else { return [] }
        let all = loaded, hidden = hidden
        let key = "\(calendar.startOfDay(for: day).timeIntervalSinceReferenceDate)|\(calendar.timeZone.identifier)"
        if let cached = dayCache[key] { return cached }
        let shown = CalendarDay.events(all, on: day, hiding: hidden, calendar: calendar)
        dayCache[key] = shown
        return shown
    }

    // MARK: - Starting

    /// Called by every list that shows events; once is enough. Off, it only reads the setting.
    func start() {
        guard !started else { return }
        started = true
        guard isOn else { return }
        beginWatching()
        Task { await reload() }
    }

    private func beginWatching() {
        guard observers.isEmpty else { return }
        source.observeChanges { [weak self] in
            Task { @MainActor in await self?.reload() }
        }
        let center = NotificationCenter.default
        // Midnight (and a change of the clock or time zone): today's events are tomorrow's now. The app's one source
        // of calendar changes (brief 82), which re-reads the zone first.
        observers.append(CalendarChange.observe { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        })
        #if os(iOS)
        let active = UIApplication.didBecomeActiveNotification
        #else
        let active = NSApplication.didBecomeActiveNotification
        #endif
        // Back from the system's settings, or after a while away: the permission or the events may have changed.
        observers.append(center.addObserver(forName: active, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        })
    }

    // MARK: - The setting

    /// Switches events on or off. On asks for access the first time; refused, the setting stays off and `access`
    /// says why. Returns whether it is on.
    @discardableResult
    func setOn(_ on: Bool) async -> Bool {
        guard on else {
            isOn = false
            defaults.set(false, forKey: Preferences.calendarEvents)
            clear()
            return false
        }
        var current = source.access()
        // Write-only (Add to Calendar asked for it while events were off) can be raised to full access by asking.
        if current == .notDetermined || current == .writeOnly { current = await source.requestAccess() }
        access = current
        guard current.canRead else {
            isOn = false
            defaults.set(false, forKey: Preferences.calendarEvents)
            clear()
            return false
        }
        isOn = true
        defaults.set(true, forKey: Preferences.calendarEvents)
        started = true
        beginWatching()
        await reload()
        return true
    }

    /// Shows or hides one calendar's events.
    func setShown(_ shown: Bool, calendarID: String) {
        if shown { hidden.remove(calendarID) } else { hidden.insert(calendarID) }
        defaults.set(hidden.sorted(), forKey: Preferences.calendarEventsHidden)
        dayCache = [:]
    }

    /// Reads the permission again without loading anything (Settings shows it while the setting is off).
    func refreshAccess() {
        access = source.access()
    }

    // MARK: - Loading

    /// Makes sure the events reach `day` (the end of an Upcoming list, a board window moved ahead).
    func cover(through day: Date) {
        guard isShowing, let horizon, day >= horizon else { return }
        let calendar = calendarProvider()
        self.horizon = calendar.date(byAdding: .day, value: Self.pageDays, to: calendar.startOfDay(for: day))
        Task { await reload() }
    }

    /// Reads the permission, the calendars and the events again, from the start of today to `horizon` (at least
    /// `pageDays` ahead). A newer reload wins over one still running.
    func reload() async {
        access = source.access()
        guard isOn, access.canRead else {
            clear()
            return
        }
        generation += 1
        let mine = generation
        let calendar = calendarProvider()
        let start = calendar.startOfDay(for: clock())
        let minimum = calendar.date(byAdding: .day, value: Self.pageDays, to: start)!
        let end = max(minimum, horizon ?? minimum)
        horizon = end
        let source = source
        let (calendars, events, defaultID) = await Task.detached(priority: .userInitiated) {
            (source.calendars(), source.events(from: start, to: end), source.defaultCalendarID())
        }.value
        guard mine == generation, isOn else { return }
        self.calendars = calendars
        defaultCalendarID = defaultID
        loaded = events
        dayCache = [:]
        loads += 1
    }

    private func clear() {
        generation += 1
        if !loaded.isEmpty { loaded = [] }
        if !calendars.isEmpty { calendars = [] }
        dayCache = [:]
        horizon = nil
    }
}

extension Preferences {
    /// Settings → Calendar → Calendar events (brief 77; its own page since brief 136). Device-local, like every preference: calendars differ per
    /// device, and the permission is the device's.
    static let calendarEvents = "pref.calendarEvents.enabled"
    static let calendarEventsDefault = false
    /// The calendar identifiers switched off in the calendar card; every other calendar shows (all by default).
    static let calendarEventsHidden = "pref.calendarEvents.hiddenCalendars"
    /// Settings → Calendar → Add tasks to (brief 136): the calendar Add to Calendar writes to; none is the device's
    /// default calendar.
    static let calendarAddTarget = "pref.calendarEvents.addTarget"
}

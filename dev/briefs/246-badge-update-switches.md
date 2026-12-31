# 246. The badge, "an update is out", and a switch that is never overdue (round 45)

**1. The badge.** George: "Add a default (but toggleable) to have the number of tasks due that day show up as a red number badge on the app icon." There is a switch (Settings → General, `pref.showBadge`), off by default, that counts overdue and today.
- On by default, on the iPhone, the iPad and the Mac's Dock. A choice somebody made stays. It counts **the tasks due today, not the overdue ones** (George's words); "Include overdue tasks" is a second switch under it, off.
- iOS shows a badge only with permission for notifications. It is asked for once, at a moment that makes sense, with our own words first, never at the very first launch; whoever has allowed notifications sees the badge without a question. Refused: the row
  says so and leads to the system's page.
- Right without the app: at midnight (tomorrow's number is known today: pending requests that carry only a badge, no alert, no sound), after a completion in a widget, on the Lock Screen, by Siri, by Claude, on the other device, after a time zone change. No
  number for an app that is not signed in to a store of its own (`ModelContainerFactory.ownsDeviceState`), and gone with the switch.

**2. An update is out.** George: "Add update release notifications in-app for both platforms (patch notes aren't important for users, just the fact that an update is out)." The Mac has brief 186's check (`Services/Update`): it reads
`https://aeronyx.github.io/HITList/version.json` once a day and lights an 8 pt dot in the sidebar, which nobody notices.
- The same check on the iPhone and iPad, the rules shared, not copied. TestFlight builds ask our file, App Store builds Apple's lookup.
- When a newer version is out, one card slides in, once per version, on both platforms: "HITList 1.0.5 is out", **Update**, **Not now**. No list of changes. Not over a card one is writing in, not in the first seconds after launch, not twice. Update opens TestFlight (or the
  App Store) at HITList; on the Mac a build already on the disk restarts as today. After "Not now" a dot stays on Settings and a row at the top of Settings says it, until the update is in.
- A check at launch and on coming forward, at most once every few hours; no answer means silence. `docs/privacy.md` says what is asked and that nothing is sent, for all platforms now, with a new effective date.

**3. A switch is never overdue.** George: "If they don't already, Flipboard tasks with 'become task when overdue' checked should keep reassigning themselves to the next day at midnight when they're still incomplete, as such they should never actually become
'overdue tasks', just tasks that are always due 'today' until you complete them/flip the switch." The rule is in `FlipboardSwitch.listing`: an opted-in switch that is due is listed as today's. Prove it for every place that shows, counts, sorts, filters,
speaks or sends a date, with a switch due three days ago, loose and on a daily and a weekly Switchboard, across midnight with the app open, in the background and closed, on both platforms: Today and its "overdue" header, Upcoming, the row's own date and its color, the
editor, search and filters (`overdue`, `today`), the badge, the morning summary, reminders, widgets, the Lock Screen, Spotlight, Siri, what Claude is told. Where one says overdue or a past day, mend it. **The stored date does not change at midnight**: a write on every
device every night would sync for nothing and could undo a flip made elsewhere; it only reads as today everywhere. (If you find a place where that can't be made true, say so.) Flipped late, it counts for today and comes back by its repeat, as a flip does now.

Others near you: 245 (Settings' sounds and every spelling), 243 (where the Flipboard is found on the iPhone), 240 (`SyncAppDelegate`).

# 186: the Mac says when an update is ready, with an orange dot on Settings

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block, the Round 37
record), then `dev/SUPERVISOR.md` section 3's rule on what costs nothing at rest ("no timer with nothing pending",
"nothing endless in the Mac's toolbar"), `HITList/Support/DesignSystem/README.md`,
`HITList/Views/SidebarView.swift` (`SidebarSettingsButton`), `HITList/Services/Sync/SyncRecovery.swift` (`relaunch`)
and `HITList/Views/Settings/Mac/MacAboutSection.swift`.

George, 2026-12-01:

> For Todoist, the iOS app auto-updates as expected, but the Mac app has a notification/dropdown to update it with an
> orange dot on the Settings menu indicating when it's ready to be updated, which is a good system. Of course the Mac
> app will still auto-update after restarts and such, but otherwise the user can update it manually and quickly and
> easily when they see the orange dot. Perhaps even make the small orange dot clickable as an "Update and Restart"
> option.

## What is true on a Mac (read this twice)

- HITList's Mac app comes from TestFlight today and from the App Store after 1.0. **Only the system installs it.**
  This Mac's log shows `appstoreagent` doing so by itself three times ("Starting TestFlight installation for
  com.trammells.hitlist userInitiated = NO" at 2026-11-24 00:21:56, 2026-11-24 04:34:32 and 2026-11-30 21:42:00;
  the last one twelve minutes after the app had quit; at the second, "Skipping duplicate install … phase =
  'Waiting'", four hours after the first). No public API lets an app install its own update, start TestFlight's or
  the App Store's, or ask either whether a newer build exists. Do not look for a private one.
- Todoist's Mac app updates itself (it is not from the App Store), so its dot means "downloaded, restart to use it".
  Ours can mean exactly that only when the system has put the new build on disk while HITList is open.
- What an app can know by itself: that the bundle it was started from now holds a newer build than the one running
  (the `CFBundleVersion` in the Info.plist on disk against the process's own).
- What an app can do: relaunch itself (`SyncRecovery.relaunch`, used by Settings → iCloud & data), and open TestFlight
  or the App Store.
- What it can learn from outside: that a newer version has been **released**. For an App Store build, Apple's own
  lookup (`https://itunes.apple.com/lookup?bundleId=com.trammells.hitlist`) says which version is on the store. For a
  TestFlight build there is nothing of Apple's to ask, so the project publishes one small file on its own site with
  each release: `https://aeronyx.github.io/HITList/version.json` (`{"version": "0.9.21", "build": 36, "released":
  "2026-12-02T03:10:00Z"}`; the supervisor makes `scripts/release.sh` write `docs/version.json`, you do not touch the
  script; write the file's format into your report as the contract). A build reaches TestFlight some minutes after
  a release, and an outside tester a day later, so "released" is not "ready on this Mac": the words must not say it is.

## Find out first (an hour at most), and write it down

What does macOS 26 do when an update arrives while HITList is open: install under the running app (then the bundle on
disk is newer, and a restart is all it takes), wait until it quits, or quit it? Evidence, in this order: this Mac's
log around the three times above (`/usr/bin/log show --start … --end … --predicate 'process == "appstoreagent" OR
process == "installcoordinationd" OR process == "runningboardd"'`, was HITList running, what was it told, when did
the install finish; the older entries may be gone), Apple's documentation and release notes, developers' accounts.
Never start, stop or touch `/Applications/HITList.app` or TestFlight to find out. Put what you found, with the log
lines, in `round-38/186/FINDINGS.md` in the notes folder and at the top of your report: it decides which half of
this brief George will meet first, and the supervisor reads this Mac's log again when 0.9.21 itself arrives.

## What to build (macOS only; on the iPhone and iPad nothing changes and nothing new runs)

1. **`AppUpdate`**, one observable thing with three states: nothing; **released** (a newer version is out, not on
   this Mac yet); **ready** (a newer build is on disk: restart to use it). Ready wins over released.
2. **Ready, known from the disk**: compare the build on disk with the running one when the app becomes active, when
   the Mac wakes, and when the bundle changes if a file-system watch of the bundle works inside the sandbox (find
   out; do not poll). Write one line to the app's log (category storage) when a newer build is first seen, with both
   build numbers and the time: his Mac's log is how the supervisor learns what the system really does.
3. **Released, known from outside**: at most once a day, on becoming active, and never from a Debug build or a build
   with a store suffix. An App Store build asks Apple's lookup; a TestFlight build (its receipt is named
   `sandboxReceipt`) fetches the project's file. A plain GET, no cookies, no identifiers, nothing sent but the
   request itself; a short timeout; any failure is silence (no dot, no words, try again tomorrow). A file whose
   `released` is less than thirty minutes old is not believed yet. Only a higher build (or, from the store, a higher
   version) counts. Nothing is kept but the day of the last check and what it said.
4. **The dot**: small and orange, at the trailing end of the sidebar's Settings row, in both states. It is a control
   of its own: its click does not open Settings, it opens a small card anchored to it. Ready: "HITList 0.9.22 is
   ready." and the button **Update and Restart**. Released: "HITList 0.9.22 is out. TestFlight installs it by itself;
   to have it now, update it there." and the button **Open TestFlight** (an App Store build: the same with the App
   Store and **Open App Store**). Write the words in the card's plain voice and keep them true for an outside
   tester whose TestFlight does not have the build yet. The dot has a tooltip, a VoiceOver label and an identifier;
   it does not pulse, breathe or animate at rest.
5. **Update and Restart** relaunches through `SyncRecovery.relaunch` (its failure sentence is there already). It never
   restarts over a person's typing: with a quick-add card or a task's card open with something unsaved, the app
   already refuses to end itself (`PopoutController`, "does not end or relaunch itself under an open card"); follow
   that rule and say what the card shows then.
6. **Open TestFlight / Open App Store**: `NSWorkspace` opens TestFlight (find the documented way: the app by its
   bundle id `com.apple.TestFlight`, or the `itms-beta://` scheme; no App Store Connect id of ours goes into a tracked
   file) or the Mac App Store's Updates page. When the system then puts the build on disk, state 2 takes over by
   itself and the card's button becomes Update and Restart.
7. **Settings → About says the same**, as a row above the version: nothing when there is nothing; otherwise the
   card's sentence and its button. No switch, no "Check now": nothing here is a setting.
8. **For looking at it without an update**: launch arguments for a Debug build on a side store that put `AppUpdate`
   in each state (`-appUpdateState ready|released`, `-appUpdateVersion 0.9.22`), and one that points the outside check
   at a local file, so the pictures, the UI test and the supervisor's own look need no network and no real update.
   And the real thing once: build the Debug Mac app into a folder of your own, launch it on a side store, then
   build again with a higher build number into the same place while it runs, and see the dot arrive and the
   restart come up as the new build. Say in your report whether it did.

Decide what this brief does not say the way the app already decided it elsewhere, and list each such choice in your
report as George's to reverse.

## What you may not change

- `scripts/release.sh`, `docs/`, the entitlements (the Mac app already has `com.apple.security.network.client`).
- `ScreenMenu.swift` (brief 184's): the toolbar's gear gets no dot this round; if you think it needs one, write the
  diff in your notes folder and say so.
- Anything on iOS. Wrap the whole of it in `#if os(macOS)`.

## Ownership

New files under `HITList/Services/Update/` and `HITList/Views/Update/`; `HITList/Views/SidebarView.swift`
(`SidebarSettingsButton` and where it is used, nothing else); `HITList/Views/Settings/Mac/MacAboutSection.swift` and
`AboutSettingsGroup.swift` (the one row); one line in `HITList/HITListApp.swift` to start it on the Mac; tests of your
own (`AppUpdateTests`, a Mac picture test or UI test of your own). Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first where there is logic (which state wins, what counts as newer, the thirty minutes, once a day,
  a failed fetch is silence, a Debug or suffixed build never asks, the receipt's name decides whom to ask, nothing
  restarts over typing), then green: core, Mac and iPhone suites.
- The Mac at rest with the dot showing: 0.0% CPU between a companion's moves; no timer armed with nothing pending.
- Pictures in `round-38/186/` in the notes folder, the Mac, dark, demo data on a side store
  (`scripts/window-shot.sh`): the sidebar with no dot, with the dot, each card open, About in each state. Read each
  for the floors (12 pt from text to a card's border, 6 pt between controls) and for the dot's place against the
  row's own text and the sidebar's edge.
- Your report: FINDINGS first; what a person will see, in words George could paste into release notes; the file's
  format; each choice of yours he might reverse; the table COMMON asks for.

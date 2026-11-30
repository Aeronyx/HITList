# 179: the ring's inbox on a device: an id of its own, switches that do not undo each other, and no clock ticking at rest

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 37 block, the Round 36
record), then `dev/briefs/ROUND-36.md`, and the review you are answering: `round-37/review/client.md` in the notes
folder (findings 2, 3 and 4; finding 1 is brief 177's, the supervisor's, in `HITListApp.swift` and `AppGroup.swift`).

The claim, parse, save and ack order held up under the review, and so did the wake-up's single answer. Do not
rework them. Three things are to mend, and each is small.

## What must be true

1. **A device's id is its own, and no restore carries it** (finding 2). The id the relay knows a device by
   ("iPhone-1A2B3C4D") lives in the app group's settings, which an iCloud backup and Migration Assistant copy to a
   new device; the inbox key does not travel (`ThisDeviceOnly`), so the new device is connected again by hand and
   then claims under the old one's id. The relay hands a held capture back to "the device that holds it", so both
   add it, and each claim replaces the other's push token. Afterwards: a device that is connected fresh (no key was
   on it) has an id nobody else has; **George's Mac and iPhone, connected today, keep their ids through the
   update** (their held captures and push tokens hang on them); a Disconnect and Connect on one device never makes
   a capture a second task (what guards that today, `addedIDs`, must survive it, with a test).
2. **A wake word's switch never undoes another device's** (finding 3). `setWakeWord` sends the whole list built
   from this device's last copy of it: Jarvis switched on at the iPhone and, within the Mac's next minute, TARS at
   the Mac, and Jarvis is gone. The supervisor's choice: the device asks the relay for its settings at the moment of
   the tap and builds the list from that answer (no new route, nothing for the relay to learn: brief 178 changes no
   route either). When the relay cannot be asked, the switch does not change and the page says why, as for any
   other failure there. A test with two devices on one pretend relay, each switching a different word.
3. **No clock ticks while nothing is pending** (finding 4). A repeating 60-second timer asks the relay for as long
   as a device is connected, on the Mac all day. Brief 176 asked for it as the way a capture arrives when no
   wake-up does, before a wake-up had ever been seen to work; they work (`ROUND-36.md`, "After the release"), and
   the handbook's rule for anything that syncs is "no timer with nothing pending: every timer is one `Task.sleep` to
   a known deadline, armed by an event". The supervisor's choice, George's to reverse:
   - **While the relay says this device's wake-ups work** (`InboxPushState`: configured, registered, a push Apple
     took, no error since), nothing ticks. A check is made when something happens: a launch, the app coming
     forward (on a Mac, `NSApplication`'s activation and the wake from sleep: a Mac app left for another keeps its
     scene "active"), the relay's wake-up, a push or refresh in the background (`WidgetRefresh.settle`, as now), the
     network coming back, Connect, Check now, a test capture, and a new push token from the system (at once, so the
     relay never keeps a dead one).
   - **While they are not known to work** (no push key at the relay, no token yet, Apple refused it, never one
     taken), the minute's look stays, as one sleep armed again by each check that ends, and stops the moment a claim
     says wake-ups work.
   - Prove both on a pretend relay with an injected clock: a day of nothing costs no request in the first state;
     in the second a capture is taken within the minute. And say what a Mac that slept through a push does on waking.
   Where a hook you need lives in a file that is not yours (`HITListApp.swift` and `AppGroup.swift` are the
   supervisor's this round; `SyncAppDelegate.swift`, `WidgetRefresh.swift`), prefer your own observer inside
   `Services/Inbox/` (`NSApplication.didBecomeActiveNotification`, `NSWorkspace.didWakeNotification`,
   `UIApplication.willEnterForegroundNotification`, `NWPathMonitor` if nothing of the app's already says the network
   is back: look first, `SyncEngine` has one). If a line must change in a file that is not yours, write the diff in
   your notes folder and say so.
4. **The page says what the last check found.** If a check finds this device is not connected (the key gone), the
   page and anything armed follow at once, not at the next launch.

## What you may not change

- The relay, its routes, or what a 0.9.19 device sends: 0.9.20 on a phone must work against the relay George has
  deployed today, and against brief 178's.
- Where the page is listed (`StreamRingListing`): a friend's Settings never shows it.
- No system question: nothing here asks for notifications, in front or behind.

## Ownership

`HITList/Services/Inbox/**`, `HITList/Views/Settings/StreamRingSettingsSection.swift`, core's `InboxProtocol.swift`
and `InboxLink.swift`, and the tests `StreamInboxTests`, `StreamRingSettingsTests`, `StreamRingUITests`,
`InboxProtocolTests`, `InboxLinkTests`. Nothing under `relay/`, nothing in `HITListApp.swift`, `AppGroup.swift`,
`dev/`, `CHANGELOG.md` or `WhatsNew.swift`.

## Done

- A failing test first for each of the four, then green: core, Mac and iPhone suites, and `StreamRingUITests`.
- The Mac at rest, connected, wake-ups working: no request to the relay in ten minutes of a Debug build on a side
  store against a pretend relay of your own on localhost (the app's log line for each check is the count), and the
  process's CPU between events 0.0%. Never a real relay, never a `workers.dev` address.
- Pictures of Settings → Stream Ring on an iPhone 16 simulator and the Mac only if a word or a row on it changed.
- Your report: the four items, each with the test that failed first; every change a person will notice, one line
  each; what you chose where this brief left a choice; what cannot be proven without George's devices; and the
  table COMMON asks for.

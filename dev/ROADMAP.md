# HITList roadmap

What is being built now, what comes next and what is parked. The supervisor rewrites this file at the start and end
of each round; delegated sessions never edit it (their rows conflicted at every merge). What shipped, release by
release, is in `CHANGELOG.md`; how each round ran is in `dev/briefs/COMMON.md`; George's standing decisions are in
`dev/SUPERVISOR.md` §7. Rewritten 2026-11-10: the file had grown a row per brief (history is in git before that date).

## Now: 1.0.5, George's notes on 1.0.4 (round 46, the night of 2027-01-02)

Four notes (`dev/briefs/ROUND-46.md`, briefs 248 to 250): taps that waited a second for the first fireworks of New Year, the Flipboard's place (top left, and behind Today), a quieter @private, and sounds that deserve the name. On master; it waits for
George's ear, then for the release.

## Before: 1.0.4, their notes on 1.0.3 (round 45, the night of 2026-12-30 to 31)

George's second list as somebody who lives in it (`dev/briefs/ROUND-45.md`, briefs 240 to 247): sync that heals itself, lists on the Mac that keep up with a
finger, a date in one press, Browse in the home bar with the Flipboard's round button, sounds that fit the name, a color wheel, the number on the icon, "an
update is out", the description's tools at the description; and the reviews 1.0.3 went out without. Released 2026-12-31.

After it, theirs to say: "Use with Siri Requests" (finished, needs the App ID's Siri capability); what "Move it to 5 PM" does to an overdue task; sections in a
Group, if they are missed; the friends' move to the new sync engine, as below.

## Before: 1.0.3, the first day as the main app (round 44, 2026-12-28 to 29)

George's notes after a day of living in it (`dev/briefs/ROUND-44.md`, briefs 228 to 239): "Add task" and lists that keep still, a text editor for descriptions,
places that are kept, the row under the mouse and sorting by hand, rain on the Mac's creature, a sound, Settings at the top right of every iPhone page, a task on
the Lock Screen, speech, paste, Siri in one breath; and tests and a release that take a fraction of the time. Released 2026-12-29.

## Before: 1.0.2, the bottom bar answers at once (round 43, 2026-12-28)

## Before: 1.0.1, Claude in HITList (round 42, 2026-12-27)

The afternoon of 1.0, with everything over from Todoist: "I want Claude Duet to have a clean and seamless way of interacting fully with
HITList just like it could with Todoist … a more official Connector/Integration … It should have full capabilities inside HITList."
Round 42 (`dev/briefs/ROUND-42.md`, briefs 221 to 227) makes HITList a connector of the Claude account, through the relay the Stream ring has:
the relay signs Claude in, HITList on the Mac or the iPhone does the work, with eleven tools in place of seven. It waits for George: the
relay's `setup.sh`, the release, and the connector added in Duet.

After it, from what the round left: sections or an order set by hand, if they are missed; the friends' move to the new sync engine, as below.

## Before: 1.0.0, the build George lives in (round 41, the night of 2026-12-26 to 27)

He asked for it at 23:35: "I am almost ready to use HITList over Todoist as my primary notetaking app … help me proceed
with finalizing and releasing HITList 1.0 sometime tomorrow." Round 41 (`dev/briefs/ROUND-41.md`, briefs 216 to 220) is his
notes on 0.9.23: every toast goes with a swipe, and "Added to Inbox · Open" after a task is added; an editor that keeps
still, puts the cursor under the finger, loses no key and never wakes a date that was in the title; Claude Duet, through a
shortcut, under the same rule of @private and @claude; and his last import from Todoist, rehearsed. Brief 217 (the engine
told which rows a save inserted) is finished and waits on `after-1.0/217-sync-told-inserts`.

After it: he brings his Todoist over "for the final time", and his friends get 1.0 through TestFlight. Their move to the new
sync engine still waits for the rehearsal and his `HLRollout` record; it follows, and says nothing against 1.0.

## Before: 0.9.23, the build George used before 1.0 (round 40, 2026-12-03; released that evening as build 37)

0.9.22 was prepared and never released: its release stopped at the preflight on 2026-12-03, the morning George's Mac
went from macOS 26 to 27.2.1. Round 40 (`dev/briefs/ROUND-40.md`, briefs 212 to 215) is that mend (the toolbar's last
item on macOS 27, and two tests that leaned on a hidden window being displayed) and his answers to the questions
0.9.22 left open: search shows at most three completed tasks and Completed has a search field of its own; Delete
always asks and a move from a row can be undone; only a task's own reminder notifies, with "Tasks with a time" a
switch that starts on where notifications already were; and "every third day", "a week from Friday" and "21 days from
today" read right. 0.9.23 carries everything 0.9.22 held, which follows.

### What 0.9.22 held (round 39, 2026-12-02 to 03)

0.9.21 (build 36) was released on 2026-12-02 and George imported his Todoist account into it on his Mac that morning
("quite successful … I am quite happy with the import and am ready to officially start using HITList for myself").
His notes the same day, and thirteen one-lens reviews of 0.9.21 as released, are round 39 (`dev/briefs/ROUND-39.md`,
briefs 188 to 201, 208, 209 and 211): his 4,396 completed tasks brought from Todoist too ("for bookkeeping's sake");
Siri by the app's name and by his ring's; Phase's third fold and Hush finished (Quill's sprites wait for a round of
their own: he liked none of the candidates, and said so twice); the Mac's window, which lagged for a moment at the
red button; a task with a time before the day's tasks without one, inside each priority; an overdue repeat landing
on its next future date; the location question after the first task; dates said in words; Shared Tasks made fit
for two people who have not seen it; backups, the update dot and small hardening from the reviews; and the move to
the new sync mended before he gives the word. From this version HITList needs iOS 26 or macOS 26.

**For 1.0, as he has decided it** (2026-12-02: "I'm not planning to post on the App Store yet, if ever; this will
remain an app for friends for now"):

1. **His friends move to the new engine** (stage 6 in the table below). The code that moves a store was mended in
   round 39 and read three times each by two reviewers; a device on 0.9.16 to 0.9.21 still moves the old way. So:
   every device of every friend on 0.9.23 first (checked device by device; every Mac quit and reopened), the
   rehearsal on iCloud's Development side with a second device, then one `HLRollout` record named `everyone` that
   he makes in the CloudKit Console with `minBuild` set to 0.9.23's build, paused first, then not. The conditions
   are in `dev/SYNC-ENGINE.md` section 14 and in the round's hand-over. He has said: "I'll wait on telling my
   friends to move until we're ready."
2. Whether 1.0 waits for the mirror's removal (stage 7 wanted two weeks without a sync report after the last friend
   moved) or ships with both engines in it.
3. What was never proven: Shared Tasks with two accounts (a fourteen-step script for him and one friend is in the
   hand-over), VoiceOver with a person, Siri's phrases by voice on his own phone.

The App Store's paperwork (support and privacy URLs, privacy answers, screenshots, the name beside an app called
"The Hit List") is shelved with that decision; the draft is kept in the supervisor's notes.

**The round after this one** (from the reviews; briefs not yet written): the sync engine told which rows a save
inserted (today every such save costs a whole compare: 88 of them after his import); a way back for everyone,
should the engine fail in the field; the safety net (Import JSON held until a device has its tasks, named copies of
backups, a daily backup after an account change); the Mac (⌘Q with a card open loses typing; the menus after the
red button; the list that re-measures every row); days counted between local dates everywhere; work at rest; the
system surfaces; the iPad's three mends; a sweep of words that are untrue for a friend; Shared Tasks' later list;
the editor's title keeping every key typed at a machine's speed on a real iPhone ("!30mb" in half a second loses
"!3", on 0.9.21 too: it needs his phone to prove a mend); a toast that takes a tap anywhere and lets a swipe through
to the row it covers (round 40 tried an Undo-only pill and took it back: George's rule is that the toast is entirely
clickable); a search word that is also a filter's word ("today", "may", "p1") searched as text too; a look at the
whole Mac app on macOS 27, which this Mac runs since 2026-12-03 and no round has photographed; and Quill, beginning
with a question to George.

## Before: 0.9.21, the build George means to live in, with his Todoist in it (round 38, 2026-12-02)

0.9.20 was released on 2026-11-30. His notes on it the next day, and "I want to import my Todoist tasks over into
HITList before we release 1.0 later this week so I can really start using the app", are round 38
(`dev/briefs/ROUND-38.md`): a swipe carried through acts and a swipe's Delete always asks; the row's menu ends
Reschedule with a calendar; one pill of one size on every screen, Upcoming's layout inside its menu; hours and counts
said in words ("tomorrow at four", "every two weeks"); an orange dot on the Mac's Settings when an update is out; and
the whole Todoist account through the person's own token, with a preview, a backup of its own, and Undo one import
at a time. He releases 0.9.21 and imports on his Mac.

What his "1.0 later this week" needs decided, none of it built: **his word for his friends** (stage 6: the
`HLRollout` record; after it, their devices move by themselves) and whether 1.0 waits for the mirror's removal
(stage 7 wanted two weeks without a sync report) or ships with both; **the App Store's paperwork** (support and
privacy URLs, privacy answers, screenshots); what was never proven (iOS 18 and macOS 15, Shared Tasks with two
accounts, VoiceOver with a person). From this round: what his first real Todoist read shows; whether a swipe should
act at half a row (a swipe of our own); a dot on the toolbar's gear; ordinals and "p one" said aloud.

## Before: 0.9.20, what a review of round 36 found, and Switchboards that fold (round 37, 2026-11-30)

0.9.18 and 0.9.19 (both released 2026-11-23) brought the "!" list, reminders in words and the Stream ring. George
moved the session back to Fable on 2026-11-30 and asked for a review of that work: five reviewers, one lens each, and
round 37 mended what they found (`dev/briefs/ROUND-37.md`): a Development build's settings follow its store (it
could unplug his ring), the relay's ways of making one capture two tasks or leaving one in a pocket, the ring's
device id and its timer at rest, five readings in quick add, a reminder that rang twice, and every Switchboard folds.
He releases 0.9.20 and redeploys the relay.

The road to 1.0, as George was told on 2026-11-20 and again on 2026-11-30: his own days on the engine (since
2026-11-20, no fault reported), his word for his friends (stage 6 below: the `HLRollout` record), two weeks with no
sync report, then the release that removes the mirror (stage 7); App Store paperwork beside it (support and privacy
URLs, privacy answers, screenshots); (the iPhone's tab switches, owed since round 34, are done: round 43); and what
was never proven (iOS 18 and macOS 15, Shared Tasks with two accounts, VoiceOver with a person, the share extension
and the window on a real Mac).

## Before: 0.9.16, the build that moves everyone to the engine (rounds 32 to 34, 2026-11-16 to 18)

George, 2026-11-18: "I want to be very confident in the next build we release and I also want it to force everyone
to move over to the new sync engine so we can settle this once and for all … Please take more time to prepare a
build that is truly worthy of both the new sync engine and to be sent to a wider group of friends"
(`dev/briefs/ROUND-34.md`; 0.9.14 and 0.9.15 were prepared and not released). The engine's road is
`dev/SYNC-ENGINE.md` section 14.

| Stage | What | Status |
|---|---|---|
| 1 | On real devices | done, round 31 |
| 2 | Close what can lose or hide a change | done, round 32; the contract suite and the two simplifications wait for the first live week |
| 3 | His decisions | done: plain fields; a sign-out keeps the tasks on the device (round 33) |
| 4 | The move rehearsed, Mac and phone, with a copy of his own tasks | done, round 32 |
| 5 | Live for George only | **done**: his Mac and iPhone moved on 2026-11-20 (0.9.16) and have synced on the engine in Production since |
| 6 | Everyone, moved by the app itself | **built, switched on, waiting for his word** (round 34): one record he makes in the CloudKit Console; reviewed twice by agents told to break it; rehearsed on iCloud's test side with his phone as the second device. Never yet run in Production |
| 7 | The mirror and its instruments removed | a release, after every tester's devices have moved and two weeks without a sync report |

Round 34 also: a sweep of every screen in 358 pictures and its fixes (a wrong date for "3 days ago", the Week
layout cut off in a narrower window, the Mac toolbar's capsule, the largest text sizes), the iPhone's tab switches
and Settings measured on George's phone, the history rewritten, and a cleanup of 71 old sessions and 110 GB of
worktrees. Round 33 (`dev/briefs/ROUND-33.md`): Upcoming's Week layout, quick add's chips on one scrolling line,
shorter tips, the Calendar settings page, a repository with no identifying strings. Round 32: six reviews of the
whole app and their findings fixed.

After the move, on the way back (`dev/SYNC-ENGINE.md` section 13): a mark on a zone that everyone left, so a
device that never moved does not follow it; the mirror's deletions taken down for the engine in the gap between
two of one person's devices moving.

## Before: 0.9.13 (round 30, 2026-11-16, the day after 0.9.12 was released; released that day)

George, on releasing 0.9.12 (`dev/briefs/ROUND-30.md`): grouped switches should "maintain their old timing … it's
okay to have default reset times for a Switchboard but they shouldn't be locked to that reset time"; and "continue
freely on the separate container for the iCloud engine if you think that's the best approach".

| Brief | What | Status |
|---|---|---|
| supervisor | Flipboard: a switch keeps its own repeat on a Switchboard; one on the board's cadence resets with the board, any other keeps its own days; the card's interval on a board; a new switch on a board starts on its cadence. Nothing new stored | merged, awaiting release |
| supervisor | The engine's own iCloud container, `iCloud.com.trammells.hitlist.sync`: registered, entitled, the probe (18 of 18) and two Debug Mac apps run through it on CloudKit Development; the release script knows it; the Mac registers for pushes when the engine starts | merged, switched off |

Next for the engine (`dev/SYNC-ENGINE.md` sections 12 and 13): **a push waking the engine, proven with a second
device** (a Debug build on George's phone beside the Mac; two apps on one Mac cannot show it); plain or encrypted
fields (his to decide); the move from the mirror rehearsed on a copy of real data; one contract suite run against
both the pretend iCloud and CloudKit Development, so a rule the two read differently is found by a test and not by
a reviewer; the simplifications the review named and did not do. Then his devices first, then the friends, in a
release that sets `SyncEngineSwitch.isAvailable` and `release.sh`'s `SYNC_ENGINE_LIVE`, after the engine's
container's schema is deployed to Production.

## Before: 0.9.12 (rounds 28 and 29, 2026-11-15: the night 0.9.11 was released, and the afternoon after; released that evening)

George, minutes after releasing 0.9.11 (`dev/briefs/ROUND-28.md`): the creatures in the Theme menu had "got so
small" and Quill looked "like he's melting"; and "If we need to make our own engine for proper cloud sync, let's get
started. I want it to be professionally built." So this version carries the Theme menu put right, a hole in the
editors closed, and **HITList's own sync engine, built and switched off**: every device still syncs through
SwiftData's mirror exactly as in 0.9.11. The design is `dev/SYNC-ENGINE.md`.

| Brief | What | Status |
|---|---|---|
| supervisor | The Theme menu: Quill in his own sprite on his corner; the Mac's creatures grow with their boxes | merged, awaiting release |
| supervisor | The engine's design, the contract in code, the merge rules; the fixes the review found in code nobody owned (the CloudKit transport, the ledger, the SwiftData store, the editors) | merged, awaiting release |
| 138 `sync-proof` | The merge rules and the contract proven: every rule, 21,700 generated cases; six holes found and closed | merged |
| 139 `sync-core` | The brain, `SyncCore`: finds what changed by comparing, settles what arrives, holds, the exact status | merged |
| 140 `sync-fake-cloud` | A pretend iCloud that keeps the real one's rules, every failure on a switch; the simulation's rig; invariants I1 to I9 | merged |
| 141 `sync-swiftdata` | The six models as records and back; the engine's memory on disk, bound to its store file | merged |
| 142 `sync-cloudkit` | The transport on `CKSyncEngine`; `CKRecord` both ways; a probe that passes on CloudKit Development | merged |
| 143 `sync-wire` | The engine in the app behind the switch: life cycle, the mirror's events fed on the engine, the move, two whole devices in hosted tests and by hand | merged, switched off |
| 144 `sync-status` | The bolt and Settings → iCloud on the engine's own status: exact counts, the holds and their buttons | merged, switched off |
| 145 `sync-sim` | The brain on the rig: thousands of random histories on several devices, every fault, the invariants held | see the Round 28 record |
| 146 `sync-review` | An independent review: twenty findings, twelve of them ways to lose data, each proven where it could be | merged; open ones listed in the record |
| supervisor (round 29) | A tapped reminder crashed the app on iOS 26 (two reports from a friend): the system is answered on the main thread | merged, awaiting release |
| supervisor (round 29) | The engine reviewed "as a lead Apple developer with a focus on efficient simplicity" (`dev/briefs/ROUND-29.md`): it deletes only what was deleted, so the mass-deletion hold, its numbers and the vouch are gone; a released build cannot switch it on; no whole-store reads per save or per fetch; a lost answer no longer undoes the person's next change | merged, switched off |

## Before: 0.9.11 (round 27, 2026-11-14, the evening after 0.9.10's release stopped at Apple's agreement; released 2026-11-15)

0.9.10 (round 26: sync's marks from the mirror's own events, no polling, no endless animation) was prepared and
never uploaded; its work ships in 0.9.11. George's notes on it and on 0.9.9 (`dev/briefs/ROUND-27.md`): the bolt
must not be filled while records differ, the creatures are too still, Flint's blink and rain, Phase's rain look,
Quill's place on his box, the calendar, the app's long name, an import from Todoist.

| Brief | What | Status |
|---|---|---|
| supervisor | The bolt's record check: filled only once a fresh read of iCloud's records matched this device's; on events, never on a timer; what differs said in words; Check iCloud… settles it | merged, awaiting release |
| 132 `alive` | An idle every 4 to 12 s in the default states; a cheer of its own for each creature when a task is completed | merged, awaiting release |
| 133 `flint-moves` | Flint's blink as a lid, his own wing over his head in the rain, the same head asleep; his daytime frames pinned | merged, awaiting release |
| 134 `phase-rain` | Phase looks down and to the left in the rain | merged, awaiting release |
| 135 `small-things` | Quill on the corner of Midnight's box; "short for Human-In-The-List" in About | merged, awaiting release |
| 136 `calendar` | Settings → Calendar, calendars by account, Google Calendar's way in, an event's card, Add to Calendar | merged, awaiting release |
| 137 `todoist-import` | Import from Todoist's backup ZIP or a project's CSV: preview, nothing doubled, undo | merged, awaiting release |

Open from this round: `Deduplicator`'s survivor rule ties when two copies share an id and a `createdAt`.

## Before: 0.9.9 (round 25, 2026-11-12, the evening 0.9.8 was held back; released that night)

George's notes on 0.9.8 (never released; its work ships in 0.9.9): a reminder a friend could not set from a task's
title, a gryphon cub in Gargle's place, Phase's black eyes, Nod's canopy without its handle, Tuck asleep with a
mouth, and new seats on the theme boxes in Settings.

| Brief | What | Status |
|---|---|---|
| 127 `phrases-on-a-task` | A reminder typed in a title works on a task that has a time, typed now or stored; "tonight"; the scan of every phrase that leans on the task | merged, awaiting release |
| 128 `flint` | Flint, a cartoon gryphon cub for Graphite, in place of Gargle: 61 frames, his weather, `fly` | merged, awaiting release |
| 129 `phase-eyes` | Phase's black eyes on every frame; he looks at the snow, worried when it is deep | merged, awaiting release |
| 130 `nod-tuck` | Nod's canopy floats, no handle; Tuck asleep has a line mouth and lower eyes | merged, awaiting release |
| 131 `swatch-seats` | Settings: Quill over a corner, Flint in the air, Tuck centred, Glim's lantern below his box | merged, awaiting release |
| supervisor | The rename to Flint; sketches for Tuck asleep and Flint; "Remove Date" clears a reminder before the time | merged, awaiting release |

Round 24's briefs (121 to 126: rain as blue water, Phase see-through, the engine's glow, Quill's face, Nod's eyes,
the Flipboard's rows with lights) and round 23's (116 to 120) are in the same release.

## Next (in this order unless George says otherwise)

1. **George's eye on round 25's choices** (`dev/SUPERVISOR.md` §7: the name Flint, a stored reminder phrase waking
   in the editor, "tonight", Phase's rain gaze, Tuck centred and Button left; from round 24 the rows' narrower
   tiles and a row scrolled by trackpad on a real Mac), **and his friend's on the Duo** (rounds 21 and 22: the title row's controls, the
   cards, the companion on the tab bar; whether the title should stay put while a list scrolls); quick add's chips
   on two or three lines.
2. **The Duo's inner display, for real.** Nobody has seen it since October: Device Hub could not list the round's
   simulators (`killall -u "$USER" CoreDeviceService` in George's Terminal, then `108-duo-inner/unfold.sh`). Then:
   the system's bar column on its side, how sheets are sized there, Settings closing on a fold, the keyboard.
   **What happened to "Shave"** (round 20) is still open: Check iCloud… on each device names it.
3. **Widgets, third pass**: a Control Center "Add task", calendar events in the Upcoming widget, an "Add task"
   widget.
4. **The Mac window's shape on macOS 27.** Since 0.9.0 (21) the app draws its own sidebar rows, selection and toolbar
   controls; whether the sidebar column floats (26) or sits flush (27) is still the system's. Owning it means our own
   split view and top bar. Decide after a friend's screenshot on macOS 27.2 (still owed).
5. **Accessibility with a person, and the audit in the ordinary run.** Round 19 wrote the labels and the audit
   (`TEST_RUNNER_HITLIST_AUDIT=1`; it passed on a fresh iPhone 17 simulator, every finding excluded with a written
   reason; round 20 moved many screens, so rerun it). Wording and order need someone who uses VoiceOver; Full
   Keyboard Access on the Mac was never switched on; the audit joins the ordinary UI run once it has passed at
   night and on a second device size.
6. **Shared Tasks with two Apple accounts**, tested with a friend (untested since 0.7.1).
7. **The share extension on a real Mac**: Safari's Share menu was never seen (macOS offers a new share extension
   only once it is switched on in System Settings); pickers for a Group and a date on the card.
8. **The Mac's task list.** It is still the system's `List`: a completed row's gap closes in one frame and the
   completion flash snaps, where the iPhone eases both (brief 75's audit). Drawing our own rows there, as the sidebar
   does since 0.9.0 (21), fixes both and removes the last system-drawn selection.
9. **Quick add's guide**: tapping an example opens quick add with it typed (the card has no entry point that starts
   with text); the widgets' and the Duo's own shorter day forms follow the one formatter where they fit.
10. **Companions in nested screens by theme**, as George described, and more skies if he wants them (wind, fog, a
    cold snap); the Mac's companion idles only while HITList is the front app.
11. **A user's own companion.** Extras → Companions → "Choose your own…", a sprite sheet from Files, the way the
    completion sound already takes a file. Characters other people own can live on someone's own device this way; the
    app and this public repository ship only original ones.
12. **The first-run day pass after the first frame**: it runs inside the app's start-up (6.8 s for 20,000 tasks;
    real stores are small today), and an import that can restore the backup it takes.

## George's, no code needed

- The App Store is shelved (2026-12-02): if that changes, its prerequisites are a support URL, screenshots per
  platform, an age rating and a look at the name.
- CloudKit schema deploys before a release that changes the model (the supervisor says so in bold).
- Side stores and old worktrees to delete by hand (listed in each round's hand-over).

## Parked

- The home-server backup (a design relic in `dev/DESIGN.md` §5; iCloud's private database is the store).
- CI that archives and uploads on a tag (`scripts/release.sh` does it locally in one command; CI runs the tests).
- Localisation (English only while the wording still changes every round).
- Collaboration beyond Shared Tasks, comments, boards, a right sidebar, light mode: decided against (§7).

## Shipped

Newest first; one line per release, details in `CHANGELOG.md`.

- **0.9.21**, 2026-12-02: the whole Todoist account through the person's own token; a swipe carried through acts;
  one pill of one size on every screen; times said in words; an orange dot on the Mac when an update is out.
- **0.9.20**, 2026-11-30: every Switchboard folds; a reminder at the task's own time rings once; "tonight at
  1", "!at 5pm" and "Remind me tomorrow to …" read right; the ring's relay and its inbox hardened after a review;
  a build run from Xcode keeps its own settings.
- **0.9.19**, 2026-11-23: the ring's wake words (Task, Jarvis, TARS), chosen on Settings → Stream Ring; the relay
  reads Stream's MCP as it really answers.
- **0.9.18**, 2026-11-23: a list of reminders on "!", reminders and times in words; what George says to his Stream
  ring becomes a task through a relay of his own, with wake-up pushes.
- **0.9.17**, 2026-11-20: the bolt keeps still on the new sync; what waited offline goes at once; Settings → iCloud
  & data is a friend's page, the rest behind seven taps.
- **0.9.16**, 2026-11-20: HITList's own sync engine, live for George's devices that day and waiting for his word
  for everyone else; Upcoming's Week layout; quick add's chips on one line; a sign-out keeps the tasks; six reviews
  of the whole app (0.9.14 and 0.9.15 were prepared and never released).
- **0.9.13**, 2026-11-16: a switch keeps its own timing on a Switchboard; the engine's own iCloud container.
- **0.9.12**, 2026-11-15: a tapped reminder no longer crashes on iOS 26; the Theme menu put right; editors save
  only what was changed; the sync engine on master, switched off.
- **0.9.11**, 2026-11-15: the bolt fills only when the records were compared and found the same; creatures that
  move every few seconds and cheer; Settings → Calendar and Add to Calendar; Import from Todoist (0.9.10 was never
  uploaded).
- **0.9.9**, 2026-11-12: a reminder typed in a title works on a task that has a time; Flint the gryphon cub; rain
  as water on the creatures; Switchboards as sideways rows with lights (0.9.7 and 0.9.8 were never released).
- **0.9.6**, 2026-11-12: creatures redrawn after two rounds of notes (Button as 0.9.4 drew him, Phase a cloth
  ghost, Gargle a small dragon, snow as blue-shaded powder), names under the themes, room around the words in every
  card, and the first full pass over the iPhone Duo (0.9.5 was prepared and never released).
- **0.9.4**, 2026-11-11: a sync bolt that is filled only when iCloud has just confirmed it, and Check iCloud…;
  companions that idle every few seconds and sit on the "+"; Button, Phase and Gargle; the repeat menu and Custom…;
  "starting", weekday lists and the quick add guide; a calmer Flipboard card, drag and Duplicate; the Mac's Settings
  button and a sweep's eighteen items.

- **0.9.3**, 2026-11-11: a companion for every theme with idle routines and the weather shown on the creature; the
  location asked once; a date with no time kept on its day in every zone; Settings as one short screen and pages;
  the share extension; a sweep of every screen and an accessibility pass.

- **0.9.2**, 2026-11-11: companions that keep still, one per theme (four drawn), asleep at night, dressed for rain
  and snow through WeatherKit; widgets that check a task off and keep it ticked until iCloud has it.

- **0.9.1**, 2026-11-10: widgets (Today, Upcoming, Flipboard, Lock Screen); the motion audit and its repairs; two
  pixel companions, Nod and Quill; calendar events, off by default; the sync bolt keeps still.
- **0.9.0 (21)**, 2026-11-10: the Mac draws its own chrome for macOS 27; Switchboards and routine switches (schema
  V6); monthly and yearly repeats in quick add; swipe to delete in Browse; the bolt's coin spin; notes per build.
- **0.9.0 (20)**, 2026-11-08: Shared Tasks as one Group; the editor's title reads quick add; Mac sidebar search; the
  type scale; the bolt's slam; the switch card.
- **0.8.1** and **0.8.0**, 2026-11-07/08: Groups in the Inbox and Today, sorts, Review Inbox, Flipboard intervals,
  tab motion, shared tasks in the lists.
- **0.7.1**, 2026-11-05: the Friends build. Highlights on native text views, reminders from now (schema V5), Extras,
  the Claude connector off by default, Shared Tasks on its own container, tips, Spotlight, the profile menu.
- **0.6.0**, 2026-11-05: the Claude connector (MCP helper), Siri and Shortcuts, the Mac board's inline add,
  holidays and the rare sky whale, iPhone Duo layouts.
- **0.5.0**, 2026-11-04: account and profile (schema V4), the privacy policy, the four-tab iPhone shell with Browse
  behind the magnifying glass, the Mac Upcoming board.
- **0.4.1** and **0.4.0**, 2026-11-02/03: sub-tasks (schema V3) and the task editor, quick-add language, sync log
  and watchdog, the beta-readiness review, haptics and the Undo toast.
- **0.3.x**, 2026-11-01/02: Mac pickers as in-window cards, the Mac Settings page, the sync bolt, row metrics.
- **0.2.0**, 2026-10-31: the design system, Inter, popouts and the quick-add card, the iPhone tab shell, themes and
  motion roles, Settings v2, schema V2.
- **0.1.0**, 2026-10-27/28: the first TestFlight build and the foundations below.

## Foundations (2026-10-27/28, all done)

The original list, in the order it was worked: git baseline and the one-command release script; multi-device dedupe
with stable seeded ids (`Deduplicator`, `SeedIdentity`); the versioned schema and its additive-only rules
(`SchemaVersions.swift`); the store in an App Group container (for widgets, intents and a share extension); sync
resilience (account changes, reset and re-download, daily local backups, the status row); reminder robustness
(reschedule on import, actions, time zones, the 64-notification cap); app tests and GitHub Actions CI; the filter
language; the Flipboard. Item 8 of that list was "Calendar (EventKit), themes, preferences": themes and preferences
shipped in 0.2.0, the calendar overlay is brief 77.

## Decisions log

- 2026-10-26: iCloud private database only; home server stays a design relic (DESIGN.md).
- 2026-10-26: CloudKit.framework linked explicitly (macOS 26 sandbox bug, Apple forums 835400).
- 2026-10-26: `com.apple.developer.icloud-container-development-container-identifiers` must never be
  in the entitlements; App Store Connect rejects uploads carrying it (errors 90045 / 90285).
- 2026-10-28: Filter language skips Todoist's collaboration terms (`assigned`, `added by`, `shared`,
  `workspace`), `subtask`, `/sections` and `deadline:`: HITList is single-user and had no sub-tasks,
  sections or deadlines, so they get explanatory errors instead (sub-tasks arrived in 0.4.1, brief 32,
  but never as rows of their own, so the filter term stays out). `,` stays an AND (one list per view)
  rather than Todoist's "separate lists".
- 2026-10-31 (round 3): "Group" is the user-facing word for Project; the model and `#name`/`project:` syntax
  stay. Inbox = every dated task plus undated tasks with no Group; undated tasks in a Group show only inside
  it (notes). Today and Inbox sort priority-then-due; saved filters keep due-then-priority. Due colours:
  today green, tomorrow orange, later purple, overdue red (`HITColor.due`). Inter ships as six static 18 pt
  cuts because iOS resolves only a variable font's default instance by PostScript name.
- 2026-10-31: schema V2 deployed to CloudKit Production by George after the Development push; build 5 (0.1.0) is the first build that writes the new fields.

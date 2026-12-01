# Round 37 (2026-11-30): what a review of round 36 found, and a Switchboard that folds

Supervisor: Fable (5.1 for the review, 5.2 from the round's start; George's usage had reset and he moved the session
back from Opus). Five read-only Opus 5.5 reviewers, then five Opus 5.5 agents with briefs 178 to 182 beside the
supervisor's own 177. Version 0.9.20. 0.9.18 and 0.9.19 (builds 33 and 34) were both released on 2026-11-23.

## What George asked

2026-11-30: "Welcome back, Fable. My usage limit is fully restored, and I want you to catch up on and review the work
that Opus did on the codebase last week, including Stream Ring integration and other fixes and tweaks. … Please
refresh your knowledge of where the app currently stands, review recent additions or changes, and get back to me with
your suggested next steps. (Sidenote: the only Switchboard you can minimize is the Ungrouped one, which is
annoying.)" Then, of the proposal below: "Start round 37".

## The review

`git diff v0.9.17..HEAD`: 76 commits of one day, 84 files, 12,371 lines added (round 36 and the wake words of
0.9.19). Five reviewers at effort high, one lens each, told what the others covered, asked for the failing input and
CERTAIN / LIKELY / UNSURE, and that a wrong finding costs as much as a missed one. The supervisor read each finding
in the code before counting it. The reports, each with what was verified, are in the notes folder under
`round-37/review/`.

| Lens | What held | What it found |
|---|---|---|
| The relay (`relay/stream-inbox`) | every route's authentication, the webhook's signature, OAuth, Apple's push handling, secrets out of command lines and out of the repository | a poll's id is made from Stream's raw words and time, so a change in the shape of Stream's answer brings a week of captures back as tasks; the words' hash is dropped after an hour, so an outage of Stream's MCP doubles what the webhook brought; an unclaimed capture gets one iPhone wake-up and no other; a capture deleted in Stream still becomes a task; a redeploy loses the minute before it; Stream's reply is stored though never read |
| The ring in the app | claim, parse, save, ack; the wake-up answered once; a failed save and a kill between save and ack | **a Development build launched with no store suffix shares the real app's settings** (the suite is named one line before the suffix is set) and its inbox then disconnects the real app from the relay; a restored device keeps the old one's id; a wake word's switch sends the whole list from a cache; a 60-second timer asks the relay for as long as a device is connected |
| Reminders in quick add, with a corpus of 512 titles at four times of day | 244 readings changed, 10 worse; the Mac's keys; the decided rules | the list narrows by the letters before the caret while a pick replaces the whole phrase; "tonight at 1" to "at 4" is the afternoon; "!at 5pm" lost the task's time; a colon inside a sentence is stripped; "Remind me tomorrow to …" keeps "Remind me to" (old) |
| What fires, and when | tasks from 0.9.17 keep their meaning; no question from the background; identifiers on both platforms | the one-banner rule records no ledger key for the moment it drops, so it rings at the next plan after the due time; a flipped switch can keep a reminder for a day it is not due |
| What the build says against what it does | the public tree holds nothing that identifies a person | 0.9.18's notes went out older than its code (a 30-minute hold that is an hour; "night" keeps the morning, which it no longer does; an iPhone woken "on each capture"); the handbook's sections 5 and 8, the roadmap and both READMEs stop before 0.9.19 |

Also found on the way: George had not pushed the "Release 0.9.19 (34)" commit or the tags `build-33`, `build-34`,
`v0.9.18`, `v0.9.19` (the app's permission check refuses a push from this session; the command is his); the worktree
of round 28's session 140 still holds history from before the rewrite of 2026-11-18, which must never be pushed.

## What was briefed

| Brief | Who | Effort | What |
|---|---|---|---|
| 177 settings-suite-order | the supervisor | | a Development build's settings follow its store, whoever asks first |
| 178 relay-hardening | agent | xhigh: it changes a thing live for a person, and its mistakes are duplicates or lost captures | the relay's seven findings, the upgrade from 0.9.19's database rehearsed, and the way back |
| 179 ring-client | agent | high | a device id of its own, wake words that do not undo each other, no timer at rest |
| 180 reminder-words | agent | high | the parser's five readings, proven by the corpus |
| 181 reminders-that-fire | agent | high | one banner once; no reminder for a switch that is not due |
| 182 switchboard-fold | agent | high | every Switchboard folds to its name and lights |

Decisions the supervisor took in the briefs, George's to reverse: "!at 5pm" with no other time sets the task's time,
as "remind me at 5pm" does and as 0.9.17 did; the minute's look at the relay stays only while a device's wake-ups are
not known to work; a wake word's switch asks the relay first (no new route); a board's fold is the device's, kept
like Ungrouped's, its name still opens its card and the chevron folds it.

## What was built

**177, the settings suite follows the store (the supervisor's own).** `AppGroup.settingsSuffix` takes the launcher's
suffix, the tests' own, or the suffix the store guard gives the build, from the build itself; the launch settles the
store before anything asks for settings, and a Debug launch checks that the suite in use is the one its store has
(`AppGroup.suiteFollowsStore`). From the review of it: one rule for what a suffix is (`SyncStoreGuard.validSuffix`),
read by the store's name, the guard, the suite and the Debug-only baked side store; an unusable suffix is taken out of
the variable at launch. Before, "s_1" kept the guard off while the store's name fell back to HITList.store.

**178, the relay.** `sameCapture` is the one place that says two things are the same capture: the same key (0.9.19's
ids count where they carry a time; every key seen is kept); else the same route and the same folded words within two
seconds, never across two Stream ids; else the other route within three minutes, against captures as their route
brought them. The words' hash lives with the row (30 days). A listing the relay cannot read as before (three or more
unknown, and over half) takes only what was said in the ten minutes before the last poll that read well, and says so
in the status. Deleted in Stream drops a waiting capture by either route. A new reader starts ten minutes before the
last poll that read well; over a database an older relay polled last, an hour back at most. Nothing of Stream's body
is stored. An unclaimed capture wakes the iPhones at 30 s (75 s while a Mac is awake), then about 5 and 20 minutes
later, with one retry a minute after a push Apple did not take; one signing of the provider token is shared.
`setup.sh` copies the link and prints it masked. `test/upgrade.sh` runs 0.9.19's relay from git on state kept on
disk, then the new one on the same state with a clock, then 0.9.19 again.

**179, the ring on a device.** The device's id is a `ThisDeviceOnly` Keychain item beside the key, kept through
Disconnect; a device on 0.9.19 moves the id it has in settings there at the first launch that finds the key; one with
an id in settings and no key never adopts it. `unackedIDs` survive Disconnect and Connect. A Connect that fails
leaves the device as it found it. A wake word's switch asks the relay's settings at the tap. The repeating timer is
gone: while the relay says this device's wake-ups work (`InboxPushState.wakeUpsWork`) a check is made on a launch,
coming forward, the Mac's activation and wake from sleep, the network's return, a new push token, the relay's
wake-up and the background's; while they are not known to work, one sleep of a minute is armed by each check that
ends; a check with no answer from the relay is tried again after 1, 5 and then every 15 minutes, and the 20-second
gap between automatic checks counts only from an answered one.

**180, reminder words.** One function for the list on every platform (`ReminderSuggestions.narrowed(_:for:)`,
`picking`): the caret in a reminder that reads whole shows its own row or none, a tap on it writes the one space
that lights it, Return on the Mac adds the task as typed; directly after the "!", only words that can be nothing but
a reminder count as whole, so a "!" typed in front of the task's own date or time opens every row as in 0.9.19.
"Tonight" with 0:00 to 4:59 is the night to come, "tonight at 12" midnight, a meal keeps the afternoon. "!at <time>"
is the task's time when nothing else gives one. Punctuation before a phrase goes only where the phrase ends the text
or its clause. "Remind me" with a day, and any phrases, before "to" leaves the task; sentence words, plurals and
names before "remind me" keep it as typed.

**181, reminders that ring.** A due request records the ledger keys of the moments it stands in for
(`Request.standsFor`, not in the fingerprint); a late moment within 60 seconds of a due-time key already in the
ledger is gone (which keeps the first plan over a 0.9.19 ledger quiet); "the same moment" is under a minute either
way and is judged from the task, not from this pass's candidates. A flip settles the reminder once, of the date the
switch ends with (`TaskActions.settleReminder`), by the board's day for a switch that resets with its board.

**182, the fold.** `SwitchboardFolds` keeps the folded boards' ids in `AppGroup.defaults`
(`flipboard.foldedSwitchboards`), forgotten only at this device's delete. Ungrouped's chevron after the name; the
whole header folds except the name and the lights (an invisible button behind it); a light, Add Switch… or a save
onto the board opens it, a drop leaves it folded, a card open on the board keeps it shown open.

## Reviewed, and reviewed again

Every brief went to a reviewer told to break it, and each mended branch went back to the same reviewer. The records
are in the notes folder (`round-37/<brief>/REVIEW-1.md`, `round-37/REVIEWS-2.md`, `177/review.md`).

| Brief | First review | Second | The worst |
|---|---|---|---|
| 177 | no friend's build changes; 5 findings | no friend's build changes; 3 small | a suffix with an odd character sent a Debug build to the real store's file (old) |
| 178 | not as it is: 5, four proved by failing checks | 2; a third round | a key of the words alone dropped every repeat for 30 days once Stream renamed its time field; a redeploy during an outage doubled captures |
| 179 | not as it is: 4 | merge; 2 small, a third round | Disconnect and Connect gave a new id and forgot an unsent ack: a second task after the hour |
| 180 | not as it is: 5, with a corpus of its own (7 worse) | 1 line; a third round | a "!" typed in front of date words closed the list and Return added a task with no date |
| 181 | merge after 1 | merge after a test | a snoozed moment rang again when Settings' default changed after the banner |
| 182 | merge after 3 | merge after 2 one-line fixes; a third round | folds erased by an emptied store; a 19 pt target beside a control that opens a full-screen card |

Decisions the supervisor took on the way, George's to reverse: "tonight at 12" is midnight; a tap on a whole
reminder's own row lights it; "Sam, remind me friday" is "Sam", due Friday; the relay's margin is ten minutes (a
capture twice is an eyesore, a capture lost is a loss) and its reach over an older relay's database an hour; two
banners under a minute apart are one; the device id lives in the Keychain and survives Disconnect; a failed check is
tried again at 1, 5 and 15 minutes; board names stay 12 pt further in than "Ungrouped" (each header sits on its own
tiles' edge); a long board name wraps where it did.

## Proof

On the final tree (`9ee75207`, then documents only):

- **Suites**: core 1,164, Mac 2,546, iPhone 2,505 (an iPhone 17 simulator of the supervisor's own), no failures.
  Round 36 ended at 1,156, 2,490 and 2,450.
- **The relay**, run by the supervisor on the merged tree: `test.sh` 252 checks (it was 185), `test/setup-dry.sh` 20,
  `test/upgrade.sh` 66 (0.9.19's relay from git on state kept on disk, the new relay on the same state with a clock,
  then 0.9.19 again). Nothing deployed.
- **The parser's corpus**: the first review's 512 titles, the agent's 113, the second reviewer's 322 and its 165
  probes, at five times on two days in both modes: 22,240 readings against 0.9.19, none worse.
- **Brief 177 where it cannot hurt**: on a simulator of the supervisor's own, 0.9.19's code launched with no store
  suffix wrote `group.com.trammells.hitlist.plist` (the real app's suite: a Stream device id among its keys); the
  mended tree wrote only `…Development.plist` (the notes folder, `round-37/177/suite-before.txt`, `suite-after.txt`).
- **UI classes on the agents' own simulators, after their last rounds**: `FlipboardPhoneUITests` and
  `SwitchboardUITests` 17 of 17; `ReminderListUITests` 7 passed, 1 skipped (iPad); `StreamRingUITests` 4 of 4.
- **Pictures**: the fold on an iPhone 16 simulator and the Mac, open, one folded, all folded, a long name, twelve
  lights, each beside 0.9.19 (`round-37/182/`); the "!" list with the caret in a reminder (`round-37/180/`).
- **No model, schema, entitlement or project setting changed since 0.9.19** (`git diff v0.9.19..HEAD --
  HITList/Models project.yml '*.entitlements' HITList/Info.plist dev/cloudkit`: the store name's suffix rule only):
  nothing to deploy, nothing to migrate.

- **The UI suite on the merged tree, two lanes** (one `build-for-testing`, two `test-without-building` on two
  iPhone 17 simulators of the supervisor's own): 213 tests, 135 passed, 78 on demand or for the Duo, none failed. A
  first run was lost to the Mac's lid (closed on battery from about 06:30 with both lanes under way: six tests that
  were running across the sleep "failed" after 630 to 7,800 seconds); it was stopped and run again whole that evening.
- **A Release build of each platform** from the final tree: both succeed.
- **The fold on the Mac**, in the supervisor's own Debug app on a side store: the chevron and the empty part of the
  header fold a board; a light tapped on the folded board opens it with its row scrolled to that switch; reopened by
  its header it starts at the first switch. At rest with both boards folded: 0.0% CPU in 38 of 40 one-second
  samples, the two others a companion's move.
- **The screens**: `ScreenTourUITests` on an iPhone 16 simulator (14 screens) and Inbox, Today, Upcoming, the
  Flipboard and Settings on the Mac, looked at as sheets (`round-37/handover/`).
- **On George's iPhone 16** (he offered it): `ReminderListUITests`, 7 passed, 1 skipped (the iPad's), none failed.
  The Switchboards' tests were left to the simulator (a step on the Flipboard waits a minute on the phone).

## Left open

- **Unproven until George's relay runs the new code**: Cloudflare's own restart on a code update and its alarms,
  the added column and index on his live database, Stream's real listing changing shape (the shapes tested are
  invented), Apple's real 429s and iOS dropping a push.
- **During an outage of Stream's MCP longer than an hour at the moment of a redeploy**, a capture the webhook missed
  and said more than an hour earlier is kept as seen and never a task (the cost chosen over handing captures out
  twice): redeploy when Settings → Stream Ring shows a recent Last poll.
- A webhook that arrives in the seconds the relay restarts is lost on that route; the poll brings it within a minute.
- With neither an id nor a time from Stream the same words are one interaction for 30 days (as 0.9.19; Stream sends
  a time today).
- `wakeUpsWork` goes stale at the relay while a device makes no claim (Apple refuses a token): the Mac learns at its
  hourly settle, an iPhone at its next push, refresh or coming forward; the relay still wakes the other device.
- Changing Settings → Default reminder within the hour after a banner can announce that task as overdue again (the
  same guard as 0.9.17; not this round's).
- A clock reminder on a repeating task still reminds once; a late capture's reminder goes off only on the device
  that took it (both from round 36).
- The caret directly after the "!" of a reminder that is also a date or time ("!In 15 minutes", "!4:00 PM") behaves
  as in 0.9.19: every row, the pick replaces the "!" alone.
- "Remind me tomorrow morning to …", "Remind me every day to …" and plurals or names before "remind me" with no
  comma read as in 0.9.19.
- `hitlist-mcp --store <name>` reads its "access off" switch from the group's own suite while a side store's app
  writes its own: only the helper's message when the app is not running, on side stores since round 11.
- The Development store's own settings from before 0.9.20 stay behind in the shared suite: a plain Run from Xcode
  starts with fresh settings (its tasks are untouched).
- Board names sit 12 pt further in than "Ungrouped", at both edges; no Fold item in a board's menu; a switch saved
  onto a folded board from a card opens it. George's to change.
- The fold's invisible buttons out of the Mac's keyboard focus, its tooltip and Reduce Motion have no test.
- George's side stores from this round's agents (`HITList-r179`, `-r180`, `-r182` and their `uitest-` kin) are in
  the app group, and a Keychain item for `HITList-r179.store` (a key to a pretend relay on this Mac): his to delete.

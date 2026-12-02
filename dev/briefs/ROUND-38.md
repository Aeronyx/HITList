# Round 38 (2026-12-01 to 02): George's notes on 0.9.20, and his whole Todoist account

Supervisor: Fable 5.2. Five Opus 5.5 agents with briefs 183 to 187, each in a worktree of its own, and six Opus 5.5
reviewers (one per brief, two for 187), every reviewer resumed for a second and a third reading of its builder's
fixes. Version 0.9.21. 0.9.20 (build 35) was released on 2026-11-30 and its relay redeployed.

## What George asked

2026-12-01, with a screenshot of Today's long-press menu (Reschedule open: Today, Tomorrow, Next Week, Remove Date):

- "Swiping far enough left on a task should move it without an extra button press, and same thing for far enough
  right to delete (except a confirmation prompt/box should pop up to confirm deletions)."
- "The Upcoming page should not have two hamburger menus next to each other, I also made a rule that the top right
  button box on iOS should be a consistent width. Put List vs Week mode as an option inside the Filters menu and
  standardize that widget's width on all pages."
- 'I said "tomorrow at four" to my Stream ring and it got the "Tomorrow" part but it didn't give the task a time, it
  just wrote "at four".'
- "For Todoist, the iOS app auto-updates as expected, but the Mac app has a notification/dropdown to update it with an
  orange dot on the Settings menu indicating when it's ready to be updated, which is a good system. … Perhaps even
  make the small orange dot clickable as an "Update and Restart" option."
- "Put Settings below the Quick Add guide on iOS."
- "instead of "Remove Date" it should simply have a calendar option/popout where you can select a new date."
- "Please implement this feedback, and then I want to import my Todoist tasks over into HITList before we release 1.0
  later this week so I can really start using the app to ensure it's ready for release. Try to capture as much as my
  Todoist as possible while also piping it correctly into HITList."
- Of the `HLRollout` record and round 28's old worktree: "Either briefly explain what those are or continue with them
  if they're obviously practical." And: "Work freely on 0.9.21, the version I will hopefully begin using myself for
  real."

## What was briefed, and how each went

| Brief | Effort | What | Readings | What the reviews changed |
|---|---|---|---|---|
| 183 row-swipes-and-calendar | high | a swipe carried through acts; the row's menu ends Reschedule with a calendar | 2 | the builder told a carried-through swipe from a tap by watching touches; the reviewer dragged the red button itself across the row and deleted with no question. Ruling: **a swipe's Delete always asks**, the watcher gone. Its two UI tests went from 25 minutes to three and a half |
| 184 one-pill-everywhere | high | one pill of one size on every screen; Upcoming's layout in its menu; Settings last in Browse | 3 | the first build drew a capsule of its own; the reviewer measured thinner, bluer glyphs and lost taps, and asked whether the system's group had really been tried. It had not: **the system's own group, each glyph's alignment widened**, first as drawn images, then as the symbols themselves (Bold Text, the iPad's scale and the Large Content Viewer came back with them) |
| 185 times-said-in-words | high | "tomorrow at four" | 3, and a last refinement | George's own sentence still failed in the other order ("Tomorrow at four call the dentist"); "move my four o'clock to tomorrow" lost its words; counts, ages, scores and oven temperatures became times, then two of the supervisor's own guards swallowed "tomorrow at four drinks with Sam". Added on the way: counts said in words ("every two weeks") |
| 186 mac-update-dot | high | an orange dot on Settings when an update is ready | 3 | a failed check forgot what it knew; Apple's lookup would have answered with the iPhone's listing; a restart could lose typing in a Flipboard card; the words claimed what the system does "by itself"; an answer of "nothing" was retried every hour |
| 187 todoist-whole-account | xhigh: his real task system, his real store, iCloud on | the account read through the person's API token | 2 reviewers × 3 | data: a second connection stranded the first import's Undo; Undo deleted his own checklist lines; a test reached the real app's reminders and backup; the record of ids trusted absence. API (documentation only): a repeat took its time from one moved occurrence; a just-made change could be missing (one more read); `order_key`; then a bare hour 12 hours off, cascades, the warning's thresholds |

## What was built

**183.** One swipe modifier for every task row. A swipe carried through on the leading side moves the task to
tomorrow (the system did this at about three quarters of the row in 0.9.20 already; half a row only shows the
button, and no API shortens that). `PopoutController.requestSwipeDelete` always asks, on every platform; the menu's
and a card's Delete follow Settings → General → Confirm before deleting, whose default is off. The row's menu is one
menu everywhere (`RescheduleMenu`): Priority, Reschedule (Today, Tomorrow, Next Week, Pick Date…), Add to Calendar,
Delete; Pick Date… opens `PickDatePopover` on the row; Upcoming's own menu and popovers are gone. The rows no longer
call the reminder scheduler: every save replans. `RowSwipeUITests` (the probe of what a swipe does is on demand:
`TEST_RUNNER_HITLIST_SWIPE_PROBE=1`).

**184.** `PillGlyph` hands the system each control's own symbol with its alignment rectangle widened to the widest
glyph's (31 pt), so the system's toolbar group sizes every control at 45 pt and still draws, tints, presses and
enlarges the symbol itself. Upcoming's layout is the first choice in its view options on every platform (headed
"Layout", with "Days shown" headed too on the iPhone). `BrowseView.lastRows` is Completed, Quick add guide,
Settings. `ScreenPillUITests` walks twelve screens and measures frames and ink against 0.9.20's numbers (and under
Bold Text with `TEST_RUNNER_HITLIST_BOLD_TEXT=1`); `MacScreenPillTests` holds the Mac's 95 pt item.

**185.** `QuickAddParser+SpokenTimes.swift`: before the words are read, a time said in words is swapped for the
digits that say the same, and the words as typed are kept for the highlight and the title, so everything earlier
rounds settled about an open hour holds without being written twice. Its header states the whole rule; the lists in
it each have a test naming every member. Counts in words read where a unit follows, in three places. Fifteen
corpora, old core beside new (`round-38/185/corpus/` in the notes folder): no typed line moved; 599 lines moved, each
holding a time or a count said in words.

**186.** `Services/Update/` (`AppUpdate`, `AppUpdateRules`, `AppUpdateFetch`, `BundleWatch`, `OpenInlineCards`) and
`Views/Update/`. Three states: nothing; released (a newer version is out: the project's file
`docs/version.json` for a TestFlight build, Apple's lookup with `entity=macSoftware` for an App Store build, at most
one answered check a day, never from a Debug or suffixed build); ready (a newer build is on disk: Update and
Restart, through `SyncRecovery.relaunch`, refused over an open card). What macOS 26 does was read from this Mac's
log and `appstoreagent`'s own strings: **it never installs under a running app** (it waits, or quits an app that is
not in front and relaunches it; an update the person asks for shows "Close This App to Update"), so "ready" will be
rare and "released" is what a person meets. `scripts/release.sh` writes the file after a real upload.

**187.** Core: `TodoistAccount` (a lenient reader of the sync answer), `TodoistDue`, `TodoistAccountMapping`,
`TodoistFilterTranslation`, `TodoistColors`, `TodoistPreviewWords`. App: `TodoistAPIClient` (a full read, one
incremental read to catch up, the archived listing; the token in memory only), `TodoistImportLedger` (Todoist id to
HITList id, per store, not synced), `TodoistImportBackup` (a copy named "HITList before Todoist import" with its
time, never rotated), receipts as a list (Undo one run at a time), the token's card and the preview's new rows. A
table of 240 repeat words from Todoist's help pages pins each one's next two dates and what the card would say.

**The supervisor's own.** `ModelContainerFactory.ownsDeviceState`: a process that hosts tests owns none of the
device's reminders, badge or backups (the defaults of `LocalBackup`, `NotificationScheduler`, `AccountSwitch`,
`DayAnchoring`, `SyncAudit`, `SyncEngineHost`). `docs/privacy.md` names the two new requests.
`LocalBackup.setAside` carries the pre-import copies with their account. Round 28's worktree, branch and session
were removed (its nine files had been on master since that round; the old history is in the backup bundle).

## Decisions the supervisor took, George's to reverse

- **Which side a swipe is on stayed** (left deletes, right moves to tomorrow): his sentence names them the other way
  round from the app and from his own words in briefs 60 and 73.
- **A swipe's Delete always asks**, a tap on the revealed button too, whatever Confirm before deleting says.
- **The system's swipe and its distance are kept**: a swipe of our own (to act at half a row) would be its own brief
  with two reviewers.
- **The dot's words say only what is known**: "is out … a new build can take a day to appear there", never what the
  system will do by itself. The lookup names no country. No dot on the toolbar's gear. No setting for the check.
- **Todoist**: the token way is first; one device imports; completed tasks and archived projects stay in Todoist;
  team projects come in as Groups after his own; "every weekend" is refused until an account shows what Todoist
  means; a task deleted here is not brought again; Undo removes an import's tasks even when completed or changed
  since, and keeps one holding a checklist line he added.
- **Spoken times**: a wrong time is worse than a missed one; after a leading day anything may follow the hour
  ("tomorrow at four drinks with Sam"), which lets "tomorrow at two locations check stock" through; a capital on the
  next word does not block; cooking temperatures are only hours two to five with minutes 25 or 50.

## Proof on the merged tree

On the final tree (7172584c): core 1,323, Mac 2,691, iPhone 2,575 tests, 0 failures. The whole UI suite in two
lanes on the tree one commit earlier: 230 tests, 150 passed, 79 on demand or for the Duo, **one failed and was a
real regression**: `FirstRunUITests` no longer found the tip on the magnifying glass (brief 184's label for it was a
`Label`, which a bar button's popover tip does not hang on; neither the builder nor its reviewer had run that
class). Mended on 184's branch (a bare image drawn at the alignment width), merged, and the eight classes that touch
the pill, Browse, the rows, Upcoming and the first run passed again on the final tree (25 tests). A Release build of
each platform; the screen tour on an iPhone 16 simulator (14 screens) and the Mac's dot and its card from the merged
Debug build. Not run: anything on George's iPhone (he was going to sleep and chose to leave it); a real Todoist
account (none may be read from a session); iOS 18.

## Left open

- The import has never read a real account: his preview is the first. The API reviewer's list of what only that read
  can settle is in the round's hand-over message and in `round-38/187/REPORT-3.md` and `REPORT-4.md`.
- Whether macOS quits and relaunches the app for an automatic update while it is open but not in front: the app
  writes a line to its log (category storage) when a newer build is first seen on disk; read his Mac's log after
  0.9.21 arrives. Whether `/Applications` can be watched from the sandbox: the launch's own log line says.
- `SyncEngineMoveFinish` can relaunch over an open Flipboard card on the Mac (186's one-line diff is in the notes
  folder; a change to how a move finishes has its own review rule).
- Speech still not read: ordinals ("December twentieth"), "p one", "two weeks from now" in words, bare "four o'clock"
  opening a sentence.
- No dot on the toolbar's gear when the sidebar is hidden. A swipe that acts at half a row.
- `CalendarEventsUITests.testAddToCalendarFromATasksMenu` failed for one builder on its own simulator and passed in
  the merged run; the long Flipboard tests still take minutes each.

## Lessons

In `dev/SUPERVISOR.md`, section 4, "Lessons from round 38".

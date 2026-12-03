# Round 39 (2026-12-02 to 03): George's notes on 0.9.21, and what thirteen reviews of it found

Supervisor: Fable 5.2. Fifteen Opus 5.5 builders with briefs 188 to 201, 208, 209 and 211 (190 was withdrawn),
each in a worktree of its own; one reviewer per brief (two for 188 and for 201), every reviewer resumed for a
second, third or fourth reading of its builder's fixes; and thirteen read-only reviewers of the released build, one
lens each. Version 0.9.22. 0.9.21 (build 36) was released on 2026-12-02, and George imported his Todoist account
into it on his Mac that morning.

## What George asked

2026-12-02, after releasing 0.9.21 and importing ("quite successful … I am quite happy with the import and am ready
to officially start using HITList for myself"):

- "I would also like to import all of my completed tasks for bookkeeping's sake. Is this possible?"
- "Siri should allow saying Task or Tars like the Stream ring in order to add tasks straight to HITList."
- "Please iterate on Quill to make him cuter and more unique … I like Phase (although he could perhaps use a bit
  more detail), and although I love the vibe of Hush, something about his colorway and sprites feels a bit
  unfinished."
- "The Mac app lags for a moment on close/when I press the red X."
- "Timed tasks should have slight list priority over untimed tasks, e.g. a recurring task at 1pm today with p3
  should appear above other untimed tasks on the same day/on the Today page. Same goes for tasks within other
  priority groups."
- "I've updated my iPhone to 27.2.1 and connected it via wire; please test accordingly. Please work freely and
  prepare 0.9.22, the build I will start using before 1.0 release later this week."

During the round:

- Of the first Quill sheet (a rounder Quill, a hoglet, a moth; the supervisor had picked the hoglet): "Do not
  heavily modify the creatures! I asked for new iterations, not complete redesigns. Phase and Hush's slight
  redesigns are going well, but Quill is a completely different creature that I do not like or want." Of three
  small iterations of 0.9.21's Quill: "I don't really like any of the new options for Quill. Revert them all
  please, we'll save his spritework for a separate one."
- "Tars and HITList are both acceptable ways to reference the app via Siri. Tars can be like an easter egg, with
  HITList being the primary name. You can remove Task if it conflicts with iOS."
- With half an hour of the week's allowance left: "Try to get as much work done in the next half hour as possible",
  then "Keep building freely … Approach 100% if necessary." That time went to thirteen one-lens reviews of 0.9.21
  as released and to briefs 195 to 201 from what they found.
- To seven questions those reviews raised: the name "HITList: Human-in-the-List" is differentiated enough; "Yes,
  please do Todoist's way of putting the repeating task on the next future date"; "I'll wait on telling my friends
  to move until we're ready"; "Yes, shipping only for the latest/later OSs is okay"; "I'm not planning to post on
  the App Store yet, if ever; this will remain an app for friends for now"; "Shared Tasks should work, but aren't
  essential. I'm sure we'll find some bugs in using them after release, and that's okay"; "Location indeed should be
  asked after the first task or at least after a moment."

The night before the release (2026-12-03, about 01:20, the Mac on power and his iPhone connected and unlocked):
"Work freely, finish your testing, and then provide a summary of all your recent work by morning along with the
commands to release 0.9.22 and hopefully migrate my completed tasks", with two notes:

- "The named text is horizontally off-level for the 'Today/Tomorrow/Next Week' etc. buttons when editing a task"
  (a screenshot of the date card's five tiles).
- "Ensure there aren't a bunch of easily visible dev features or globs of text/debug outputs in Settings (you can
  leave them in for Dev Mode activated by the 7 taps)."

## What was briefed, and how each went

| Brief | What | Readings | Notes |
|---|---|---|---|
| 188 | Completed tasks from Todoist | two reviewers, four each | the API side first read against Todoist's documentation; the data side found four faults on George's own path, then two more |
| 189 | Siri: HITList and a second name | 2 | "Task" removed on George's word; a rule that ate first words ("Task force agenda") narrowed |
| 190 | Quill | withdrawn | twice refused by George; nothing of it is in the build |
| 191 | Phase's third fold | 2 | counted pixels, carried by script |
| 192 | Hush finished | 2 | toes and the rain brim put back to 0.9.21's on the first review |
| 193 | The Mac's close, and a store ten times the size | 2 | the cause found by sampling; the reviewer measured again its own way |
| 194 | Timed before untimed | 2 | the supervisor's first ruling was wrong for the filters' lists; days counted between local dates came out of the review |
| 195 | What else speech says | 3 | each mend's round found wrong dates of a new kind; the supervisor's own rule was too blunt once |
| 196 | Rows a day later | 2 | a shared text cap that shrank other cards |
| 197 | The update dot's truths | 1 + two word mends | by the reviewer who found them |
| 198 | Who owns the device's state; the backups' races | 2 + three small things | the sweep taken off the main thread |
| 199 | Shared Tasks before two strangers use it | 2 | George's bar: lose, leak, loop or harm to one's own tasks blocks; the rest is a later list |
| 200 | Small hardening | 2 | the unlock before Siri reads was built and taken out again, for George's word |
| 201 | The move to the new sync, mended | two reviewers, three each | the project's rule for any change to how a store moves |
| 208 | An overdue repeat's next future date | 2 | 60,000 cases beside 0.9.21's core in 28 zones |
| 209 | Location after the first task; a new device | 2 | two behaviours did not reach the app's own sync on the first reading |
| 211 | Show completed stays small | 1 (with 193's second) | written the evening 193 measured what an import of thousands does to it |

## What was built

Each piece's own merge commit says what it built and how it was read; `CHANGELOG.md`'s `## 0.9.22` says it for a
person. Here only what a later round needs to find things.

**188.** Core: the completed listing's reader (windows of the API's `tasks/completed/by_completion_date`, their
halving, the budget, workspaces), `TodoistImportLedger` (the record of what an import brought and matched, with the
mark that it writes every title match down; a record 0.9.21 began has no mark, and for it an open task older than
its latest run that it does not name stays in Todoist), the completed-only plan. App: the switch and its lines in
the preview, Undo's working row, the deleted Groups' and labels' road to the Inbox. `FINDINGS.md` in the notes
folder lists what Todoist's documentation leaves unsaid (U1 to U19).

**189.** `HITListShortcuts` (phrases, the bare name), `INAlternativeAppNames` in `project.yml`,
`SpokenTask.text(fromSiri:)` and `capitalized`, `SiriPhraseUITests` (on demand; not run on George's phone).

**191, 192.** `Characters/Phase.swift`, `Characters/Hush.swift`, the ink `f` (frost) at the end of `CompanionInk`,
`CompanionPhaseTests`, `CompanionKeptTests`. Each last commit names the one checkout that restores 0.9.21's drawing.

**193, 211.** `MacWindowKeeper` (transparent at once, no clicks, child windows, ordered out a turn later),
`CompletedPaging.swift`, `ShowCompletedWindow` (the number 100 in one place), the foot row, the seed
`-seedGrownStore OPEN,COMPLETED` and the probe's plans `store` and `close` (Debug and probe builds; `store` refuses
any store the seed did not make).

**194.** `TaskOrdering.OrderKey` as plain numbers, `UpcomingDays.DayNumber`, days counted between local dates in
core and in Upcoming, Week, the window and the Duo's Next days.

**195.** `QuickAddParser+SpokenDays.swift`, `+SpokenTitle.swift`, rules 4d and 4e in `+SpokenTimes.swift`, the gate
in `QuickAddParser.swift` (`namesADay`): a refused spoken day stops a bare time and a bare repeat. The reviewer's
corpus, pairs and mutants are in the notes folder (`round-39/195/review/`).

**196.** `PickerPresenter.pickerPopover` (the editor's placement for a row's calendar), `RowCalendarOpener`,
`TaskRescheduling.movesDate`, `PickerKind.sizeCap(room:)`.

**197.** `OpenInlineCards.countsAsOpenCard(while:)` and `wouldLoseOnRestart`, `appUpdate.lastSource`.

**198.** `ModelContainerFactory.ownsDeviceState(isMainStore:environment:)`, the daily backup staged in tmp and
placed, `accountChanges`, `removeLeftStaging`, rotation by date with names ahead going first, the sync log's
"Daily backup written" line.

**199.** The shared store's unsent list (versions, refusals, the account's copy kept aside), `refreshStep`,
`asksBeforeJoining`, the picture caps, `.specifiedRecipientsOnly`.

**200.** `ClaudeTools.taskTextIsData`, the clamps, `RefusesRedirects` (now the Todoist client's too), the connect
page check, the pasteboard's markings. The unlock policies are kept as a patch in the notes folder.

**201.** The move without a merge, the re-ask (`isStale`, `isAsking`), the Mac's activation, `LocalCacheReset`
(`blocker`, `wholeKey`), the remembered account and the take-back, `KeptCopyNotWritten`, `failedThisLaunch`,
`unmerged`. `dev/SYNC-ENGINE.md` sections 11 and 14 say the rules.

**208.** `RecurrenceRule.rolledOver(from:hasTime:now:calendar:)` and its leap.

**209.** `LaunchLocationQuestion` (`.waitForTask`, the quiet moment), `NotificationScheduler.saveReason` and the
restored device's ask, `EmptyListWords.swift`, `FirstImportWait`.

**The supervisor's own.** The minimum systems at iOS 26 and macOS 26; `release.sh` writes the Mac's update file only
when the Mac's build was uploaded and stops when the iPhone app carries no Siri phrase data; a save's identifiers
read as a set too; Siri's Complete passes its own moment on; the editor says why a move into Shared Tasks was
refused; the sync documents brought up to the released code and then to brief 201. For the night's two notes:
`DatePresetTile.symbolHeight` (one height for every tile's symbol); `Troubleshooting.hideOnce` at launch, and
the Mac's Built row, Store size and Show store in Finder behind `Troubleshooting.isShown`;
`SettingsTidyUITests.testPicturesOfEveryPageAsAFriend`; `scripts/window-drive.sh scroll`.

## Decisions the supervisor took, George's to reverse

- **Show completed shows a list's 100 most recently completed tasks**, where they were, with a row to Completed
  (the builder proposed seven days in a section of their own).
- **Siri does not ask for an unlock** before reading or completing tasks on a locked iPhone (asked once, not
  answered; the patch waits).
- **"Tars" is not in What's New.**
- **Connecting again for completed tasks writes completed tasks only**; a deleted Group's tasks come to the Inbox;
  an open task already in Todoist when 0.9.21 last imported, and not named by its record, stays there.
- **A refused spoken date leaves the sentence's time and repeat as words too**, where the sentence names no other
  day; the mark form after opening minutes is gone.
- **A green switch cannot be moved from its row either**; ⌘← and ⌘→ leave a switch.
- **A no on a restored phone switches Reminders off**; a restored phone is not asked for location again.
- **Copy for Claude reaches the person's other devices** in both directions.
- **The wait at the engine's start for a changed Apple Account was left out** (both reviewers); the runbook asks
  friends not to change accounts that week.
- **195 went in after a third reading that asked for one more line**, which the reviewer had written and proved.
- **Settings without the seven taps**: the Mac's build date, the store's size and Show store in Finder went behind
  them, and a device that was already showing the troubleshooting rows (his Mac, from round 34) is hidden once.
  Copy diagnostics, Send sync log…, Check iCloud… and Reminders' "If reminders don't arrive" stay everyone's.

## Proof on the merged tree

All on the final tree, the night of 2026-12-03, the Mac on power and no agent building.

- **`scripts/test.sh core macos ios`**: core 1,490 tests (4 skipped), Mac 2,982 (5 skipped), iPhone simulator
  2,848 (3 skipped); no failures.
- **The whole UI suite in two lanes** (one `build-for-testing`, two `test-without-building` on two iPhone 17
  simulators of the supervisor's own): 262 tests, 179 passed, 83 on demand or for the Duo, none failed, no restart
  (83 and 92 minutes). Each test was allowed twenty minutes: an earlier run that night with five had "failed"
  `testFlipboardSwitchesStayOnTheBoardUnlessTheyOptIn`, which takes fifteen in every round.
- **On George's iPhone 16, iOS 27.2.1** (his word, twice; a Debug build from a clean folder, every launch a side
  store, iCloud off): `TimedBeforeUntimedUITests`, `ShowCompletedUITests` (a store of 60,600), `EmptyStatesUITests`,
  `RowSwipeUITests`, the editor's date row, the friend's Settings pictures, and the quick add, reminder list,
  repeat, pill, Upcoming, Browse and Shared Tasks classes: 56 tests, 54 passed, 2 on demand, **1 failed**:
  `EditorReminderPhraseUITests.testThePhraseAtTheEndShowsAndSavesBeforeConfirm` (its sibling with a space after
  the phrase failed on the rerun). On the phone XCUITest types " !30mb" in half a second and the title holds
  "0mb": the "!3" is gone. Typed a key a second by a copy of the test, every key lands and the pill reads "30 min
  before". **0.9.21, built from its tag and run on the phone the same night, fails the same two tests the same
  way**, and the simulators pass them. Left open below. Not run on the phone, on purpose: Siri's phrases, the sweep,
  the location question, the first run, the calendar's, the Duo's, the companions', widgets, the share sheet, the
  Flipboard's own classes.
- **An archive and an export of each platform** from a derived-data folder of their own, as `release.sh` makes
  them, nothing uploaded and no build number bumped: both succeed; the entitlements say Production and production
  push, the Mac's is sandboxed, both ask for iOS 26.0 and macOS 26.0, and the iPhone app carries Siri's phrase data
  (`Metadata.appintents/nlu`). The same night an incremental Release build after the night's Swift edits came out
  without it, as brief 189's review had found: the release is made from a clean folder (the supervisor removed
  this checkout's folder under Xcode's derived data after the last run; `release.sh` stops if it meets a stale one).
- **The screens**: `ScreenTourUITests` on an iPhone 16 simulator (14 pictures), the Mac's Inbox, Today, Upcoming,
  Flipboard, Completed and a Group in the supervisor's Debug app, and every page of Settings as a friend's device
  shows it on both (the notes folder, `round-39/handover/`).
- **The update**: no model and no CloudKit record changed since v0.9.21 (`git diff v0.9.21..HEAD --
  HITList/Models dev/cloudkit`): nothing to migrate, no schema to deploy.
- **The night's two notes**, looked at running: the date card's five names begin on one pixel row on the Mac at
  2x and on his iPhone at 3x; the Mac's About and Data with and without the troubleshooting rows.

Not proven: Siri by voice (his: "Hey Siri, add to HITList", "Hey Siri, add to Tars", "Hey Siri, Tars"); completed
tasks read from a real Todoist account; a phone restored from another device; the move on real iCloud (the
rehearsal, below).

## Left open

- **The friends' move**: the code is in 0.9.22; the rehearsal on iCloud's Development side with a second device is
  owed before George makes the `HLRollout` record, and so are the seven conditions in the notes folder
  (`round-39/201/REVIEW-LOSE-3.md`). The emergency way back for everyone has no build (201's report sketches one).
- **The sync engine is told "everything" by every save that inserts rows** (188's measurement): 4,400 imported tasks
  cost about 88 whole compares; every task added by hand costs one. Take inserted keys at `willSave`, as deletions
  are taken: a brief with two reviewers.
- **Days counted between start-of-day instants** in a dozen places that do not order tasks (the date chip, an
  "every other" week's phase, headings, the widget), wrong only on a day that starts at 01:00 (Santiago, Havana,
  Beirut, Cairo, the Azores): 194's second review lists each line.
- **0.9.21's own wrong readings** the speech review confirmed: "every third day" is monthly on the 3rd; "a week
  from Friday" is this Friday; "21 days from today" is today.
- **On the mirror**, Groups, labels and filters that share an id and a stamp are merged by fetch order (a failing
  test is in the notes folder): two reviewers.
- **The Mac**: ⌘Q with a card open loses typing that was not committed (0.9.21 too); the menus are dead after the red
  button; the Inbox's list re-measures every row when its query is rebuilt (two to three seconds at the foot);
  the foot row's VoiceOver press was not verified.
- **A daily backup begun in the seconds after an account change**; Import JSON while a device is still receiving;
  backups' names: the "safety net" brief, which needs one signal, "this store has settled".
- **Shared Tasks' later list** (ten items, 199's first review), the copy sweep, the system surfaces, the iPad's three
  mends, work at rest: briefs 202 to 207 and 210, not written.
- **Quill**: the next round on him starts with a question to George, not a drawing.
- A restored phone is never asked for location again; Snooze on a timed switch's reminder still moves it; the
  Deduplicator's save can pass for a person's on a restored phone on the earlier sync.
- **The editor's title loses keys typed at a machine's speed on a real iPhone** (0.9.21 too): " !30mb" in half a
  second leaves "0mb". Likely `HighlightTextField.apply`, which sets the view's text from the owner whenever the
  two differ: an update that still carries the title from before the "!" (the reminder list opening is one) can
  land after "!3" is in the view and write the older text over it. A mend would never write a text the field
  itself reported earlier over a newer one; every keystroke passes through it, so a brief with a reviewer.
- **UI test stores are never swept** from a device's app group (56 on his phone from this night alone, small).

## Lessons

- **"Iterate" on a creature means the same creature in the same poses.** The supervisor read "the others are also
  up for debate" as leave to replace one, and was corrected twice in one afternoon.
- **A reviewer of the released build, with one lens and no brief to defend, finds what rounds of building did
  not**: the move's merge on the mirror, a pause that could be outrun, Show completed after an import, the name
  clash on the App Store. An expiring allowance was well spent on thirteen of them.
- **The same reviewer reads every fix, and a fix can break what the first build got right.** Twice this round
  (195, 201) the second reading found faults the mends had made; plan for three readings where a wrong answer
  costs a person data or a date.
- **A ruling can be wrong.** Two of the supervisor's were (194's order for the filters' lists; 195's "nothing else
  in the line is read"): the reviewer or the builder's own report showed it, and the ruling was changed in writing.
- **Agents of one session share one scratchpad.** Two reviewers' scripts overwrote each other's. Every brief names
  a folder of its own inside it.
- **Run the Mac's unit tests without a store suffix.** Under XCTest the app takes an in-memory container before any
  store is opened, and three tests assert an unsuffixed host; a suffix only makes false failures.
- **A `cd` into a worktree moves the supervisor's session there.** Use `git -C`.
- **The Mac's load decides how long everything takes.** A dozen agents building at once held it near a thousand for
  five hours; interface tests failed from load alone and each run took an hour. Fewer at once would have finished
  sooner. And the Mac went to battery twice: stop at 25% and say so once.
- **Merge reviewed pieces as they are ready**, with the standard suites after each few: cross-branch faults (a
  test that assumed the host's store, a project file) showed early and were small.

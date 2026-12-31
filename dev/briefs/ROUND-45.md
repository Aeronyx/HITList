# Round 45: George's notes on 1.0.3, and what 1.0.3 still owed (2026-12-30, night; for 1.0.4)

## What George asked

1.0.3 is released and on both their devices. In their words:

> * Scrolling around lists on macOS is quite buggy; it stutters when moving upwards and downwards quickly, jumps around at times, causes lag, and makes it easy to
>   scroll too far past the bottom point where it quickly corrects itself after a second or two of being overextended. It needs extensive work.
> * I've encountered a sync error; my iPhone says "CKErrorDomain error 4" and cannot seem to reconnect. I'm glad the bolt notified me as such, but sync issues are
>   unacceptable.
> * The task edit menu for dates is quite awkward on both devices; on macOS (first screenshot) it partially blocks the task title, and on iOS (second screenshot) the
>   whole thing is a mess; many boxes are too close to the edge/don't have enough padding, the whole thing is a bit cramped, and simply changing the task to "Tomorrow"
>   requires the user to reach up and press a tiny button. Firstly, the calendar shouldn't even pop up initially when trying to edit the date of a task; it should
>   start with a quickset of options including Today, Tomorrow, Next Week, Weekend, and No Date, and then an option to pop out the calendar. Design this whole
>   implementation to be much sleeker and more user-friendly.
> * "Browse" simply has to be fourth home bar button on iOS; we can't hide things like Groups and Labels in a top right submenu. That being said, I also don't want
>   Flipboard to go far away, but we can't have more than four home bar buttons... Perhaps the Flipboard should live as a subpage within the Inbox or a popout section
>   on the left of the Inbox/viewable after a swipe; somewhere intelligent and unobtrusive to other features currently in the app. Perhaps provide three ideas for me
>   to pick from before it gets started with this one.
> * This also means we can make a fix for the top right menu where we don't need to put the magnifying glass there anymore as Browse will be its own home bar button
>   meaning we can go back to only having Filter and Settings in the top right and thus have parity between the two platforms.
> * Make the "Add task" noise a non-realistic gun-loading (like a satisfying cartoon gun "chk-chk" but subtle and modern) and then make the complete task noise a
>   gunshot/bullet whiz with the same level of quality. Given the app is HITList, it would be good to have our various sound effects match the brand. Keep the current
>   sound effects as an alternative settings option.
> * Stop using British spellings like "colour" and provide a color wheel for Group colors.
> * Add update release notifications in-app for both platforms (patch notes aren't important for users, just the fact that an update is out).
> * Sometimes my mouse cursor is an I-beam when it should be an arrow and won't revert.
> * The description editing/markup tools are great, but oddly placed far below the text box that they relate to.
> * Add a default (but toggleable) to have the number of tasks due that day show up as a red number badge on the app icon.
> * If they don't already, Flipboard tasks with "become task when overdue" checked should keep reassigning themselves to the next day at midnight when they're still
>   incomplete, as such they should never actually become "overdue tasks", just tasks that are always due "today" until you complete them/flip the switch.
> * Give the @private label a different highlight or some other distinguisher so the user knows it's understood when typed.
> * Finally, from the last release, it said: "Worth telling Claude: a test passed only on its second try."

George is asleep while this round runs. They allowed the simulators, window captures of our own test windows and Instruments beforehand.

## How the round is cut

| Brief | What | Owns |
|---|---|---|
| 240 | A dropped connection to iCloud heals itself | `Services/SyncEngine`, `Services/Sync`, `SyncState`, core `Sync/` |
| 241 | The Mac's lists scroll like a Mac app | the Mac side of `TaskListView`, `InboxView`, `ListChrome`, `Views/Places`, `TaskRow`'s cost |
| 242 | The date menu | `Views/Popouts/Pickers`, `PopoutPickers`, `Upcoming/TaskRescheduling` |
| 243 | Browse in the home bar, two controls at the top right, the Flipboard's new place | `Views/Tabs`, `Views/Flipboard`'s way in, `Views/Duo` |
| 244 | The description's tools at the description; the stuck I-beam; @private | `Popouts/NotesField`, `Popouts/HighlightText`, `HITHover` |
| 245 | Sounds, a color wheel, American spelling | `Support/Delight`, `Views/Delight`, `ProjectEditorView`, `HITColorDots`, every string a person reads |
| 246 | The badge, "an update is out", a switch that is never overdue | `Services/Notifications`, `Services/Update`, core `FlipboardSwitch` |
| 247 | The reviews 1.0.3 went out without | three reviewers who mend what they prove |

The supervisor's own: the tests GitHub fails, the screen tests 1.0.3 never ran, pictures on an iPad and a folded Duo, `connector-e2e.sh`, and an update from 1.0.3.

## What George said after the first draft (2026-12-30, before midnight)

- **The Flipboard page stays exactly as it is.** The three places offered (beside the Inbox, a strip on Today, a panel lifted from the bar) were all redesigns and turned down: "I just wanted it to be easily accessible
  from another place that isn't the home bar and is easy to click on the iPhone screen." Then, shown one round button at the bottom left, across from the "+": "Yes, bottom left is good for now."
- **The sync error** was seen on a network that carried nothing: every request of the iPhone's timed out for half an hour, the ring's relay and Claude's too. Their sync log showed a second thing, which is ours: a push
  that launches the app gave up after a second (14 times in three days; four times the phone then stayed behind, once for over two and a half hours). Both are in brief 240 now.
- **GitHub**: "Yes, push to test": the round's finished branch may be pushed so that macOS 26 is asked before the release. `master` and the release are theirs.

## What became of it

- **240 Sync.** Two faults. A push that launched the app was given up after a second, because the engine was still starting: the phone then stayed behind until it was
  opened. And on a network that carried nothing each request hung for a minute. Now a push waits for the engine and is held awake while it does; a request iCloud
  leaves unanswered is given up after 15 silent seconds and asked again at once (`PatientTransport`, T17 in `SYNC-ENGINE.md`); at most half a minute between two tries
  while HITList is open; any sign that the network is back starts one. The words are gray and plain, with Try Now, and no error code is left in the app.
- **241 The Mac's lists.** The system's list learned a row's height by building it, 10.8 ms for one of ours where a fast flick brings two or three in every
  8.3 ms, and guessed the end. They are a table of our own now (`Views/TaskTable/`), told every height beforehand, which draws a row as a picture ("ink") until
  somebody needs the live one. This Mac, optimized build, 600 and 3,000 tasks, 18 fast flicks a run:

  | | the system's list | now |
  |---|---|---|
  | a frame, in the middle (99 of 100 under) | 11 to 13 ms (17 to 24) | 2.7 to 3.4 (5 to 7) |
  | the longest while moving | 19 to 49 ms | 6 to 10, and two single ones of 83 nobody has explained |
  | frames that came too late, per flick | 27 to 29 | 0 to 0.2 |
  | the end, as a page of 600 / 3,000 opens | 25,000 / 125,000 pt short | right |
  | Today with 3,000 tasks opens in | 728 ms | 515 ms |

  On macOS 26, and on a screen of one pixel a point, rows are live only (9.4 ms, 16 at the 99th percentile): there the picture is not proven the same to the
  pixel. When the list comes to rest one frame takes 21 to 36 ms, as the row under the mouse becomes live; nothing moves then.
- **242 The date menu.** Rows first (Today, Tomorrow, This weekend, Next week, No date), then Pick a date…, Time and Repeat in the same card, with a way back. From the
  bottom of the iPhone, in the keyboard's place in quick add; on the Mac beside the title, never over it. One component for the editor, quick add, a row, the board,
  Shared Tasks and Review Inbox.
- **243 The home bar.** Browse is the fourth button; the Flipboard is the round button at the bottom left, its page untouched; two controls at the top right everywhere.
- **244 Texts.** The description's tools stand right at its box; one place decides the Mac's pointer (`HITPointer`); the label that hides a task from Claude shows a lock.
- **245 Sounds, colors, spelling.** New sounds (a pump and a soft shot), the old ones one choice away (Extras → Sound set → Classic); a color wheel with a hex field; American spelling.
- **246 The badge, updates, switches.** Tasks due today on the icon, on by default; an update that is out is said once and then by a dot on the gear; a switch that becomes
  a task is due today until it is flipped, never overdue.
- **247 The owed reviews.** Nine faults in the description's editor, six in sorting by hand, eleven in the rest, all mended with tests that failed before.
- **The review of 240** (two reviewers' work in one: told to lose a task). Five faults, each with a test that failed before: a correction made right after adding a task was taken back by the device's own earlier save when
  that save's answer was lost (new with 240); a task deleted while its save was on its way came back (1.0.3 too); a slow line never finished its first fetch (new
  with 240); "1 change waiting" for good after a reset (1.0.3 too); "sign in again" never said to somebody who looks for less than two minutes at a time. Then
  about 18,000 histories of three devices with everything at once, none lost.
- **The last morning**, what macOS 26, slow machines and a look at the compiler's warnings still found:
  - "Sync is stuck" in the Mac's Settings had no Relaunch since 2026-11-02: a button given to `HITMenuRow` without the word `trailing:` was the row's action, made and
    thrown away. The compiler had said so all along; an unused value is now an error (`-Werror NoUsage`, the app's target).
  - A sync that a waking Mac asks for was called off by the last word of the sync before it, when that was heard a moment later.
  - The Mac's lists: a live row's height came a moment after it was measured, and was taken for the width the window had by then. Rows kept a line too many and the end of the list
    was off. Every row is live before macOS 27 and on a screen that is not Retina.
  - Completed's field got no keyboard on macOS 26 when a list had it.
  - The tests: two that stood still for good on a slow machine (a pretend clock moved on before the next request hung; a press whose release was sent after it), and the chaos
    test called a task lost that had rightly gone with its grandparent.

## Decided by the supervisor and the builders (George's to reverse)

- **Flipboard's button** covers the check circle of the row under it until one scrolls. Undo messages stand above the two round buttons. On a folded Duo it stands left of the "+".
- **Browse** pressed again goes to its top, then into its search; leaving it closes the Group that was open; the start screen can be Browse.
- **Dates**: a row's Reschedule… opens the menu, no longer a submenu (one click more on the Mac); on a weekend the third choice is "Next weekend"; quick add's card stands about 130 pt higher
  while the menu is up; T, M, W and N take the four days.
- **Sounds**: who had picked Bubble or Drop by hand gets the new set once, as everybody on the old default does; a sound of one's own, or none, stays. Picking a set plays its two sounds.
- **The badge**: today's tasks only (the overdue ones are a choice); it counts switches that are due; the Mac's goes when HITList quits. On the iPhone up to 8 of the 60 places for reminders keep it right.
- **Updates** are looked for every four hours, from the project's own page on GitHub; TestFlight opens where it was left.
- **Switches**: a missed switch of a board stays a task after the board's reset; one with a time reminds again each day; the Flipboard's own tiles still say "3 days overdue", the page being left as it is.
- **Cards**: one that is taken away by a new task, a reminder or another list saves what was typed instead of asking; ⌘N leaves a begun card alone; if two devices changed the same line of a
  description both versions stay, the typed one first.
- **@private**: the "@" itself turns into the lock.
- **The Mac's lists**: a row's pencil and calendar come once the list rests, not while it moves; a day's header covers what goes by under it (4 pt showed through); the line
  through a finished title of several lines lies on its words (the iPhone's still runs through the first line's middle).

## Proof on the merged tree

- **This Mac** (macOS 27.3.1, Xcode 27.3), full depth: core 1,927 tests and the Mac 4,125, 0 failures, 43 skipped; before the last mends also with 1.0.4 (42) set as the release sets it.
- **The iPhone's suite** (iOS 27.2 simulator): 3,797 tests, 0 failures, 12 skipped. Screen tests on an iPhone 16: 247 of 58 classes, everything the round touched among them; on
  an iPhone SE, a folded iPhone Duo and an iPad mini what differs there. What failed was looked at in its recording: two faults of the app (the color wheel, VoiceOver's word for the
  dot on the gear), the rest the tests' own.
- **macOS 26.7.3 and iOS 26, on GitHub**: iOS 26 is green (3,792 tests, one on its second try). macOS 26, five times whole: core and the scripts green each time; the
  app's suite went from 14 failures and a crash to one timing test (`InlineAddRoomTests/testTheCardStaysWholeAsItGrows`: the slow machine drew a glide in one step) and a crash
  of a test process whose card outlived its store, for which the tests' last stores now stay longer (`ModelContainerFactory.preview`; not asked of GitHub again).
- **The real iCloud** (Development, side stores), twice, the second time with the review's mends in: two devices changing the same tasks and a third fetching 3,009 records, with
  some thirty requests cut off on purpose each time and apps killed on the way. The same on every device and in iCloud, record by record.
- **The update for real**: 1.0.3 with 46 rows and its settings on a simulator, 1.0.4 over it, opened twice: every row the same. The engine launched cold twice: no crash,
  and the system's half minute given back.
- `scripts/connector-e2e.sh`: 35 of 35. Release builds of both apps with Xcode 27.3.

## Not proven

- George's own iPhone and Mac by hand: how the new sounds sound (nobody has heard them), a real trackpad on the Mac's lists, the badge with the app closed for days, a push that
  launches the app on a real phone (`Sync for a push: done (… the engine was still starting)` in the Sync Log says it).
- VoiceOver was read by its elements, not listened to. On the Mac's lists: made-up drags and right clicks only, no Tab, no two windows, no sync in mid-flick.

## Left open

- "Move it to 5 PM" said to Siri about an overdue task keeps the old day (worth asking George).
- Two devices that both confirm a description while apart: the later one wins whole. A Group deleted elsewhere is made again by a card still open in it.
- Sorting by hand keeps one number for two lists (the Inbox's and a Group's): a number per list is a change of the model.
- ⌘Return in a Mac title still loses letters an input method is composing. Claude's connector rounds a color to the nearest of the ten.

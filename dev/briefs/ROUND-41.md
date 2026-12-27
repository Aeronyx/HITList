# Round 41: 1.0 (2026-12-26, night)

## What George asked

2026-12-26, about 23:35, to a new Opus 5.6 chat, on 0.9.23, before going to bed:

> It's been a while since I've worked on this app, but as we near the end of the year I am almost ready to use HITList
> over Todoist as my primary notetaking app. … help me proceed with finalizing and releasing HITList 1.0 sometime
> tomorrow. I'm headed to bed, so ask for any permissions now if you need them to continue working tonight.
>
> * I like that the "Undo" toast was able to be swiped away, could you please add that back? A tap/click should trigger
>   the undo, but a swipe outwards should just send it away. Also, adding a task should pop up a small toast like the
>   one in the screenshot in case the user wants to edit it shortly after adding it. [Todoist's: "Task added to Inbox",
>   Open, ×]
> * Make sure that editing a task doesn't retrigger Quick Add dates that were already in the task text as it does in
>   Todoist, which I hate. Our app actually already seems to handle this properly, but that being said, editing a task
>   was a bit frustrating; the keyboard kept bobbing up and down based on the current focus, and selecting the text of
>   the task to edit kept selecting a word instead of initially placing my cursor somewhere that I wanted to edit.
> * There was talk of a fast typing fix amongst others; please implement it if needed.
> * Please ensure HITList works with Duet seamlessly and that @private or @claude tasks still work properly with Duet.
>
> There also were some lingering GitHub Actions errors from the last build; please resolve them as needed.
> Stop managing your builders based on my Mac's battery level or weekly usage. If my mac is truly about to die (sub 5%),
> you can pause or reach a stopping point, but otherwise just let me handle it, and if usage is a concern I will tell
> you to monitor it for that session only.
>
> When we're ready with this final build tomorrow after a few more turns and checks, I will officially migrate my tasks
> over for the final time and begin using HITList as my primary todolist app. Work freely.

## The briefs

| Brief | What | Who |
|---|---|---|
| 216 | Claude Duet reaches HITList through a Shortcut that keeps the @private / @claude rule | builder, reviewer |
| 217 | The sync engine is told which rows a save inserted, instead of "everything" | builder, two reviewers |
| 218 | His last import from Todoist, rehearsed: what a second import does to the first one's tasks | builder, reviewer |
| 219 | Toasts: every one can be swiped away, on the Mac with two fingers too; "Added to Inbox · Open" | supervisor, reviewer |
| 220 | The editor: the keyboard and the sheet keep still, a tap puts the caret where it lands, no key is lost, ⌘Q keeps typing | supervisor, reviewer |

## Found before the briefs (measured on 0.9.23 in an iPhone 16 simulator, iOS 27.2)

- **CI**: the 0.9.23 and hand-over runs fail on one expression, `ShowCompletedWindow.completedPredicate`'s Inbox query,
  which GitHub's Xcode 26.6 (Swift 6.3) gives up type-checking. Split in two (`ddb2af61`). The 0.9.21 run was no runner,
  not our code. Everything since 0.9.20 is still uncompiled there past that line until a push.
- **The toast**: a swipe left, right or down puts it away on the iPhone; up does not. On the Mac only a click-drag does:
  a two-finger swipe is a scroll and never reaches it. Add to Calendar's toast and Review Inbox's cannot be swiped.
- **The title takes the keyboard back**: with the title focused, a tap on Description gives it the caret for about
  0.1 s and the title takes it again. `textViewDidEndEditing` reports the caret first, which updates the owner while it
  still says "title focused"; the field reads that as an ask and calls `becomeFirstResponder`.
- **The sheet falls and climbs**: with the keyboard up the editor's title is at y 133; a chip's card drops the keyboard
  and the sheet with it to y 354, and the pick brings both back.
- **A tap puts the caret at the nearest word's edge** (UIKit's own rule), a second tap there opens Select / Select All.
- **Duet** (Claude Duet for Mac, Anthropic's): takes connectors only from the Claude account, not the local server
  HITList has for Claude Desktop and Claude Code. On a Mac it can run Shortcuts the person chose.

## What Duet's own app says (read from its English text and its script on this Mac, 2026-12-27; December's version)

- It lists and runs shortcuts through macOS's Shortcuts Events with a script of its own that the person installs (its
  Settings → This Mac → Shortcuts → Set Up… → Install), which needs "Use this Mac from your other devices" on and a chat limited
  to trusted devices. It asks before each run.
- It knows a shortcut's id, name, number of actions and whether it accepts input. **Any change to one of those after it
  was chosen and it must be chosen again** ("The shortcut has changed since the person chose it").
- It sends text only to a shortcut that accepts input, refuses an input that is long or looks like a key, waits 45 s, and
  takes text, numbers and true/false back. "Its text is hidden, as it may hold a code, a secret or a link, or is too long
  to check." So HITList's answers are short, plain and masked.
- `claude_desktop_config.json` is named in it only in a list of files that hold secrets, never as a place to find
  servers: HITList's local connector is not for Duet.

## Decided by the supervisor, his to reverse

- **The keyboard does not come back after a pick in the editor** (it does in quick add, whose title is still being typed).
- **The editor stands at full height from the first keystroke** until it is closed.
- **A tap puts the caret under the finger in every text of the iPhone app**, not only a task's title.
- **"Added to Inbox · Open" has no ×**: it is the app's own pill, the whole of it the button, sent away by a swipe or by
  five seconds. On the Mac it replaces the card's own "Added ‘…’" note, so one thing is said once.
- **The new task's toast goes as the next task is begun** (the Mac and iPad, whose card stays open): the first letter, or a
  chip's card. It lay over that card's Add at the foot of a long list, and its Open had to ask about the typing. Until then
  it stands above the card.
- **One toast at a time**: adding a task takes away an Undo that still shows, a deleted switch's among them.
- **A swipe up sends a toast away too.** On the Mac a two-finger swipe that sets out up or down still scrolls the list.
- **Review Inbox's Undo is the whole pill now**, as every other toast's.
- **One tap on a word underlined in red puts the cursor in it; two taps offer its spelling.** iOS selects the whole word
  at the first tap to make its offer, which is what he complained of. The reviewer of 220 wanted iOS's way back.
- **"#Inbox" typed is the Inbox**, unless the person has a Group by that name.
- **Brief 217 is not in 1.0.** Its builder found that a task added by hand already costs almost nothing (the comparison
  runs once, on an idle moment) and that only an import costs, about 50 s once. It touches how the engine hears of every
  save, which wants two reviewers (the rule for the store). It waits, finished, on the branch
  `after-1.0/217-sync-told-inserts`.

## Reviews

One reviewer per brief, told to break it, resumed with the difference until it said "ship". What they found that a
person would have met:

- **219**: a toast replaced in the middle of a swipe took the swipe with it; Review Inbox's Undo could take back another
  delete than the one its toast named; "Open" lost typing in another card. At the second reading: the toast over the inline
  card's Add and ×; a scroll whose first report slipped a point sideways counted as a swipe (over Review Inbox's toast it made
  the delete for good); the question Open put to a card could not always be seen or answered (no question any more).
- **220**: the sub-task field slid under the keyboard from the third sub-task on; a caret dragged by the finger, the loupe
  and a double tap right after typing were undone by the new caret rule; a stored date woke after a slip or an Undo; the
  first letters of the next task or sub-task joined the one before. At the second reading: Undo in Review Inbox dated a
  task; a finger that only stopped a gliding text moved the caret; the editor jumped to its foot when the sheet was pulled a
  little; a sub-task's name from another device was put back by a field nobody had typed in; "#Work." made a second Group.
  At the third: a colon typed into "5 30" was no time; the guide's own `#"Home Repairs"` failed with the curly quotes every
  keyboard writes.
- **216**: a request by title could change another task of a like name, or do the next one when asked twice; a question
  added a task; @private lost to @claude in the default mode; keys and codes came through when they were respelled first;
  a hiding label of several words hid nothing (old). At the second reading: a task made private since it was changed was
  still spoken of; a polite question lost its time.
- **218**: a task ticked here stood for one open in Todoist, which then never came; one import from files brought 0.9.23's
  fault back; the orange line was silent when most was missing; "Undo failed" was said and the tasks went. At the second
  reading: Undo took a fetch that had stopped early for one that was done, and Import pressed while it asked iCloud became
  the import that Undo took.

About a third of what they found was older than the round.

**Then three readers of everything since `v0.9.23`, one question each**, as before every release ("Refresh your confidence and then
tell me to deploy"): a friend's first day after the update ("release"), side effects of the new code far from its feature
("release"), and what the build says about itself ("not yet": three lines of What's New were untrue on a Mac, after two imports, or
with the Claude switch off; the steps for his import left out what Undo takes with it). Taken in the same morning, each with a
test: Edit switch… woke the words of a switch's own name (old, and the very thing he asked never to see); Review Inbox's Edit…
still had the falling sheet; a Group picked from its chip with curly quotes in its name was filed under a new one, and a label
typed with a comma could not be unticked (both from this round's own third readings). Seen while the update from 0.9.23 was tried
for real: two first-run tips, one on the other, at anyone's second launch on an iPhone (old).

## Proof on the merged tree

macOS 27.2.1, Xcode 27.2, 2026-12-27. The first column of results is `c79d0691` (all four briefs merged, from 06:21), the second
the code with the last readings taken in, from 06:56. Two small commits came after it (`3369f12e`, what Ask HITList hides; `05b3d450`, titles
compared byte for byte): on the last of them core whole, the iPhone's
whole suite as a release compiles it (below) and every class of the drafts on the Mac; every class of Claude's on both platforms and
the archives on the first. The Mac's whole suite runs on it in `release.sh` itself:

| What | `c79d0691` | As it ships |
|---|---|---|
| Core, whole | 1,652 tests, 4 skipped, no failure | 1,664 tests, 4 skipped, no failure |
| iPhone 16 simulator, whole | 3,169 tests, 8 skipped, no failure | 3,178 tests, 8 skipped, no failure |
| Mac, whole | 3,369 tests, 12 skipped, no failure | 3,378 tests, 12 skipped, no failure |
| The whole UI suite on iPhone 16 simulators, two lanes | (on `16c3eb61`, 05:00: 225 passed, 87 skipped, two failed and passed alone) | 329 tests: 237 passed, 88 for another device or on demand; four failed while six simulators and an archive ran at once, and passed alone every time (three times three, twice one) |
| Archive, export and `release.sh`'s own checks of both, on a detached copy with 1.0.0 (38) in it | iPhone 25.2 MB, Mac 53.9 MB, every check passed | iPhone 25.2 MB, Mac 54.0 MB, every check passed |

- **The Mac's suite of the last column ran on that copy**, version and build as `release.sh` will set them: a test that knows the
  version cannot stop the release. `release.sh` itself is George's; nothing was uploaded, tagged or pushed.
- **The update for real**: 0.9.23 built from its tag, a demo week in its ordinary store, this build installed over it and opened:
  every row of every table the same but two counters of CloudKit's own (`Z_PRIMARYKEY`, `NSCK…`). No model changed since the tag.
- **Typing at random**: 420,000 made-up edits (a keyboard's, a paste's, a correction's, another device's, Undo's) through the drafts
  of the editor, quick add and a switch: no crash. Once a title in which "é" was spelled another way left the books a byte off;
  mended (`05b3d450`: titles are compared byte for byte), and 6,000 of them run in every suite (`TypingFuzzTests`).
- **The app compiled as a release is** (`-O`, with the Debug build's switches, in a simulator; the first time a round did this): the
  iPhone's whole suite, 3,181 tests, three failures, all one thing and older than the round. Undo last import's save tells the sync
  engine "everything" there, because the Groups and labels it changed have left the context before the save's note is read
  (Debug keeps them longer). That is the safe answer and the slow one: every deletion was taken down before the save all the same.
  The round's screens on the same build (the editor, toasts, first run, the import, most of the row swipes): 53 UI tests, no failure.
- **For GitHub's older compiler**: no expression of the app takes 250 ms to type-check here any more (`-warn-long-expression-type-checking`),
  and the three in tests that do were compiled there on 0.9.20, the last green run. Its 30-minute limit is 75 now: the Mac's tests
  alone take 19 minutes here.
- **GitHub, on macOS 26** (pushed on his word that morning): **green** at `b68f2570`, core and all 3,381 Mac tests (20 skipped, for
  want of a signature), the first green run since 0.9.20. On the way: `let x = y.map { x(…) }` is refused by Swift 6.3 (one line of
  `TodoistImporter`), one test line it gave up type-checking, and one test whose yardstick jumps on that system. Of nine tries at a
  machine, five were dropped after 15 minutes with none free.
- **Watched in films and pictures**: the editor at every step, a card that brings the first keyboard, an editor closed over a
  search, the toasts on both sides, the Mac's whole window by made-up events (`MacPicturesTests`), the import's card in each state.

## The release's first try (2026-12-27, 13:09)

`release.sh --version 1.0.0 --quick` stopped at its own tests: one of 3,381 on the Mac, `Rev219StandsClearTests.testASwipeInTheWholeApp`
("at once": the toast was still up). Nothing was built or uploaded, and the script put the version and the build back.

- **The test was wrong, not the app.** It plays two fingers' reports by timers and stopped 0.4 s after the last of them was due,
  whatever had reached the app. The Mac had other work (another project's simulators; a load of 30), and the tests that draw the
  whole window took one to two and a half seconds longer than usual at that minute. Held on purpose for 0.7 s, the app failed the
  same test the same way ("14 of 14 reports never handled"); with a loop that goes on until the queue is empty the toast goes whenever
  the app is held, before the swipe or at any place in it (`testASwipeWhileTheAppIsBusySendsTheToastAway`). The rest of what the
  release printed, a hundred lines of Core Data, came from five tests that break a store on purpose, and passed.
- **What else would have failed on a busy Mac**: the whole Mac suite and core with their process at macOS's background speed (three to
  five times slower; how is in the handbook, section 2). Core passes. On the Mac ten tests of the night's window classes, one older one
  (`CompletedFieldHostedTests`) and one of a toast's timer (`AddedToastTests`) failed; two more with margins of 0.03 and 0.4 s were
  found by reading (`MoveUndoTests`, `StreamInboxTests`). Mended: `EventLoop.wait` and `EventLoop.turn` count the app's own time and not the
  clock's, a second toast's own life is longer than its test, and where a delete's five seconds can run out the test says so and
  skips. The three whose times were loosened still fail on an app broken on purpose. One is left as it is:
  `testAnswersAreQuickOverAGrownStore` allows ten times what it needs.
- `scripts/test.sh` leaves what the app and Core Data log out of its list of errors: that release would have named its one test.
- A failed try leaves nothing that stops the next: the iPhone app archived over a build folder in that state has Siri's phrases.
- **As mended** (no line of the app changed): `scripts/test.sh core macos`, as the release runs it, with an iPhone archive and three slowed
  runs beside it: core 1,664 tests and the Mac 3,382, no failure. Then all 3,382 again in parts, with the waits as they are now, and the
  two classes mended last once more after that: no failure. Slowed, all but the one named above. The iPhone's tests build.

## What George does (also given in chat)

1. **The release**: `scripts/release.sh --version 1.0.0 --quick`. When App Store Connect shows the macOS build as Ready to
   Test: `git push origin master --tags`. Then TestFlight on his Mac and his iPhone.
2. **The last import**, on the Mac, once both devices run 1.0. The iPhone first: open HITList, wait for the filled bolt, and
   leave it alone until step e.
   a. ⌘, → Data → Import from Todoist… → With your Todoist token (Todoist on the web → Settings → Integrations → Developer →
      Copy API token) → Read my Todoist. The preview opens with an orange line about the earlier import. Do not import yet.
   b. Undo last import → Remove … tasks ("Checking iCloud first…"), again until that row is gone. An orange line may stay: "…
      stay as they are here, whatever Todoist has now". Those are his own tasks, or imported ones he had added to; Copy what
      can't come across lists them.
   c. Bring completed tasks on; wait until the row Completed tasks has its count.
   d. Import. If the preview comes back because something changed meanwhile, Import once more. Then wait for the filled bolt
      on the Mac: the iPhone's own says nothing about what the Mac still has to send.
   e. Open HITList on the iPhone and wait for its filled bolt. From here on tasks are made in HITList only.
   **What goes with Undo**, to be said before he presses it: ticks and changes made only in HITList on imported tasks; the
   Switchboard an imported switch was put on; and the name, colour and order he gave a Group that holds nothing but imported
   tasks. What stays as it is: a task he added a sub-task to. Each Undo and each import saves a backup ("HITList before Todoist
   import …"); the first of that day is everything as it was before he began. "Undo without checking iCloud?" means Cancel, wait
   for the filled bolt and press Undo again. A backup must not be put back beside a new import, and a shortcut that names a
   Group the import made must be given that Group again.
   **As George does it (2026-12-27, afternoon): everything old goes first**, for a whole import. The order is Undo last import until its row is
   gone, then what is left deleted by hand (`(all)` in the sidebar's search lists it; `all` alone is a word), then the import. Rehearsed on the made-up account of
   `TodoistLastImportTests`: that way HITList holds what an empty store would, open and completed. Deleted by hand with no Undo, the import
   brought none of 44 open tasks: each was "deleted here since". Undo afterwards puts that right. Deleting HITList's data in iCloud's
   settings does not help: the importer's record is a file of the Mac's own.
3. **Claude Duet**, on the Mac: `docs/connect-claude.md`, section 3c. In Shortcuts a new shortcut with the one action Ask
   HITList, its Request set to Shortcut Input, named Ask HITList; then in Duet Settings → This Mac → Shortcuts → Set Up… →
   Install → Choose….

## Left open

- **From the round**: quick add's sub-task lines lose their place when typed at a machine's speed (the field that has the
  keyboard would have to become the next line, as the editor's does; an expected failure in `Review220SecondUITests`). Undo
  in Review Inbox is guessed, since SwiftUI's own field does not say so; on the Mac, in a hosted window, ⌘Z in that field
  showed the old title and saved the new one: one look by hand. A backup put back beside a new import from Todoist makes
  doubles nobody can undo (Undo's question says to import again instead); an import killed before its record is written
  counts as a first one next time.
- **From the optimised run**, for 1.0.1: hold the Groups and labels Undo changes until its save is over (`TodoistImporter.undo`), so
  the engine is told their names and not "everything" (`Review188AppTests`, `TodoistSaveHintsOnDiskTests` say so under `-O`).
- **From the last reading of the last mends** ("release"), for 1.0.1: in the switch editor a letter typed inside one of the name's own
  words and taken out again wakes it (give it the task editor's `untouched`); a Group whose name begins with a curly quote and has
  no second one cannot be picked from its chip (`QuickAddDraft`'s chip should put quotes round a name with such a mark in it);
  `#“Big” ideas`, typed exactly so for a Group of that name, makes a Group Big (`matchName`: the known names of several words first).
- **Duet**: never run from Shortcuts or from Duet itself (both raise windows of his). Its filter is modelled from the app's own
  files. `add` asked twice makes two tasks; two Duet chats share one "last list", and the answer names the task it changed;
  a made-up key in small letters after a plain word came through in about one of a hundred.
- **The Mac's tests in parts**, for after 1.0: six parts, three side by side, each with settings of its own, took six and a half minutes
  and not nineteen (five tests want the plain settings and run apart). `test.sh` runs them all in one app today.
- **Old, seen on the way**: ⌘N, a row's click or another list drops what is typed in an open Mac card; ⌘N while the panel asks
  Discard; typing in a shared task's editor is lost if iOS ends the app in the background (your own tasks' lands); Review
  Inbox's toast is half off the screen at the largest accessibility size; the accessibility audit, run on demand
  (`TEST_RUNNER_HITLIST_AUDIT=1`), has 15 findings on an iPhone 16, not compared with an earlier version.
- **From 217**: an import whose batch the store refuses reports fewer tasks than it wrote; `rollback()` can crash in SwiftData.
- **Never proven here**: his iPhone (the editor at his own typing speed first of all), a real trackpad, VoiceOver by ear, real
  iCloud asked for a fetch while a large send is going up, Shared Tasks with two accounts, the friends' move.

## Lessons

- **A picture at every step finds what a test does not ask.** The sub-task added as "Soc" was in a screenshot of a test that had
  failed for another reason; the keyboard that dropped between two names was in a film made to check something else.
- **A test that types with XCTest hides the simulator's keyboard** once that simulator has seen a hardware keyboard, and everything
  moves meanwhile. Read all frames from one `snapshot()`, wait for rest, and delete `HardwareKeyboardLastSeen` and
  `AutomaticMinimizationEnabled` from `com.apple.keyboard.preferences` on it.
- **Remove a question before mending it a third time.** "Open" asked the next task's card about its typing; two readings found
  seven ways for that to go wrong. The toast that leaves at the first letter needs no question.
- **SwiftUI can run an `onChange` inside your own assignment.** Look again after the write (`putUp`).
- **Ask macOS what it does before asking more of yourself**: a scroll whose first report is sideways moves no list at all.
- **A test that waits by the clock is a release that fails on a busy day.** It passed a dozen times in the night and once on GitHub, and
  failed in George's hands. A new window test waits with `EventLoop`, and a night's new tests are run once slowed down.
- **A static sweep of the whole suite beside the reviews pays**: the toast that held its window's controller was found by two tests
  of the update dot, twelve classes away.

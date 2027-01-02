# Round 46: George's notes on 1.0.4 (2027-01-02, night; for 1.0.5)

## What George asked

1.0.4 is released and on both their devices ("scrolling on Mac feels great now"). In their words:

> * There's now a noticeable delay when I complete task: it only registers like a full second after I press the empty circle. It may be related to today's fireworks
>   animation (which I love), but is still certainly a problem. The "Add task" button is also reacting slowly... Actually, after a moment of having the app open on both
>   devices, it became smooth and responsive again, but I don't like that it was so sluggish just moments earlier. Diagnose and solve this issue please.
> * @private is a bit too bold now, but I like the lock symbol, I just also liked when it was grey as a tag on the tasks, the blue is pretty but too bright for a tag
>   that's supposed to mark something as private, I mostly meant I wanted it to be highlighted with a different quickadd color so the user knows the tag was understood
>   when going from "@privat" to "@private". It might be an even better idea to just put the small grey (or other color of your choice) lock symbol on the outside of
>   tasks that are @private so the user knows instantly when something is private without having to actually see the full tag.
> * I'm still not sure what to do about the Flipboard button, but I don't like it being in the bottom left either; it conflicts with toast popups and is just awkward in
>   general. I'm still not sure where to put it, but that was a bad change. Having Browse as the fourth home bar option is great, though; we just need to figure out a
>   clever spot to hide the Flipboard.
> * The task complete sound doesn't sound good or like a satisfying gun firing sound, it should be satisfying, it feels the same as the old one, and too loud. The add
>   task sound sounds underwater, a bit too quiet, and the clacks are in the wrong order; reversing them would sound more like loading a gun. Both of these sounds are
>   disappointing.

Shown four spots for the Flipboard, drawn on the app as it is: "do both Behind Today via force touch as well as Top Left above Today so we don't hide it from users who
don't know about the force touch option." About the sounds: "I'll do sound checks when I'm awake. You may indeed download sounds/push to GitHub as needed." About the
slow taps: their Mac's sync log, and "I think it was around two days ago when tasks were sluggish."

George sleeps while this round runs, and another development session on this Mac has priority: heavy work waits for it (`slot`).

## What their sync log says (counts and times only; the log itself stays private)

The time from a save on the Mac to the sync engine's next word:

| | after adding a task | after changing one |
|---|---|---|
| 1.0.2 | 131 ms (146 at most) | 122 ms |
| 1.0.3 | 202 ms (215) | 118 ms |
| 1.0.4 | 520 ms (1,147) | 88 ms, and up to 562 |

The supervisor first took this for time the main thread was held, and told George so. It is not: brief 248 measured it, and the main thread is idle for most of it. It is the engine's own time, off the main thread: after an
added task it read and compared the whole store, because the save's hint could not name the new row. Mended in the same brief (116 to 180 ms in the lab).

Their store: 5,076 tasks in 8 Groups with 5 labels, about 4,800 of them completed. The stores measured before had 30 Groups and 40 labels.

## How the round is cut

| Brief | What | Owns |
|---|---|---|
| 248 | A tap answers at once: completing and adding | `Support/Delight`, `TaskListView`'s completion, `Views/TaskTable`, quick add's save, what runs after a save |
| 249 | The Flipboard at the top left and behind Today; the quiet lock | `Views/Tabs`, `HiddenFromClaude` and whoever draws it |
| 250 | The two gun sounds, from real recordings (and then not) | `dev/sounds`, `Resources/Sounds`, the sounds' names |

One reviewer for 248. The supervisor's own: the merge, the suites, GitHub's macOS 26, pictures, the page George listens to.

## What became of it

- **248 Taps.** The circle was filled in the same turn as the save, the list's new rows, the sound and the toast, so nothing was seen before all of them were done. What made it long was the first burst of a holiday: a SwiftUI
  canvas needs a program built for the graphics processor the first time a shape is drawn, and the main thread waits for it (0.36 to 0.47 s on a fresh simulator; the programs are kept, which fits "after a moment … smooth"). Now
  a tap is answered first, by itself (`TapAnswer`: the circle, `CATransaction.flush()`, then the work, in one call), the bursts are Core Animation's (`BurstLayer`, the same to the eye, moment by moment), and sounds load and start off the
  main thread. What the lists read is no longer told of every added task and every setting written (`inlineKey`, `AppGroup.notes`). `TapWatch` writes a line to the sync log when an answer comes later than 0.25 s.

  | Optimized build, George's shape of store, New Year's | 1.0.4 | now |
  |---|---|---|
  | iPhone simulator, the first completion after installing | 359 to 471 ms | 2 |
  | iPhone simulator, completing | 63 to 136 | 1 to 3 |
  | iPhone simulator, adding | 120 to 199 | 5 to 11 |
  | iPhone simulator, the first "+" of a launch, until anything changes | 463 to 492 | 7 to 25 |
  | Mac, completing | 84 to 141 | 9 to 23 |
  | Mac, adding | 126 to 184 | 16 to 19 |

- **248, sync.** An added task was told to the engine as "everything", as nobody held its row when the save was over: the whole store was read and compared before the task left. The observer takes the keys of the new and the
  changed rows down before the save now, as it always did for deleted ones. A row that only the store changed, as it let go of one that was deleted, is asked for its id afterwards where somebody holds it, as in 1.0.4; where nobody does, the
  save says "everything", as it did. (The first version held all rows until the save was over; the second asked none afterwards and was worse than 1.0.4 at undoing an import, which three tests said.)
- **249 The Flipboard** stands at the top left of Inbox, Today and Upcoming (lit on its own page, where it leads back), and behind Today: held for 0.4 s the button turns over (`TabCard`, `TabHold`). Nothing stands at the bottom left; toasts
  have their place of 1.0.3 again. A tip says it once.
- **249 The lock.** A hidden task's row ends its title's line with a small gray lock and no longer writes the label out; in quick add the finished "@private" is light gray with the lock. The cyan is gone.
- **250 Sounds.** Two tries. Eight cut from recordings of real guns (CC0) were turned down by ear: "They're all very similar and now a bit too realistic. The old loading sound … felt like it fit in a Todolist app … The gunshot is also weird and should be more
  cartoonish or sound potentially like a bullet ricochet." Then eleven drawn from numbers (`dev/sounds/cartoon.py`), and George's pick of them: Ricochet (2 dB quieter) and Bullseye, 1.0.4's load with its clacks the other way round and two small drops. "I don't
  love them, but we're headed in the right direction … I'll keep thinking about it over the next few days." The first eight are in git's history up to `a062f0b1` and in the notes folder.
- **The review of 248** (one reviewer, told to lose a task): no task lost or doubled on any road, in 20 walks through the whole Mac app beside a second device and 60 walks of saves against the engine's hints. One real fault: the second click of
  a double click on the circle in an open task opened it again, under a toast that said Completed. Mended, with the log's line said once, the shade that can't stay without a card, and a refused save's rows let go.

## Decided by the supervisor and the builders (George's to reverse)

- **The circle** fills without its swirl, and its pop follows the save. The iPhone's add button shows a check for about 0.15 s before the card goes; the "+" darkens the screen before the card is there; the Mac's card empties at once.
- **A sound** more than 0.6 s late is left out.
- **Holding Today** takes 0.4 s; at the accessibility text sizes there is no hold (the system shows the button large there). The lit button at the top left leads back to the page one came from, the bar's "Flipboard" to Today.
- **The tip** comes to everybody once, after Browse's. On the folded Duo the button stands in the system's column, where Back stands.
- **The lock**: on a row VoiceOver says "hidden from Claude" instead of the label's name. Upcoming's week blocks and the widgets show no lock.
- **How loud** (`LOUD` and `QUIETER` in `cartoon.py`): all equally loud in a quiet room, the shots 2 dB under it, as George set them.

## Proof on the merged tree

- **This Mac** (macOS 27.3.1, Xcode 27.3), the release's own preflight from the main folder, at full depth and with the version raised to 1.0.5 (43): core 1,927 tests and the Mac 4,183, twice in a row on the last commit, 0 failures, no second try, five minutes each. The release scripts 96 of 96.
- **What the full depth found the first time**, after an everyday run without a failure: a row of the Mac's list with an empty line in it, where a title's word with a soft hyphen meets the end of a line (in 1.0.4 too; SwiftUI is asked for such
  titles now, and 36,000 rows by chance agree with the screen to the pixel); a test that read its clock a moment too soon; and a new one that walked through the whole app for nine minutes, and takes a minute and a half now. The first two had passed
  "on a second try": that line is worth reading every time.
- **A third pass failed** with nine tests, and none of it was the app's: while George uses the Mac, SwiftUI answers no made-up mouse anywhere (a watcher beside the tests showed it); their own text replacements came into a typing test; and one
  process's pretend error stood in another's "Add task" card, as all ten have the app's settings in common. All three are kept out now (`MadeUpMouse.swift`), so the release can run while George works on the Mac.
- **The iPhone's suite** (iOS 27.2 simulator): 3,842 tests, 0 failures, 12 skipped.
- **Screen tests** on an iPhone 16: 273 of 75 classes. Seven failed at first: three because the simulator had once seen a hardware keyboard, one that waited for a menu for a minute and one for the calendar (both pass alone), and two whose own steps were wrong
  (Browse opens where it was left; a tip's popover takes the first press). No fault of the app among them. An iPhone SE, the folded and the open Duo and an iPad for what differs there (`build.noindex/r46/249/` on George's Mac).
- **macOS 26 and iOS 26**, on GitHub (run 53314090490; the tree with the soft hyphen mended went there again, 53322301665: macOS 26 4,176 tests, 0 failures; the last commit, 53327786586: iOS 26 3,837 tests, 0 failures; macOS 26 4,178 and one failure, twice, `InlineAddRoomTests/testTheCardStaysWholeAsItGrows`: a row that glides 102 points as a card closes was seen to go there in one step. The same app code had passed there twice that day, and round 45 met it on the same machines; not looked into further): with George's sounds, macOS 26 4,175 tests, 0 failures; iOS 26 3,837, one of them on its second try (`ListPlaceKeeperTests/testAPageComesBackToTheRowItWasLeftAt`); core and the scripts green. On the way there it refused two
  lines its older compiler could not read, and one thing that only a test did (a Group's tasks set from the Group's side).
- **The review** of 248 (twice; the second time the rewritten hint alone): "Ship. I could not make the app itself save something that the hint leaves out." 60 walks of 2,983 saves.
- **The fireworks** beside 1.0.4's, moment by moment: the same. **The update** from 1.0.4 with 46 rows: every row the same, opened twice. Release builds of both apps, with the four sounds in them.

## Not proven

- Nothing ran on George's iPhone: the answer there, the bump of the hold, and the first fireworks on a real graphics processor. George's full second was not reproduced; the worst seen was half of one.
- Headphones that wake slowly were only pretended. VoiceOver was read by its elements, not listened to.

## Left open

- As the iPhone's quick-add card closes, a black band shows behind the leaving keyboard for about 0.1 s (1.0.4 too).
- The first keyboard of a launch still takes the system up to half a second.
- Where no list animates the row (sub-tasks, search results, the Duo's next days) a quick second press opens the task again, as in 1.0.4; the circle stays filled for the rest of the 0.4 s.

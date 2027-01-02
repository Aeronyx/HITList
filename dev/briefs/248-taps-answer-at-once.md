# 248. A tap answers at once (round 46)

George, on 1.0.4: "There's now a noticeable delay when I complete task: it only registers like a full second after I press the empty circle. It may be related to today's fireworks animation (which I love), but is
still certainly a problem. The 'Add task' button is also reacting slowly... Actually, after a moment of having the app open on both devices, it became smooth and responsive again, but I don't like that it was so
sluggish just moments earlier. Diagnose and solve this issue please."

## What is known

- `ROUND-46.md` has the numbers of George's own log: on the Mac the main thread was held about 520 ms after **adding** a task in 1.0.4 (202 in 1.0.3, 131 in 1.0.2), once 1,147; after changing one usually 88, at times 400 to 562.
  The store: 5,076 tasks, 8 Groups, 5 labels, 5 filters, 4,800 completed, some 10,000 records in the engine's ledger. `-seedGrownStore 150,4800` makes 30 Groups and 40 labels: **not the same shape** (an inverse such as
  `project.tasks` is four times as long with George's). Give the seed a third and fourth number ("150,4800,8,5") and measure with that.
- **Not it**: a save does not wait for the whole read sync makes as the app comes forward (measured: save 1 ms, fetch 4 ms, beside a read of 5,000 rows).
- **Part of it**: the sound. `CompletionSoundPlayer` loads three players and starts one on the main thread, in the same turn as the tap, so the check is drawn after it: on this Mac 125 ms to load, 57 to start the first
  time, 28 to 47 after a few quiet seconds (at volume 0). On an iPhone the first start also activates the audio session, which can take far longer with Bluetooth. Both slow actions, completing and adding, play a sound.
- **To be looked at**: everything in `TaskListView.toggleCompletion` happens before the first frame (the save with its `willSave`/`didSave` listeners, the list's new rows, the sound, the toast, the announcement). `CompletionDelightHook.celebrate`
  builds the fireworks' window on the first burst of a holiday; the companion cheers; the Mac's `TaskTable` (new in 1.0.4) may measure or draw every line again when one is added; a dozen listeners of `ModelContext.didSave`
  run two seconds after each save on the main thread (widgets, Spotlight, reminders, counts, the share sheet's context), which is when somebody taps the next task; the first seconds after the app comes forward.
- New Year's fireworks: `-forceHoliday newYear` (Debug).

## What is wanted

1. **The answer never waits.** The circle fills (and the haptic is felt) in the next frame after the finger or the mouse lifts, whatever comes behind it: what answers a tap is drawn before what the tap asks for (round 43 did
   this for the home bar; see `ROUND-43.md`). The same for "Add task": the button and the card answer in the next frame. Nothing may be lost for it: a task completed and the app killed a moment later is completed, a second
   tap while the first is on its way does nothing, an Undo finds its record, VoiceOver and the keyboard do the same as before. Keep the time between the answer and the save as short as one turn of the run loop.
2. **The work behind it gets small.** Find what takes the time, by measurement, on both platforms, with George's shape of store: completing and adding, cold (first seconds after launch and after coming forward) and warm,
   with the engine running on the pretend iCloud, New Year's fireworks on. Compare with 1.0.3 (`git worktree add … v1.0.3`) where that says what is new. Aim: no single run of the main thread over 100 ms on the Mac and on the
   simulator in an optimized build for either action, and what runs later (the listeners) in pieces that no tap has to wait for. Sounds load and start off the main thread, for every sound the app plays this way.
3. **The next time is seen.** When the answer to a completion or an added task comes later than 250 ms, one line in the sync log says so: how late, what of it was the save, the list and the sound, how long the app has been in
   front. No title, no id. It costs nothing when all is well.

**How to measure**: `ResponseAutopilot` (`-responseAutopilot YES`, plan `store`; in an optimized build with `-D RESPONSE_PROBE`), its `runs` lines and a film with the marker (`ROUND-43.md`, the Round 43 record in `COMMON.md`). Never `sample`, `lldb`,
`leaks`, `xctrace --attach`: a password dialog that only George can answer. If you need stacks, sample the main thread from inside the app (a signal to the main thread, `backtrace` into a buffer made beforehand), in the probe's
build only.

**Owns**: `Support/Delight`, `Views/Delight`, `TaskListView`'s completion and its siblings (Upcoming's board, the editor's circle, Shared Tasks, the Flipboard's switch in a list), `Views/TaskTable`, quick add's save, whoever listens to `didSave`. The sound files and their
names are brief 250's: leave `CompletionSound` and `AddSound` as enums alone and change only how a sound is loaded and played. The row's label and lock are brief 249's.

**Tests** that fail before and pass after for: the order (answer, then save) with a save made slow; a second tap in between; the app going behind in between; a sound that hangs for a second does not hold a tap; adding with 600 tasks in the
Group builds no more than the rows on screen; the log's line. No test that depends on how fast a machine is: count turns, calls and rows, not milliseconds.

**Report**: a table, before and after, for each platform: answer (ms), longest run, total main-thread work, cold and warm; what the cause was, in two sentences George could read.

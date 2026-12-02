# 201: the move to the new sync, mended before George gives the word

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 34 block and record, the
Round 38 record, the Round 39 block), then `dev/SUPERVISOR.md` section 3 (every rule on the engine, the mirror and
the move: "two reviewers before any change to how a store moves", "rows of a task that share an id are never merged
on the mirror", "the way back has an order"), `dev/SYNC-ENGINE.md` whole, `dev/briefs/ROUND-34.md` with briefs 167,
171 and 172, and the two reviews that found these, in the notes folder
(`round-39/reviews-1.0/move-lose-data.md` and `move-runbook.md`: read both whole; they have every line). Then the
code: every file under `HITList/Services/SyncEngine/` whose name begins `SyncEngineAutoMove`, `SyncEngineRollout`,
`SyncEngineMove`, `SyncEngineSwitch`, `SyncEngineHost`, `SyncEngine+Move.swift`, `Deduplicator.swift`,
`LocalCacheReset.swift`, and their tests.

George's friends still sync through SwiftData's CloudKit mirror. Since 0.9.16 every device can move itself to the
app's own engine, and starts when he makes one `HLRollout` record. He means to make it this week. The move's code
has not changed since it was reviewed twice in round 34; two fresh reviews of the released build, one told to lose a
tester's data and one holding the written procedure to the code, found the faults below. **This brief changes how a
store moves.** By the project's rule it is read afterwards by a reviewer whose only job is to lose a tester's data
and by a second who reads the finished code line by line, and nothing here ships without both. Change the least
that mends each item. Where you are not sure a change is safe, do not make it: write what you found and stop.

## What to mend (most serious first)

1. **The move never merges same-id rows while the mirror is running** (lose-data 1). The move's step 2
   (`SyncEngine+Move.swift`, `Deduplicator.mergeSharedIDs` on the mirror's own context) breaks the project's own
   rule: two devices of one account can each delete "the other" row of a tie and the task is gone everywhere. The
   engine already runs the same merge, with the mirror off, before it reads anything. Take the mirror-side merge out
   of the move (or run it only where there is no mirror), prove with a test that a store holding a same-id pair
   moves with both rows intact and that the engine's own merge then settles it identically on two simulated devices
   (core's `SyncSimulation`), and say what else relied on that step having run.
2. **A pause reaches a device that is still waiting** (lose-data 3, runbook F2): a process that heard "go" and waits
   for its mirror must ask again before it moves when its answer is older than the half hour the code already uses;
   a "wait" then stops it. A written move still finishes, as now (say so in words George can repeat).
3. **A Mac left open hears the word** (runbook F3): on the Mac the scene stays "active" when the app is left, so
   coming forward never reaches the move's runner. Wire the runner to the app's own activation there, as the Stream
   inbox already is, with the same half-hour floor. Prove it with the runner's tests; say what could not be proven
   without a Mac on the mirror.
4. **Reset local cache is not offered while iCloud does not yet hold the device's tasks** (lose-data 2): on the new
   sync, until the first fetch is done, nothing waits to be sent and there is no hold, the row is off or its question
   says how many items have not reached iCloud. This is Settings, not the move; it is here because it is the one
   tap that empties a just-moved single-device friend.
5. **A change of Apple Account between the move being written and the first launch on the new sync** (lose-data 4):
   the move remembers which account it was written under; a first engine start that finds another account treats it
   as an account change (back up, set aside, hold) and never sends one person's tasks into another's iCloud. Read
   how the engine and the mirror each handle an account change before choosing where this lives, and if the
   smallest safe mend is a hold with a sentence, do that.
6. **The words a waiting device shows say what waiting costs** (lose-data 5): "Until then, what you change here
   doesn't reach your other devices" beside "Waiting to join the new sync…", in the app's plain voice. And the log
   line of a move made after seven days names its count even when no comparison ran (lose-data 6).
7. **Comments and words that are no longer true** in these files (runbook F8: the row that reads "you have not
   given the word" when a record exists for a later build; the comment that lists "the type not yet deployed" under
   unknown; the comments that still name Settings → iCloud and the environment row).

## What you may not change

- Anything else about how a store moves, when it moves, what the record's fields mean, the engine's own merge, the
  transport, the ledger, the schema, the models. The record's security roles are in the CloudKit Console and are
  George's; the documents (`dev/`) are the supervisor's, who is correcting them from the same reviews.
- The emergency way back (lose-data 7, runbook F5) is not mended here: write in your report what a real one would
  take, as a brief somebody could start from.

## Ownership

`HITList/Services/SyncEngine/SyncEngineAutoMove*.swift`, `SyncEngineMove*.swift`, `SyncEngine+Move.swift`,
`SyncEngineRollout.swift` (words and the ask only), `SyncEngineSwitch.swift` (comments), `SyncEngineHost.swift` (item
5 if it lives there), `HITList/Services/LocalCacheReset.swift` and its Settings row, the two status sentences, one
line where the Mac's activation reaches the runner, and their tests. Nothing in `dev/`, `CHANGELOG.md`,
`WhatsNew.swift`. (This brief is the one exception this round to "nobody touches `Services/SyncEngine/`".)

## Done

- A failing test first for every item; green: core, Mac and iPhone suites, with every existing move, rollout and
  engine test untouched except where an item changes its rule on purpose (list each).
- The rehearsal the earlier rounds left (`dev/SYNC-ENGINE.md` section 14; `-syncEngineAutoMove YES` on Debug side
  stores with CloudKit off, as far as that goes without iCloud): say exactly what you ran and what cannot be run
  without iCloud's Development side, which only the supervisor may use.
- Your report: **anything that could lose, strand, double or fail to carry a tester's tasks, at the top**; each
  item as before and after, in words George could repeat to a friend; what a friend on 0.9.16 to 0.9.21 (without
  these mends) still risks, and so whether he should wait for every friend to have this build before making the
  record; the emergency way back's sketch; each choice of yours he might reverse; the table COMMON asks for.

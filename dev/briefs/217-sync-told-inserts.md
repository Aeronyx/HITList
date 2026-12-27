# 217: the sync engine is told which rows a save inserted

Read `dev/briefs/COMMON.md` first (its two sections at the top and the Round 41 block), all of `dev/SYNC-ENGINE.md`
that speaks of hints, M3, the deletion log and "whole compare", then
`HITList/Services/SyncEngine/SyncSaveHints.swift`, `SyncDeletionLog.swift`, `SwiftDataSyncStore.swift`, `SyncEngine.swift`
(who consumes a hint), core's `SyncCore`/`SyncHost`, and their tests.

`ROUND-39.md`, left open: "The sync engine is told "everything" by every save that inserts rows (188's measurement):
4,400 imported tasks cost about 88 whole compares; every task added by hand costs one. Take inserted keys at `willSave`,
as deletions are taken: a brief with two reviewers." George is about to live in HITList with some five thousand tasks,
so every task he adds reads the whole store, on his phone too.

## Build

1. **Find out why** an inserting save cannot name its rows at `didSave` today (temporary identifiers, an unreadable row,
   a context gone), with a test that shows it, before choosing the mend. If the brief's guess (take them at `willSave`)
   is wrong, do what is right and say so.
2. **A save that inserts rows hands the engine exactly those rows' keys**, with the updated and deleted ones as today.
   Every doubt stays "everything": a row whose id cannot be read, two rows of one key, a value of a shape not seen, a
   save nobody watched. Never a hint that names fewer rows than changed.
3. **Nothing else about sync changes**: not when a deletion is noted (M3), not what the engine does with a hint, not the
   mirror, not the ledger, not a record, not a schema. A device on the earlier sync does nothing new.
4. **The proof that matters is that nothing is ever missed**: a test that makes a few thousand random saves (inserts,
   edits, deletes, several contexts, a save inside a save, an insert deleted before it is saved, an insert whose id is
   set after insertion, a batch import, relationships to rows of the same save) and checks after each that the hint
   covers every row a whole compare finds different. Run it with several printed seeds.
5. **Measure** before and after on a store of 5,000 tasks (Release-like build if you can, say which): one task added by
   hand, 50 added in one save; the engine's reads and the milliseconds, on the main thread and off it.

## Yours, and not

Yours: `SyncSaveHints.swift`, a new file beside it if needed, its tests, and the smallest line in the file that owns
`willSave`. Not yours: anything else. No iCloud, no real store, no Release build of the app launched. If the right mend
is larger than this, stop and report: it does not go into 1.0.

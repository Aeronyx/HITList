# 226: break Claude's eleven tools (round 42)

You did not build this. Your job is to find how it can hurt what a person has in HITList before it goes to George, whose whole task list lives here
since today and who lets Claude Duet work on it by itself. Read `dev/briefs/COMMON.md`, `dev/briefs/ROUND-42.md` (the contract), `222-connector-tools.md`, then the code:
`HITListCore/Sources/HITListCore/Claude*.swift`, `HITList/Services/Claude/ClaudeToolHandler*.swift`, `ClaudeDeletedTasks.swift`, `ClaudeExport.swift`, `ClaudeSettings.swift`,
and what they call in `TaskActions`, `Flipboard`, `SnapshotBuilder`, `Deduplicator`.

## What to go after

1. **Something lost or changed that nobody asked for.** Take every kind of task (repeating with every kind of rule, with a time and without, a switch on a board and off, one that takes several flips, with a
   deadline, a reminder of each kind, a place, sub-tasks, a long description, completed, from an import, a sub-task) and every field of `update_tasks`, alone and together: compare the whole record before and after
   (a snapshot), not only what the answer says. Put `previous` back: is it the same task again? Complete and reopen, delete and restore: the same?
2. **What the other devices make of it.** Every write goes out by sync, on HITList's own engine (George) and on the mirror (friends). Are the stamps such that an older edit elsewhere doesn't win and a newer one isn't
   overwritten? Does a restored task live on a device that has deleted it, with its sub-tasks, labels and board, and not come back twice? The tests of the sync engine have two devices and a pretend iCloud: use them.
3. **What is hidden.** Under both rules: every way a hidden task, sub-task, Group, label, filter or board can be learned of or touched, straight or by inference: errors, counts, positions, names that are "taken",
   `not_seen_before`, ids guessed, a hidden parent, a rename or a delete of the very labels the rule goes by, a label in another case or with other hyphens, a filter query that names one, `completed: any`, the copy for the
   relay, restoring what was hidden since.
4. **A batch.** Fifty at once, some wrong; one task twice; a task and its sub-task; two that contradict; a Group made by the first and used by the second; a save that fails in the middle. Is what the answer says what
   the store has, item by item?
5. **Time.** `askedAt` hours or a day old (a change that waited), daylight saving, a week that starts on Sunday or Monday, a zone that changed, the last day of a month, "tomorrow" just before midnight.
6. **The person at work meanwhile.** They have the task open in the editor, are typing in it, dragging it, or have just ticked it; the Undo toast in the app after Claude completed one, or fifty; reminders and widgets after a
   change. And the main thread: with 400 open and 5,000 completed tasks, how long does each tool hold it, and could a person feel it?
7. **What went before.** The seven old tools for the helper of an older version and for "Ask HITList", and "Let Claude delete and organize" off: does everything they promised still hold?

`scripts/connector-e2e.sh` runs the whole chain on this Mac (`E2E_PORT=8860` or higher for you).

Prove each finding by running it. What you could not make happen is not a finding; say it apart, as a doubt.

## What you may change

Mend what you prove, in the files named above and their tests, each with a test that fails before and passes after. No `@Model` change. The words of the tools (`ClaudeTools.swift`, the answers) are being read by somebody else at the
same time (brief 227): change them only where they are untrue. Commit on your own branch.

## Rules

- Environment as in COMMON. A derived-data folder of your own (`build.noindex/` in your worktree), a store of your own (`TEST_RUNNER_HITLIST_STORE_SUFFIX=r226`; five tests want the plain name, leave those out).
- Never open or quit `/Applications/HITList.app`, never read the real store or `~/Library/Group Containers`, never call George's relay or look for its address or key. No window captures, no request to Anthropic, Todoist or Apple.
- The repository is public: no name, address, key, id or real task title in a file or a commit.
- Do not push, do not merge, do not touch another branch. Stop only what you started. No `sudo`, no `rm -rf`.
- Side by side with you: builders and reviewers use this Mac. Run independent tests at the same time, but don't fill it.

## Report

Your final message is the report (no file): what you broke, worst first, each with how to do it, what it would have meant for George, and what you did about it; what you tried that held; doubts; the commits and the tests you ran,
with their counts.

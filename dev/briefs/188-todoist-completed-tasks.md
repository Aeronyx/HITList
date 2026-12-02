# 188: the completed tasks come from Todoist too

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then `dev/briefs/187-todoist-whole-account.md` (the import as built in round 38; its numbered rules
are cited here as "187 rule N"), `dev/briefs/ROUND-38.md`, and whole: core's `TodoistAccount.swift`,
`TodoistAccountMapping.swift`, `TodoistDue.swift`, `TodoistPreviewWords.swift`; `HITList/Services/Import/*`;
`HITList/Views/Import/*`; `HITList/Models/Models.swift` (`TaskItem`: `isCompleted`, `completedAt`, `createdAt`);
`TaskActions.toggleCompletion`; core's `FlipboardSwitch.swift`.

George, 2026-12-02, having released 0.9.21 and imported his own account on his Mac ("quite successful"), pasted what
the preview said could not come:

> Filters not brought: - Assigned to me: assigned to: me (it asks about other people, and HITList is one person's)
> Completed tasks, left in Todoist: 4396 Favourites, left in Todoist: 5
>
> I would also like to import all of my completed tasks for bookkeeping's sake. Is this possible?

It is his real store, on his real devices, with iCloud on, and he lives in it from today. This import adds some 4,400
tasks to a store of a few hundred: what comes in wrong he keeps for good, and what comes in twice he cannot tidy by
hand.

## What is there now

0.9.21 reads the account once (`TodoistAPIClient`: a full sync, one incremental sync, the archived projects' listing),
counts completed tasks from `completed_info` (active projects only: that is his 4,396) and says "N completed tasks
stay in Todoist." His active tasks are in HITList, and the device's record (`TodoistImportLedger`) holds which
Todoist id became which task.

## Find out first (an hour at most), and write it down

From Todoist's live documentation (developer.todoist.com, the unified API v1; what you remember is from training):
how completed tasks are listed (by completion date, by due date), each one's parameters (how wide a window, how a
page is asked for, the largest page), what one entry holds (its ids, `completed_at`, `added_at`, due, labels,
priority, description, project, section, parent, deadline, duration, who it was assigned to, comments or not), **how
a repeating task's completions appear** (one entry per completion, or only the task), whether tasks completed in
archived or deleted projects appear, whether sub-tasks appear, and the request limits. Put the page addresses and
what each settled in `round-39/188/FINDINGS.md` in the notes folder and at the top of your report. Where the
documentation leaves a question open, say so: only George's own read answers it, and the preview must then say what
it found rather than assume.

## What to build

### The read

1. **Only when asked.** The preview's line about completed tasks becomes a switch, **Bring completed tasks**, with
   Todoist's count beside it, off by default. With it off, the plan, the preview's words and the import are 0.9.21's
   exactly (a test compares the plan for the bundled fixture before and after your change).
2. Switching it on reads the completed listing with the token the card still holds in memory: the same client rules as
   187 rules 2 and 3 (only `api.todoist.com`, HTTPS, no redirect followed, an ephemeral session, the token in no log
   line, no error's text and no file; lenient decoding, an entry that will not decode counted and named). It walks
   back in the widest windows the documentation allows to the account's first day, page by page. The card shows that
   it is reading and how far ("1,400 read so far"), and Cancel stops it at once.
3. **Being told to wait** (429): wait as `Retry-After` says when that is short (you decide the limit, and say it);
   otherwise stop with what was read. A stopped or failed read may still be imported, since a later run brings the
   rest, and the preview says in one sentence that it is partial and why. A ceiling on entries (some 50,000) so a
   wrong loop cannot run for ever.

### The mapping (pure, in core, a test named for each rule)

4. **One entry, one completed task**: `isCompleted`, `completedAt` Todoist's moment exactly, created when Todoist
   says it was added (as the active import does: read what it does and do the same). Title, description, priority,
   labels, deadline, duration and assignee by 187 rule 7's own functions, not copies of them.
5. **Its date.** A task that did not repeat keeps Todoist's due date exactly (187 rule 5). **One completion of a
   repeating task has no due date and no repeat**: Todoist does not say which occurrence it was, and the day it was
   completed is its record. No completed task this import makes ever repeats (a test over the whole plan).
6. **Its Group**: the Group its project has here, by the same naming the active import uses. The Inbox project: no
   Group. A project that is archived or deleted in Todoist, or that has no Group here: no Group, and "Was in: <the
   project's name>" as the first line of its notes when the name is known. **This import makes no Group.**
7. **Its labels**: the labels that exist here. A label name that is no label here is not made; the names go in one
   line of the notes ("Labels in Todoist: errands, waiting"). Read `FlipboardSwitch` and say in your report what a
   completed task wearing the `flipboard` label would be; make sure a completed import is never a switch.
8. **Sub-tasks**: every entry is a task of its own. One that had a parent says "Under: <the parent's title>" first in
   its notes when the parent is known. No checklist line is built.
9. **Sections**: 187's rule and the preview's switch, where the section still exists; otherwise nothing.
10. **Comments**: as 187 rule 11 if the listing carries them. If they cost a request per task they stay in Todoist
    and the preview says so in one line: never thousands of requests.
11. **This import only adds.** No task, Group, label or filter already in the store is changed by it: a test imports
    completed entries into a store that holds the fixture's active import and compares every earlier row field for
    field, `updatedAt` included.

### Nothing twice

12. The record of ids learns what makes a completion unique (the documentation decides: the entry's own id, or the
    task's id with its moment), so connecting again brings only completions not brought before. **A repeating task
    that is open here and its past completions are different things**: the open task's id in the record must not
    hide its completions, and the completions must not touch the open task.
13. A task that did not repeat, was brought open in an earlier run and is completed in Todoist now: already here (it
    is not brought again as a completed copy), whatever it is here now, deleted included (187's rule).
14. **With no record** (another device, a reinstall, a restored backup): an entry is already here when a completed
    task with the same title and the same completion moment, to the second, is in the store. Skipped and counted.
    Prove it: import on one store, delete the record file, import again, and nothing is added.
15. Two entries of one read that are the same completion (a page boundary served twice) are one.

### The preview and the card

16. After the read the preview says, each in one plain line: how many completed tasks will come; how many of them are
    completions of tasks that repeat; how many come without a Group; how many are already here; comments staying, if
    they do; entries that could not be read; and, where the number read differs from Todoist's count, one line that
    says why that can be (the count covers active projects) without calling it an error. "Copy what can't come
    across" carries the new lines.
17. A person who imported before (George) connects, sees his active tasks all "already here", switches completed
    tasks on, and Import brings only those: the button works with nothing else new. A first import with the switch
    on brings both in one run.
18. Custom controls only (`HITList/Support/DesignSystem/README.md`), the floors (12 pt from text to a card's border,
    8 pt label to control, 6 pt between controls), on an iPhone 16 and on the Mac.

### The write, at this size

19. **The write path stays the reviewed one**: the named backup first, batches, the receipt before each save, the
    record after it, Undo one run at a time, a stop part-way leaving Undo exact for what was saved. A run's receipt
    says how many completed tasks it brought, and Undo takes back exactly those.
20. **Measure a run of 5,000 completed entries** (a generated account in a test helper, not bundled) on the Mac and on
    an iPhone 16 simulator, on a store that already holds the fixture's active import: how long, the peak memory, how
    many saves, how many times the reminder planner, the widgets' snapshot and anything else that follows a save
    ran, and whether the card's progress moves and a tap is answered while it runs. Mend what the numbers ask for
    inside the import (a larger batch for completed entries is allowed if a stop part-way still leaves Undo exact;
    planning reminders once at the end is 187 rule 14 already). Then the same for Undo of that run.
21. **Sync is not yours to change** (nothing under `Services/Sync*`, `Services/SyncEngine/` or core's `Sync/`). Read
    how each engine sends new rows (`dev/SYNC-ENGINE.md`, the engine's send path, the mirror) and write in your
    report what 4,400 new tasks ask of it: how many batches, what the bolt shows meanwhile (George's rule: it changes
    only for a pending problem or a resync after time away), what the other device does. If you find a limit, a
    timeout or a walk that grows with the square of the store, it goes at the top of your report with the lines.

### The fixture

22. `-todoistAPIFixture` grows a completed listing served by the stub in several windows and pages: a repeating task
    with five completions that is also open in the account; a task brought open before and completed since; a
    completed sub-task of an open parent and one of a completed parent; an entry in an archived project and one in a
    deleted project; an entry with a label that is gone; a timed due in a zone other than the device's; an entry
    that will not decode; the same entry on two pages. No real person's tasks.

Decide what this brief does not say the way rounds 27, 32 and 38 already decided it, and list each such choice in your
report as George's to reverse. Where a rule here turns out wrong against Todoist's documentation, follow the
documentation, say so first in your report, and keep the principle: exact moments, nothing twice, nothing already
here changed, everything undoable.

## What you may not change

- The models and the schema. `Services/Sync*`, `Services/SyncEngine/`, `NotificationScheduler`, `TaskActions`.
- Any list or screen outside the import's card: brief 193 measures the lists on a store this size and owns their
  speed. If the Completed list or anything else is slow with your 5,000, say so with the number; do not mend it.
- Core's quick-add parser and `TaskOrdering` (brief 194 is in the ordering).
- `docs/` (the privacy page already names this connection).

## Ownership

Core's `Todoist*.swift` (and new ones of the same prefix) and their tests; `HITList/Services/Import/**`;
`HITList/Views/Import/**`; the Todoist rows and their state in `HITList/Views/Settings/DataSettingsGroups.swift`; app
tests and the UI class of the same prefix; the fixtures. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first, a test for every numbered rule, then green: core, Mac and iPhone suites; your UI class and the
  existing import's to their last test.
- The fixture run on a side store on the Mac and on an iPhone 16 simulator: connect, switch completed tasks on,
  import, look at the Completed list, a Group, search and one task's card; connect again (nothing new); Undo; and the
  run of 5,000 with its numbers.
- Pictures in `round-39/188/` in the notes folder, dark, an iPhone 16 simulator and the Mac: the switch off and on,
  the read in progress, the preview's new lines, the import running, the result, the Completed list afterwards.
- Your report: FINDINGS first; anything that could lose, double or change a person's tasks at the top; what a person
  will see and do, in words George could paste into release notes; **what of his completed tasks still does not come
  across, as a list he can read in a minute**; what only his own read can settle; the numbers of item 20; item 21's
  account of sync; each choice of yours he might reverse; the table COMMON asks for.

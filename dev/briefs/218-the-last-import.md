# 218: George's last import from Todoist

Read `dev/briefs/COMMON.md` first (its two sections at the top and the Round 41 block), then briefs 187 and 188, the
parts of `ROUND-38.md` and `ROUND-39.md` about the import, `HITList/Services/Import/**`, core's `Todoist*.swift`,
`HITList/Views/Import/**` and their tests.

George, 2026-12-26: "I will officially migrate my tasks over for the final time and begin using HITList as my primary
todolist app." He imported his Todoist on 2026-12-02 (0.9.21), perhaps his completed tasks since, and has lived in
Todoist for the three weeks after it. So in Todoist many of those tasks are now completed, moved, renamed, re-dated,
deleted, given sub-tasks; repeats have rolled on; new Groups and labels exist. HITList holds them as they were on
2 December, some touched there while he tried it. The importer brings "only what is new in Todoist" (the ledger).

**What he needs: after tomorrow's import, HITList's open tasks are his Todoist's open tasks, once each, as they are in
Todoist tomorrow, and nothing he made in HITList itself is lost.**

## First, find out (report this to the supervisor before building anything)

1. With fixtures and the stubbed API only, rehearse it: import a made-up account as of day 0 (with 0.9.21's ledger if it
   differs: the 0.9.21 tag's code says), change that account as three weeks do, import again. A table: for each kind of
   change, what HITList holds afterwards and what it should.
2. The same after Undo of the first import, as he would press it: is Undo still offered three weeks and several
   launches and updates later, on the Mac; does it take everything the first import made, on both devices; what does it
   keep and why; what happens to tasks he completed, edited or added sub-tasks to in HITList; to Groups, labels and
   filters; to completed tasks brought by 0.9.23; to reminders and notifications; to Flipboard switches he made from
   imported tasks. Then import again: is it right, once each?
3. How long each step takes with 400 open and 5,000 completed tasks, and what the sync does under it.
4. Your recommendation: the exact steps he should take tomorrow with 0.9.23 as it is, and whether the app should offer
   something better for this.

## Then build (after the supervisor answers)

The smallest thing that makes the final import right for him and safe for a friend who does the same, most likely a
choice on the import card when an earlier import is found: "Only what's new" (as now) or "Bring everything up to date"
/ "Start over from Todoist", said in plain words with what will happen to each kind of task before anything is written,
the automatic backup first, and Undo after. Nothing he made in HITList is removed or overwritten without being named
and asked about.

## Rules

**No real account, no token, no request to todoist.com, ever**: fixtures and the stubbed `URLProtocol`. A Todoist
connector among your tools changes nothing. No real store. Yours: `Services/Import/**`, core's `Todoist*.swift`,
`Views/Import/**`, their tests. Not yours: everything else.

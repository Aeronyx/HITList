# 199: Shared Tasks, before two strangers use it

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then the review that found these, in the notes folder (`round-39/reviews-1.0/shared-tasks.md`: read
it whole, it has every line and a ten-minute script for two people), `HITList/Services/Sharing/` whole, the Shared
views (`grep -rl "Shared" HITList/Views`), and the brief that built the feature (`dev/briefs/51-*.md`).

Shared Tasks is one list two or more people share through CloudKit sharing, in a container and engine of its own. It
has only ever been proven with one iCloud account. 1.0 goes to the App Store this week, where strangers will share
lists for the first time. A review by reading found the identity and database plumbing right and the faults in
what a person is never told: an edit that never reaches the other person, a list only one person sees. Nobody here
has a second account: everything you build is proved with the store's and the engine's own tests and fakes, and
what only two real accounts can show goes in your report as steps for George and a friend.

## What to mend (the review's numbers)

1. **A save that fails is neither lost nor hidden** (review 1). A failed save that the engine will not retry by
   itself is queued again where retrying can succeed (the owner out of iCloud storage; say which other errors) and
   its line stays on screen until a later save of that record succeeds: `setBusy(false)` must not clear it. The
   storage sentence is worded for whoever reads it ("Your iCloud storage is full" for the owner). A row whose change
   has not reached iCloud says so where the person looks, in the plain voice the app uses. Read Apple's
   documentation for `CKSyncEngine`'s failed-save handling before deciding what is queued again, and quote it.
2. **A new shared task goes where the other person will see it** (review 3). Joining a list makes it the list new
   shared tasks go to; among lists, one with other people is preferred over "Only you"; and no list is created for a
   new task while the first fetch has not finished.
3. **The second device is told** (review 2, the small part): the off screen and the invitation card say that Shared
   Tasks is switched on per device; "Invite People…" is not offered before the first fetch has finished, so a second
   device cannot make a duplicate list by accident. The switch itself stays per device this round (say in your
   report what following the account would take).
4. **An invitation is for the people named** (review 5): the share allows specified recipients only, so a forwarded
   link does not let a stranger in with write access. Say what the system's sheet then shows and whether an existing
   share made under the old option needs anything.
5. **Leaving takes your name and picture with you** (review 6): the leaver's own member record is deleted, and sent,
   before the share is left.
6. **Signed out says "sign in"** (review 8): quick add and the move show the sign-in sentence when there is no
   account, not "still connecting".
7. **A list deleted on one device does not come back from another** (review 4): the zone is made again only for a
   list that has never been saved; otherwise the deletion is applied. This one a single account with two devices can
   show: prove it with the store's fakes and say how George could see it.
8. **An account change does not wipe a change that was never sent** (review 7): refuse, or keep the unsent changes
   aside, and say which you chose and why.

## What you may not change

- The record types and fields (the schema is deployed; no new field), the container, the models of a person's own
  tasks, `Services/Sync*`, `Services/SyncEngine/`, `TaskActions` beyond the shared-task sentences of item 6.
- Whether Shared Tasks is on by default (it is off) and the word "preview" where the app uses it.

## Ownership

`HITList/Services/Sharing/**`, the Shared views and their sheet, their tests. Nothing in `dev/`, `CHANGELOG.md`,
`WhatsNew.swift`.

## Done

- Failing tests first, a test for each item; green: core, Mac and iPhone suites; the Shared UI classes to their last
  test.
- Pictures in `round-39/199/` in the notes folder, dark, an iPhone 16 simulator and the Mac: each new sentence where
  it shows (the floors: 12 pt from text to a card's border, 8 pt label to control, 6 pt between controls).
- Your report: anything that could lose or hide a shared task at the top; what a person will see, in words George
  could paste into release notes; the review's ten-minute script, corrected for what you changed; what only two real
  accounts can show; each choice of yours he might reverse; the table COMMON asks for. A reviewer told to lose a
  shared task will read it.

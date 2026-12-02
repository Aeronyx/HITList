# 187: Todoist, the whole account: a second way in that carries what the files cannot

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block, the Round 37
record), then `dev/briefs/137-*.md` (the import as built in round 27) and round 32's review of it
(`dev/briefs/ROUND-32.md`, finding 151 B5 and the brief that mended it), `HITList/Support/DesignSystem/README.md`,
and whole: core's `TodoistReader.swift`, `TodoistDates.swift`, `TodoistMapping.swift`;
`HITList/Services/Import/*`; `HITList/Views/Import/TodoistImportCard.swift`; the Todoist rows of
`HITList/Views/Settings/DataSettingsGroups.swift`; `HITList/Models/Models.swift`; core's `DayAnchor.swift`,
`RecurrenceRule.swift`, `FilterQuery.swift` and `FilterSyntax.swift`; `NotificationPlan.swift`.

George, 2026-12-01, having released 0.9.20:

> I want to import my Todoist tasks over into HITList before we release 1.0 later this week so I can really start
> using the app to ensure it's ready for release. Try to capture as much as my Todoist as possible while also piping
> it correctly into HITList.

This is the build he moves his real task system into, on his real devices, with iCloud on. It is the highest-stakes
brief of the round: what comes in wrong, he lives with; what is left behind, he does not know to miss.

## What is there now, and what it cannot carry

Round 27's import reads Todoist's own files (a backup ZIP or a project's CSV), plans (`TodoistMapping.plan`), shows
the plan (`TodoistImportCard`), and only then writes: a local backup first, batches of fifty, a receipt on the
device, Undo last import. That path was reviewed in round 32 and stays the path. The files, though, leave out:

1. **the day a repeating task is next due.** The CSV holds the words ("every 2 weeks", "every 3 months") and not
   the date, so a repeat comes in counted from today instead of on the day Todoist has it;
2. reminders;
3. saved filters;
4. the colours and order of projects and labels, and labels no task wears yet;
5. projects inside projects (a backup's file names are flat) and which projects are archived;
6. when a comment was written, and its attachment's link.

## What to build

A second way in, beside the files: **the person pastes their Todoist API token and HITList reads the account from
Todoist itself**, once, and makes the same kind of plan for the same preview, import, receipt and undo.

### The connection

1. Todoist's current API (the unified v1; its sync endpoint returns projects, sections, items, labels, filters,
   reminders, notes and the user in one read). **Read the live documentation before writing a type**
   (developer.todoist.com): what you remember is from training, and Todoist retired its older APIs in early 2026.
   Put the page addresses you relied on in your report.
2. **The token**: pasted or typed into a secure field. It goes only to `api.todoist.com`, over HTTPS, in the
   Authorization header, for a read. It lives in memory while the card is open and is written nowhere: not the
   Keychain, not settings, not the receipt, not a log line, not an error's text. HITList never writes to Todoist.
   A test greps what the client logs and what the receipt holds.
3. **Reading is lenient and says what it could not read**: unknown fields are passed over, a missing optional field
   is not an error, an item that will not decode is counted and named by kind in the preview ("2 reminders could not
   be read") and does not stop the rest. Wrong token, no network, too many requests, a server error and an answer
   that is not Todoist's each have one plain sentence.
4. **No session here ever reaches Todoist**: no token exists on this Mac for you, and you never ask for one, sign in
   anywhere or send a request to `todoist.com`. Reading its public documentation is fine. Everything is proved with a
   fixture you write from the documented shapes (no real person's tasks) and a stubbed `URLProtocol`.

### The mapping (pure, in core, a test named for each rule)

5. **A due date is Todoist's date, exactly.** `due.date` decides the day and the time: a day alone is an all-day task
   on that day (made as `TaskActions.create` makes one: read `DayAnchor`); a floating time is that wall-clock time
   here; a time with a zone is that moment. The words (`due.string`) decide only the repeat, through
   `TodoistDateReader`, whose notes for "every!" and "until" stay. A repeat whose words cannot be read comes in on its
   date, not repeating, with the words as the first line of its notes and a line in the preview; so does every
   repeat in a language other than English. A repeat whose date is not where its words would put it (he postponed
   one occurrence) keeps Todoist's date and its rule. Overdue stays overdue.
6. **Projects become Groups** in Todoist's order with the nearest colour of HITList's own palette (`Color.palette`;
   a table from Todoist's colour names, tested). The Inbox project is HITList's Inbox. A project inside a project is
   a Group of its own name, or "Parent / Child" when its own name alone would collide with another project's.
   Archived projects stay in Todoist and are counted in the preview. An existing Group of the same name is used, as
   now, and its colour and place are left alone.
7. **Tasks**: content, description, priority (the API's 4 is p1), labels (from the item's own list now, not from
   `@words` in the title: a title that contains "@" keeps it), order (`child_order`), deadline, duration (a note, as
   now), who it is assigned to when not the person (a note, as now), the section (a label, or a note, by the
   preview's switch, as now). Sub-tasks as now: a checklist line when it has nothing of its own (a reminder now
   counts as its own), otherwise a task with "Under:". Completed items are not brought, and the preview says so.
   A title or notes longer than HITList keeps (`TaskLimits`) is shortened as now, and the preview counts how many.
8. **Reminders**: HITList holds, for one task, one reminder a number of minutes before its time
   (`reminderOffsetMinutes`, only with a due time) and one at a moment of its own (`reminderDate`). Of Todoist's:
   the first relative one becomes the offset; the first absolute one still to come becomes the moment; one already
   past is dropped; a place becomes `locationName` when the task has none; every other one is a line in the notes
   in plain words ("Also reminded in Todoist: 1 day before"). Read `NotificationPlan` for what a timed task with no
   reminder of its own does in HITList, and what Todoist's automatic reminder setting (in the user's settings) means
   for the same task there; where the two differ say so in the preview in one line rather than inventing a field.
9. **Labels**: every personal label comes with its nearest palette colour, worn or not; a label that exists keeps its
   own. HITList's own `flipboard` label makes a task a switch: if the account has a label of that name, the preview
   says what it will do.
10. **Filters become saved filters** where HITList's language says the same thing. Read `FilterSyntax.swift` and
    Todoist's filter documentation side by side and write the translation as a table with a test per row: project
    names follow item 6's renaming; a project with its sub-projects (`##`) becomes the Groups joined with "|"; a
    section (`/`) becomes its label when sections are labels; what HITList cannot say (several lists in one filter
    with a comma, "assigned to", "search:", wildcards, anything else you find) makes the whole filter one HITList
    does not bring: it is listed in the preview with its name, and never half-translated. A translated filter is
    parsed by `FilterQuery` before it is planned; one that will not parse is not brought. A saved filter of the same
    name and query already here is skipped.
11. **Comments** come in the notes in order, each with its day ("12 Nov: …"), an attachment as its name and link.

### Twice, and back

12. **Nothing comes in twice.** As now, an open task of the same title in the same Group is skipped. And the device
    keeps which Todoist ids it has brought (beside the receipt, not synced, per store), so connecting again brings
    only what is new in Todoist since, even where he has renamed, moved or completed what came before. The preview
    says how many are already here.
13. **Undo last import takes back everything that run made** and nothing else: tasks, checklist lines, Groups and
    labels as now (kept when they hold something of the person's own by then), saved filters it made (kept, and
    counted, when edited since), and the ids it remembered for that run. A receipt written by 0.9.11 to 0.9.20 still
    reads (a test with one saved from this tree before your change).
14. **The write path stays the reviewed one**: backup first (`backUpFirst`), batches, the receipt after each batch, a
    stop part-way leaves Undo for what was saved and rolls back the batch in hand. Reminders are planned once, at
    the end. Saves are ordinary saves: nothing under `Services/Sync*` or `Services/SyncEngine` is opened for writing,
    and no model changes.

### The card

15. Settings → iCloud & data → **Import from Todoist…** offers the two ways in: with a token (first), or a backup
    file (as now). The token's card says in one line where the token is (Todoist on the web → Settings →
    Integrations → Developer), has the secure field and one button; then the preview as now with the new lines
    (filters brought and not, reminders, archived projects left, repeats not read, what is already here). A way to
    copy the preview's list of what could not be carried (the unread repeats' words, the filters' names and
    queries, the counts; no token) so he can paste it to the supervisor. Custom controls only (the README), the
    floors, on an iPhone 16 and on the Mac.
16. **A fixture run**, as the files have (`-todoistImportFixture`): a launch argument that opens the card on a
    bundled JSON account so the supervisor, the UI test and the pictures need no network. The fixture exercises
    every rule above (some sixty items, three levels of projects, every kind of reminder and due date, filters that
    translate and that do not).

Decide what this brief does not say the way round 27 and round 32 already decided it, and list each such choice in
your report as George's to reverse. Where a rule here turns out wrong against Todoist's documentation, follow the
documentation, say so first in your report, and keep the principle: exact dates, nothing twice, nothing silently
dropped, everything undoable.

## What you may not change

- The models and the schema (no new field: the receipt and the ids live in files beside the store).
- `Services/Sync*`, `Services/SyncEngine/`, `NotificationScheduler` and `TaskActions` (call them; a helper of your
  own goes in `Services/Import/`).
- Core's quick-add parser (brief 185 is in it this round): `TodoistDateReader` goes on calling it.
- `docs/` (the privacy page's sentence about this connection is the supervisor's).

## Ownership

Core's `Todoist*.swift` (the three, and new ones of the same prefix) and their tests; `HITList/Services/Import/**`;
`HITList/Views/Import/**`; the Todoist rows and their state in `HITList/Views/Settings/DataSettingsGroups.swift`
(and the Mac's data page if it lists them itself); app tests and a UI class of the same prefix; the fixture (add it
to `project.yml` if the bundle needs it listed). Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first, a test for every numbered rule, then green: core, Mac and iPhone suites; your UI class and the
  existing import's to their last test.
- **Two dates proved the hard way**: a repeating task due on a day its words would not give from today; and a timed
  task in a zone other than the device's, read with the device in two different zones, across a daylight-saving
  change.
- An import of the fixture on a side store on the Mac and on an iPhone 16 simulator, looked at in the lists
  afterwards (Today, Upcoming, a Group, the saved filters, a task's card with its reminder), then undone, then
  imported twice in a row (the second brings nothing).
- Pictures in `round-38/187/` in the notes folder, dark: the two ways in, the token's card empty and with an error,
  the preview (scrolled through), the import running, the result, Undo's question; an iPhone 16 simulator and the
  Mac. Read each for the floors (12 pt from text to a card's border, 8 pt label to chip, 6 pt between controls).
- Your report: what a person will see and do, in words George could paste into release notes; the documentation
  pages you relied on; **what of a Todoist account still does not come across, as a list he can read in a minute**;
  each choice of yours he might reverse; the table COMMON asks for.

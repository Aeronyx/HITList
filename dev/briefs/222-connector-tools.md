# 222: the tools Claude has in HITList

Read `COMMON.md` (its two top sections, the Round 41 block and record), `ROUND-42.md` whole (the contract is there), brief 216's
sentences on @private and @claude, then `HITListCore`'s `ClaudeTools`, `ClaudeAccess`, `MCPServer`, `MCPToolResult`, `ClaudeWire`,
`HITList/Services/Claude/**`, `TaskActions`, `SnapshotBuilder`, `FlipboardRules`, the editors of Groups, labels, filters and
Switchboards, and the tests of all of these.

**Give Claude everything a person can do to tasks in the app, through the contract's eleven tools.** The same tools serve the
connector on the Mac (Claude Desktop, Claude Code) and the new one of the Claude account. They run on the app's main context
through the app's own code: a rule the app has is never written a second time.

## What to build

1. `ClaudeTools.all`: the eleven, with descriptions a model reads once and uses rightly. Narrow and true, as Anthropic's checklist
   wants (`https://claude.com/docs/connectors/building/review-criteria.md`): what it does, when, what comes back; never how Claude
   should behave beyond the tool. `readOnlyHint`, `destructiveHint`, titles. Keep `taskTextIsData`. `instructions` says in a few lines
   what a Group, a label, a filter, the Inbox, the Flipboard and Shared Tasks are here.
2. The handler for each. Every rule of 216 stands and reaches the new tools: a hidden task is "no task" everywhere, in a batch, as a
   parent, in a count, in a Group's or label's number, in what was deleted and can come back; a Group or label with only hidden
   tasks is never named. What Claude adds under "Only tasks with @claude" gets the label.
   - A batch checks each item before changing anything of it; each has its own answer, in order; one save for the batch where the app's
     code allows it. `isError` only when nothing worked. One `didWrite` for a call, not one for each task.
   - `due` takes quick add's phrases and ISO 8601 ("2026-12-28", "2026-12-28T15:00", with an offset too). An ISO time without one is
     the device's own clock. `title` is kept as it is: no date is read out of it.
   - `find_tasks` never reads five thousand completed tasks to list ten open ones: George has 4,774. Say in the report what each tool
     takes on `TaskActions.seedGrownStore(open: 600, completed: 4_800)`, in a Debug build.
   - Answers are compact JSON: no indentation, nothing said that is a default (priority 4, no labels, not completed), titles and
     dates first. A list says how many there are and how to get the next ones. Never over 140,000 characters.
   - `complete_tasks` on a repeat and on a switch does and says what it does today. `reopen_tasks` is the app's own way back.
   - `parent_id`: what the app allows (`canNest`, `makeSubtask`), and "none" where the app can make a sub-task a task again; if it
     cannot, say so in the answer.
   - `delete_tasks` keeps what it deletes (the task, its sub-tasks, labels, Group, dates, board) for 30 days on the device that did it,
     in the app's own Application Support, per store, never in the App Group; the answer holds the task in full. `restore_tasks`
     brings it back under its own ids, into its Group if that is still there. Shared Tasks stay out of reach of every tool.
   - `save_lists` and `delete_lists`: names, colours (the app's palette by name, or a hex, the nearest taken), order, a filter's query
     (checked; the parser's own words on a bad one), a board's cadence and reset. Names taken are refused as the app's editors refuse
     them. Deleting a Group sends its tasks to the Inbox, as the app says; the Flipboard's own label and Shared Tasks cannot be touched.
   - The last four ask `mayOrganize` (a closure or value the handler is given; `ClaudeSettings.mayOrganize`, a key of its own per store, false until set).
3. The seven old names still work when called (an old helper can outlive an update) and are not listed.
4. `MCPServer` speaks 2025-11-25 too.
5. The sync log has one line for each call that changed something: the tool, how many, ids; never a word of a task.

## Proof

Core and app tests for each tool under both rules, with hidden tasks, hidden parents, hidden Groups, both permissions, bad items in
the middle of a batch, repeats, switches, sub-tasks, ISO dates in another time zone, a store of George's size, and one that walks
every answer of every tool over the rule tests' hidden titles and finds none. Undo in the app still works after a change of Claude's.
The core and Mac suites whole, the iPhone's suite whole on a simulator of your own (delete it after).

Yours: `HITListCore`'s Claude and MCP files and new ones, `HITList/Services/Claude/ClaudeToolHandler*.swift` and new files beside it,
`ClaudeSettings.swift` (the one key), `ClaudeExport.swift`, their tests, `HITListMCP/`. Not yours: `ClaudeIntegration.swift`,
`ClaudeSettingsSection.swift`, `ClaudeConnector.swift` (but for passing `mayOrganize` in `live`), `ClaudeAsk*`, `Services/Inbox/**`, `docs/**`, `relay/**`,
`CHANGELOG.md`, `WhatsNew.swift`, `dev/**`. If a new file is added, run `xcodegen generate`.
Report: the eleven descriptions word for word, times, decisions George might reverse, what is left.

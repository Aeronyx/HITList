# 216: Claude Duet reaches HITList through a Shortcut, under the @private / @claude rule

Read `dev/briefs/COMMON.md` first (its two sections at the top and the Round 41 block), then
`HITList/Services/Claude/**`, `HITListCore/Sources/HITListCore/ClaudeAccess.swift`, `ClaudeTools.swift`,
`HITList/Services/Intents/**`, the Claude page of Settings (`ClaudeIntegration.Part`, and where the Mac and the iPhone
draw it), `HITListTests/ClaudeConnectorTests.swift`, `ClaudeGatingTests.swift` and the intents' tests.

George, 2026-12-26: "Please ensure HITList works with Duet seamlessly and that @private or @claude tasks still work
properly with Duet."

## What Duet can do (checked on this Mac against the installed app, Claude Duet, December 2026)

- Connectors come from the person's Claude account only. It does not start HITList's local server (`hitlist-mcp`), which
  is for Claude Desktop and Claude Code.
- On a Mac it can **run Shortcuts the person chose for it**, from the Mac or from their phone. For each it knows only the
  name and whether it takes input. It passes plain text, at most **2,000 characters**; it waits about **45 seconds**; it
  gets back only text, numbers or true/false, and only from a shortcut that ends by giving an output. **A result that is
  long, or holds a link or anything like a code or a secret, is hidden whole.** The person is asked before every run and
  sees the shortcut's name and the input.
- It can also see and control an app's window when the person allows it. That shows it whatever is on the screen.

HITList's Shortcuts actions today (Add Task, Today's Tasks, Complete Task) know nothing of the Claude rule: a shortcut
made with them hands @private tasks over. They are the person's own actions and stay as they are.

## Build

1. **One Shortcuts action, "Ask HITList"** (your name for it if you find a better one; it must read well as the name of a
   shortcut Claude sees, e.g. "Ask HITList"): one optional text parameter (the request), returns text, never opens the
   app, runs on the Mac and the iPhone. It is an `AppShortcut` tile too if the ten-tile limit and the Siri phrases'
   tests allow it with no phrase that shadows another; if not, leave the tile out and say so.
2. **The request is plain words**, because the person reads it on Duet's card before allowing it. In core, a pure parser
   and a pure reply writer, both tested without the app:
   - nothing, or "help": what can be asked, in a few lines, each an example, and today's list.
   - "today", "overdue", "inbox", "upcoming", or any filter the connector's `list_tasks` takes ("p1 & #Work").
   - "find dentist".
   - "add Buy milk tomorrow 5pm #Home" (quick-add words, through the connector's own add).
   - "done Buy milk" (or "complete …"): by the task's title, or its number in the last list.
   - "show Buy milk": one task in full. "move Buy milk to friday 5pm" and "rename …" only if the connector's
     `update_task` carries them with no new write path. Nothing deletes.
   A title that matches several visible tasks changes none: the reply names them with their dates. A number means the
   last list given, kept by task id for an hour in the app group's settings under the store's suffix, and is refused
   once stale rather than guessed.
3. **It goes through `ClaudeToolHandler`**, with `ClaudeSettings().rule` read at each call: the same rule, the same
   writes, the same sync log ("via": "claude", and a field that says it came by the Shortcut), the same Undo toast on a
   completion. A hidden task is never listed, counted, named, matched, completed or hinted at; "done" on a @private
   task's exact title says what a title that never existed says. What Claude adds under "Only tasks with @claude" gets
   that label, as today.
4. **With Claude integration off** (the default) the action returns one sentence saying it is off and where to turn it
   on, and touches nothing. Off is off on the iPhone as well.
5. **The reply is short plain text Duet will not hide**: no ids, no links (a URL in a title or a description becomes
   "(link)"), nothing that looks like a code, a key or a password (mask it; decide the rule, write it down, test it
   with real-looking titles: a phone number, a flight, "wifi password is …", "code 482913", an order number, an ISBN),
   dates in words ("Fri Jan 2, 5:00 PM"), no more than about 1,500 characters: a longer list says how many more there
   are and how to ask for them.
6. **Settings → Claude says how** on the Mac, once the integration is on: a "Claude Duet" group with the steps in order,
   worded like the page's other groups and checked against the app: make a shortcut with HITList's action in Shortcuts
   (a button opens Shortcuts), its text the Shortcut Input; then in Duet, Settings → This Mac → Shortcuts, choose it.
   One plain sentence of truth: when Duet is allowed to see or control HITList's window it sees what is on the screen,
   @private tasks too. The iPhone's page: one line that Duet reaches HITList through the Mac. No developer words.
   Also correct any sentence on that page or in the confirmation that says or implies Claude has only the two apps.
7. Keep the choices, the labels, the default ("Only tasks with @claude") and every key as they are.

## Yours, and not

Yours: `Services/Claude/**`, new files in `Services/Intents/`, `HITListShortcuts.swift`, core's Claude files and new
core files, the Claude settings page, their tests. Not yours: `TaskActions`, the popouts, the toasts, the parser,
`Services/SyncEngine/**`, `Services/Import/**`, `dev/**`, `CHANGELOG.md`, `WhatsNew.swift`.

## Proof

Core tests for the parser, the writer and the masks. App tests for each verb under both rules, with hidden tasks,
hidden parents, a hidden Group, the switch off, two tasks of one title, a stale number, a repeating task, a Flipboard
switch; one test that walks every reply made over the rule tests' hidden titles and finds none of them. The three
suites green, each run as COMMON says. Run the action for real from `shortcuts` only if one already exists; make no
shortcut in George's Shortcuts app and open neither Duet nor the real HITList.

# Round 42: HITList as a connector of the Claude account (2026-12-27, afternoon)

## What George asked

After the last import from Todoist, on 1.0.0:

> I had no email forwarding or anything else fancy set up in Todoist. I may do so in the future in HITList, which is why I want
> Claude Duet to have a clean and seamless way of interacting fully with HITList just like it could with Todoist. […] I was hoping
> for a more official Connector/Integration like Todoist or Gmail has if possible, allowing it to create, manage, and move tasks
> around as needed (I've given my Duet it's own rules about how and when it is allowed to do this). Our current integration feels
> much weaker. Can you make it any better? It should have full capabilities inside HITList.

## What was found

- **Duet, claude.ai and Claude's phone apps take connectors from the Claude account only**: a remote MCP server at a public https
  address, added by its URL ("Add custom connector", in Duet itself too), with a sign-in. No review by Anthropic; every plan has
  it. Listed connectors and custom ones run on the same machinery. HITList's connector until now is a program on the Mac, which
  only Claude Desktop and Claude Code can start; Duet was left with a Shortcut.
- **HITList has no server, and its tasks live in the person's own iCloud and on their devices.** George has a small server of
  their own all the same: the ring's relay (a Cloudflare Worker), which both devices already hold a key to and which already
  wakes the iPhone (2.1 s, measured on 2026-11-23).
- The tools were few: no batch, no reopening, no sub-tasks, no deleting, no Groups, labels or filters.

## The design

```
Claude (Duet, phone, web, Desktop, Code) → the relay's /mcp ⇄ HITList on the Mac (a socket kept open)
                                                            ⇄ HITList on the iPhone (woken by a push)
```

**The relay knows nothing about tasks.** It signs Claude in, hands each request to HITList on one device, and hands back what
HITList said. HITList does the work with its own code, so what Claude can do is exactly what the app can do, and what is hidden
from Claude never leaves the device. When no device answers, changes wait on the relay until one does, and questions are answered
from a copy, if the person has asked for one to be kept.

| Brief | What | Who |
|---|---|---|
| 221 | The relay: sign-in, MCP, the devices' socket, waiting changes, the copy | builder |
| 222 | The tools: eleven, in batches, everything the app can do | builder |
| 223 | HITList's side: the socket, the wake-up, the copy, Settings, the words | supervisor |

## The contract (all three briefs build to this; a change to it is the supervisor's)

### Claude ⇄ relay

- MCP over Streamable HTTP at `POST /mcp`, stateless, one JSON answer (no SSE, no session id). `initialize`, `ping`, `tools/list`,
  `tools/call`; notifications get 202. Versions 2025-11-25, 2025-06-18, 2025-03-26. `GET` and `DELETE` get 405 once signed in.
- OAuth 2.1 with the relay as its own authorization server: RFC 9728 and RFC 8414 metadata, dynamic registration, S256 PKCE, one
  page that asks for the **code HITList shows**, rotating refresh tokens. Redirects go only to `https://claude.ai/…`,
  `https://claude.com/…` and a loopback address (Claude Code). Only hashes of tokens and codes are stored.

### Relay ⇄ HITList

Every request carries `Authorization: Bearer <inbox key>`, the key the ring's pages already keep.

- `GET /connector/status` → `{"address":"https://…/mcp","apps":[{"name","since","lastUsedAt"}],"devices":[{"device","platform",
  "connected","lastSeenAt","sees"}],"copy":{"asOf","characters"}|null,"waiting":0}` (dates ISO 8601).
- `POST /connector/code` → `{"code":"K7MP-2QXW","expiresAt":"…"}`: ten minutes, one use, a new one replaces the last.
- `POST /connector/disconnect` → `{"ok":true}`: every app signed out, what waits and the copy gone.
- `GET /connector/socket?device=<id>&platform=macOS|iOS|iPadOS` (upgrade to a WebSocket). Text frames of JSON with a `type`. The
  frame `ping` is answered `pong` without waking anything.

Device → relay:

| type | fields |
|---|---|
| `hello` | `protocol` (1), `app` ("1.0.1 (39)"), `definitions` (the hash of its tool definitions), `sees` (in words, what this device lets Claude see: only for the status, so HITList can say when two devices differ) |
| `definitions` | `hash`, `instructions`, `tools` (as `tools/list` gives them) |
| `take` | `id`: this device will do the call it was offered |
| `result` | `id`, `text`, `isError` |
| `copy` | `asOf`, `text`; `text` null takes the copy away |
| `bye` | nothing more is offered to this socket |

Relay → device:

| type | fields |
|---|---|
| `welcome` | `want`: `["definitions"]` when the relay lacks them or has an older app's |
| `offer` | `id`, `tool`, `arguments`, `askedAt` (when Claude asked, also for one that waited), `readOnly` |
| `go` | `id`: it is this device's; do it |
| `gone` | `id`: not any more; do nothing |

- **A change is done at most once.** A device does nothing before `go`, and the relay says `go` for a call once. A change whose
  device then falls silent is reported as "HITList may have done this: look before asking again", never offered to another.
  A question may be.
- **Claude sees its own changes.** The device that did the last change is asked first for ten minutes; then a Mac; then the one
  heard last. (Two devices agree only once iCloud has carried the change.)
- **Nobody connected**: every device with a push token is woken at once (the ring's register and key; the body gains `"claude":1`
  beside `"inbox":1`, so an older HITList takes it for the ring's), and the call waits up to 35 s for one; a question that the copy can
  answer, 12 s. A device that has been there since it was last woken is woken again at once; one that hasn't, after 20 s (review 224).
- **Still nobody**: a change is kept three days and Claude is told that it waits; a question is answered from the copy, with its
  moment, or with a plain sentence that HITList cannot be reached.
- What waited is offered first and in order when a device comes. How it ended is told to Claude with the next answer.

### The tools

Eleven. The first three only read.

| Tool | Arguments |
|---|---|
| `get_overview` | none: the moment, the time zone, counts, every Group, label, filter and Switchboard with ids |
| `find_tasks` | `filter` (HITList's filter language), `search`, `completed` ("open", "completed", "any"), `completed_from`, `completed_to`, `limit`, `offset` |
| `get_tasks` | `ids`: everything about them |
| `add_tasks` | `tasks`: each `text` (quick add) or `title` (kept as it is), and the fields below |
| `update_tasks` | `tasks`: each `id` and the fields to change |
| `complete_tasks` | `ids` |
| `reopen_tasks` | `ids` |
| `delete_tasks` | `ids` |
| `restore_tasks` | `ids` of tasks Claude deleted within 30 days |
| `save_lists` | `items`: each a `kind` ("group", "label", "filter", "switchboard"), an `id` to change one, and its fields |
| `delete_lists` | `items`: each `kind` and `id` |

Fields of a task: `title`, `description`, `due` (a phrase as quick add reads it, or ISO 8601), `deadline`, `priority`, `labels`,
`add_labels`, `remove_labels`, `group`, `parent_id`, `subtasks`, `reminder_minutes_before`, `reminder_at`, `location`,
`switchboard`, `flips`. At most 50 to a call; each gets its own answer; one that fails stops no other.

**Two permissions**, kept on each device: reading, adding, changing, completing and reopening come with Claude integration;
**"Let Claude delete and organize"** (off until switched on) covers the last four. All eleven are always listed; one that is
not allowed answers with where to allow it. Until 1.0.0 the page promised that Claude never deletes: nobody's update changes that
by itself.

**What is hidden stays hidden**: `ClaudeAccessRule` decides on the device, before anything is read, counted, changed or copied.

## Rules for all

- `COMMON.md`, its top sections and the Round 41 block hold, except: commits end `Co-Authored-By: Claude Opus 5.6
  <noreply@anthropic.com>`; nobody deploys, runs `setup.sh` for real, calls the real relay, or signs in to Cloudflare or Claude.
  `wrangler dev --local` only, on the ports your brief names.
- A test never waits by the clock alone (`EventLoop`, COMMON's Round 41 record).
- The repository is public: no address of George's relay, no key, no name.
- Refer to George as they.

---

# Record (2026-12-27, afternoon and evening)

## How it went

The contract first, then three pieces at once: the relay (221) and the tools (222) by Opus 5.6 builders in worktrees, HITList's side (223)
by the supervisor. Joined on `brief-223-connector-app` as they came, tried whole at once (`scripts/connector-e2e.sh`), then four briefs told to
break or use it: 224 the relay, 225 HITList's side, 226 what the tools do to data, 227 somebody who knew nothing but what the connector says and
had thirty requests to do.

## What was found on the way

- **Duet has "Add Custom Connector…"** on its Connections page, and takes connectors from the Claude account. A connector there is the same
  thing as a listed one; only the listing needs Anthropic's review, and a server for everybody.
- **A sign-in's way back to Claude can't be a redirect of the form**: Chrome holds a form's whole way on to the page's `form-action`, and Claude's
  callback goes on to `claude://`. It dropped it in silence, the code spent. The page refreshes itself instead.
- **Claude Code and Claude Desktop never give up a client id** a server has forgotten, and are stuck. So the relay's ids carry what was
  registered and nothing is kept.
- **A hidden Mac app answers.** The Debug app, launched hidden, held at background priority by App Nap: eight minutes, an answer within 0.4 s
  each time.
- **`simctl push` on iOS 27.2 hands a `content-available` push over as a plain background fetch**, without its payload (and refuses one with
  nothing to show). The delivery of the relay's wake-up can't be proved in a simulator.
- **iOS gives a push 30 seconds and then ends the app** (runningboardd's own words). What a wake-up does must fit, a cold launch included.
- **A phone that had just left was not woken**: it lingers 9 s after an answer, and the relay woke a device at most every 20 s.
- **The filter language said "HITList has no deadlines"**, and `no deadline` meant `no date`; and "this friday" on a Sunday was the one gone by. Both
  found by the trial of the tools, both mended for everybody.

## Reviews

Each found what its builder had not, and each fault was made to happen before it was mended.

**224, the relay** (410 checks in `test/connector.sh`, 390 before; a random run of 3,950 changes with 1,100 cut lines and 260 restarts did none
twice and lost none). Broken and mended: a phone that had answered and left was not woken again; a change that waited stayed behind a device
that was busy as it came; anybody who knew the address could keep the owner from signing in with a wrong code every two seconds; a double
click on Connect lost the sign-in; a question waited 35 s beside a copy that could answer it; sockets nobody hung up shut every device out.

**225, HITList's side.** Broken and mended: **a label's name took hold with every letter typed, so one backspace in "private" made a copy of every
@private task and sent it**; a farewell over a dead line had no end, and the app was not there again until it was started anew; a device that
keeps no copy took the other's away at each launch; a copy that was to go stayed when the relay couldn't be told; a relay that welcomes and
closes was asked every second for ever; a change whose answer is too long was said to have failed; the page asked the relay often while nobody
looked. What a push starts is over in 23 s.

**226, what the tools do to data.** Broken and mended: fifty tasks completed in one call were saved, and the lists drawn anew, fifty times (five
seconds with a store grown for years; a fifth of one now); a save that failed was "completed" all the same; deleting a Group, a label or a
Switchboard took the tasks hidden from Claude out of it, and nobody was told; a change that had waited was done over what the person had done
since; a restored task did not find its Group again by name; a hidden sub-task came back seen; `previous` was refused in two cases.

**227, used by somebody who knew nothing else**: thirty requests, most right at the first try; 28 things mended, first of them answers that said
"done" or gave an empty list and were not what was asked (a comma in a filter, a name that is on nothing, deadlines no list shows, a repeat
that counted on from a date gone by). **The second trial**, on the mended tools: "overdue & due before: oct 27", asked in December, is about next October and gave every late
task; the answer says now how a day without its year was read. Also since: `add_to_description`, a sort by priority, the day after a repeat that was moved, a word on a task
of the same title that is there already, and saved filters that follow a renamed Group or label, in the app too.

## Decided by the supervisor, George's to reverse

- **Deleting and organizing are a switch of their own**, off until switched on, on each device: up to 1.0.0 the page promised that Claude never
  deletes a task.
- **Shared Tasks stay out of Claude's reach**, reading too: other people see them.
- **The copy for while the devices sleep is off** until asked for: it lies on George's own Cloudflare account, without @private tasks.
- **A change that finds no device waits three days**, then is dropped and Claude hears so. What the person changed meanwhile stands.
- **A list that holds hidden tasks stays for those when Claude deletes it**, and Claude is not told why it is still there.
- **A code ends after a thousand wrong tries**, not five, and the page never closes: there are 282 billion codes, and a low number only let a
  stranger lock the owner out.
- **"This friday" is the coming one** where a task is given a date; a filter's is this week's.
- The seven tools of before still answer but are not listed.

## Proof on the merged tree

On the code as handed over (macOS 27.2.1, Xcode 27.2, iOS 27.2 simulators), none failed:

| What | Tests | Skipped |
|---|---|---|
| Core, `swift test` | 1,731 | 4 |
| The Mac's suite, in three parts of the supervisor's own: **not whole**, 290 tests of the sync engine were left out (see below) | 3,286 | 16 |
| The iPhone's suite, whole, on two simulators | 3,374 | 11 |
| The relay: `test.sh`, `test/connector.sh`, `test/upgrade.sh`, `test/setup-dry.sh` | 252, 410, 104, 21 checks | |
| `scripts/connector-e2e.sh`, with `AWAY=1 IDLE=75`: the real relay, HITList's real socket and tools, a pretend Claude | 45 checks | |

- **Fast enough**: half of 56 calls answered within 28 ms through the whole chain. On a store of 400 open and 4,800 completed tasks fifty tasks are completed in 41 ms.
- **The Debug app itself, hidden**, held at background priority by App Nap for eight minutes: an answer within 0.4 s each time.
- **The iPhone app itself, in a simulator**: answers in front, takes its leave as it goes, comes back and makes the change that had waited. What a push starts, from
  `handleWakePush` on, with the real socket: a question over in 9.2 s, the worst in 23.0 s.
- **Two trials by models that knew only what the connector says** (thirty requests, then twenty-one others): the second found one trap and a few silences, all mended
  since; there was no third.
- A Release build of each platform; nothing uploaded.

Not proven, because only George can: the relay on Cloudflare itself, the sign-in from Duet and claude.ai, Apple's delivery of the push that wakes the
iPhone (the ring's is proven, and is the same but for one word), the real iCloud beneath a change made in the background.

## The first release run, and what came of it (the same evening)

George ran `scripts/release.sh --version 1.0.1 --quick` at 20:40. It stopped after twenty minutes on one Mac test of 3,576,
`PickerTests.testReturnOnTheMacLeavesAWholeReminderAsTyped`: Return wrote "!1 hour before" where the list's first row is "!10 minutes before".

- **It was the app.** The test opens its window in the bottom left corner of the screen, and George's mouse lay there. SwiftUI reports a mouse at rest
  over a row that appears under it, and the row took the highlight (`ReminderSuggestionList`, since brief 175). Anybody typing "!" with the mouse in the
  wrong place had the wrong reminder. Shown by opening the old list under the real pointer. Now a row takes the highlight only once the mouse has moved
  (`RestingMouse`), in quick add and the editor.
- **No Mac test sees the mouse of whoever runs it any more** (`MadeUpMouse.swift`, the test bundle's principal class): every window answers that it is far
  away, and a test that needs a mouse makes its own up. Tried with the 676 tests of the 53 classes that
  show views, every window laid under George's real pointer, all but invisible. A made-up mouse at rest over every window had found one more:
  `ProfileMenuTests` tells an open card by two pixels, and a hovered sidebar row passed for one.
- **`scripts/test.sh` gives up to three failed tests a second try, alone**, where the run went through to its end; a crash, a failed build, more failures or
  a second failure stop it as before. It names them in the summary and in `build.noindex/logs/second-tries.log`, and `release.sh` says so in its last line.
  1.0.0's first run stopped on one such test too. Checked case by case with a stand-in for `xcodebuild`.
- **The next stop was already waiting**: the 1.0.0 archive of that afternoon lay in Xcode's folder, an archive built on top of it leaves Siri's phrase
  data out, and `release.sh` would have stopped at its check once the tests were through. Every round before had emptied that folder by hand, and this one
  had not. `release.sh` archives from an empty folder of its own now.
- **The supervisor had said that every test passed, and that was not so.** The script that split the Mac's suite in three read only the files directly in
  `HITListTests`, not those in `HITListTests/SyncEngine`: 290 tests in 20 classes. They ran on the simulators, and on the Mac in this release run, and passed.
  A split of one's own is compared with the number `scripts/test.sh` prints.
- **Proof**: `scripts/test.sh core macos` from the main folder, as the release runs it, on `089a895a`: core 1,731 tests, the Mac 3,578, none failed (4 and 15
  skipped; the check of Production's schema is one, and runs in a release).
- **The Mac's suite once more in São Paulo's zone, from three minutes to midnight to four past**: 3,578 tests, and three failed at any hour there. This round's
  tests of the tools had New York's "-05:00" written in: green here, red on GitHub. They work out their times now, and pass in seven zones.
- **The package, rehearsed** (`scripts/release.sh --no-upload --no-bump --skip-tests --skip-schema-check`): Xcode had no developer account any more, and the
  export failed. A build of this round had started at 18:30:29, eight seconds after the Mac woke from the hibernation this round's load had caused; it could
  not read the account's credentials, and Xcode dropped the account. Only George can sign in again. `release.sh` tries the export on the last archive before
  anything slow now, and stops within seconds. The iPhone's archive from the empty folder carries Siri's phrase data, and the Mac's archive builds; their
  exports wait for the sign-in.

## What George does (also given in chat)

0. Xcode → Settings… → Accounts: sign in to the Apple Account again (see above).
1. The relay: `cd ~/Desktop/HITList/relay/stream-inbox && ./setup.sh`, and Return at each of its three questions. The ring goes on as it was.
2. The release: `cd ~/Desktop/HITList && scripts/release.sh --version 1.0.1 --quick`; when the macOS build shows Ready to Test,
   `git push origin master --tags`. Then the update on the Mac and the iPhone.
3. On both devices, Settings → Claude: Claude integration on, the same choice under What Claude Sees, Let Claude delete and organize, Connect your
   Claude account.
4. On the Mac: Copy (the address); in Duet, Connections → Add Custom Connector…, paste, name it HITList, connect; the page asks for a code:
   Show Code in HITList. The Ask HITList shortcut can go from Duet (Settings → This Mac → Shortcuts).

The way back, if the connector isn't wanted: Disconnect Claude, and the switch off. An older relay can't be put back over this one.

## Left open

- Deleting a Group or label leaves saved filters asking for it (Claude is told which); a rename carries them along since this round.
- How a waiting change ended is told once: if that very answer is lost on its way, nobody hears it. HITList's sync log has it.
- There are no sections, no order set by hand, no dates on sub-tasks and no comments: what the trial said a person would miss from Todoist.
- What `ROUND-41.md` left open.

## Lessons

- **Give the tools to somebody who knows nothing else.** Six reviews of code would not have found that every model writes a comma for "or".
- **Three simulators, five builds and two suites at once ran this Mac down on its charger**: it slept for ten minutes at 1 %. One heavy thing at a time
  while others work.
- A script that ends "whatever listens on that port" ends somebody else's work: note what was started, and end that.
- A white card in the Mac's pictures is the selector's glass, which only a screen draws.
- **A test that fails on George's Mac and passes here says what is different there**: the mouse, this time. Ask that first, before calling it flaky.
- **Count.** "All tests pass" is a number, and it has to be the number of tests there are.
- **Rehearse the package before the hand-over, not only the tests.** Two of the three things that would have stopped this release came after them.
- **Run the Mac's suite in another zone, across midnight, before a push** (`TEST_RUNNER_TZ`; the notes folder's `round-42/mac-parts-run.sh` with
  `TZ_FOR_TESTS`): seven minutes that say what GitHub says after forty.

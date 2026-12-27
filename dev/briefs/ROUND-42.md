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

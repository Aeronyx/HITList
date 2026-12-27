# HITList's relay

A small relay of your own, on your own Cloudflare account (free). HITList has no server, and your tasks live in your
iCloud and on your devices; this is the one address outside them that two things need:

- **The ring's inbox** (`worker.js`): tasks said to a Sandbar **Stream** ring land in HITList with the phone in your
  pocket. The ring's audio goes only to the Stream app; nothing outside HITList can write into its iCloud. So Stream's
  captures come here, wait, and one of your devices running HITList takes them, makes each a task with the quick-add
  parser (dates, `p1`–`p4`, `#Group`), and says it has them. iCloud then carries the task to your other devices.
- **HITList's connector for Claude** (`connector.js`): Claude, wherever you use it, works with your tasks through
  HITList itself.

```
ring → Stream app → this relay (Cloudflare Worker, your account, free) ← HITList (Mac, iPhone) → iCloud
Claude (web, phone, Desktop, Duet, Code) → the same relay's /mcp ⇄ HITList (Mac, iPhone)
```

It is one Worker with two SQLite Durable Objects, plain JavaScript, no packages, no build step.

## Setting it up

From this folder, on a Mac with `wrangler` (`npm install -g wrangler`) and `openssl` (macOS has it):

```sh
wrangler login        # once: signs in to your Cloudflare account
./setup.sh            # deploys, makes the inbox key, connects Stream, copies HITList's inbox link
```

A relay that runs already gets the connector by `./setup.sh` once more: its keys stay, and the ring's inbox goes on as it
was.

`setup.sh` asks where captures come from: **1** Stream's MCP (free), **2** Stream's webhook (Stream's paid plan,
Upstream), **3** both, or **4** keep what is set up and copy the link again (the default once one is set up). Then it
offers wake-ups (an Apple push key, below). It ends with HITList's inbox link on your clipboard; the link holds the
inbox key, so it is never printed (the screen shows `https://…workers.dev/#…`).

Then in HITList: Settings → Stream Ring → Paste → Connect, on each device. Until a device is connected, Stream Ring is
listed only where the troubleshooting rows show (Settings → About, tap Version seven times). `./setup.sh` again
redeploys and keeps the keys unless you ask for new ones.

`./test.sh` proves the relay on this Mac with no account: `wrangler dev --local`, a pretend Stream and a pretend Apple
(`test/fake-stream.mjs`), and `curl`. `test/setup-dry.sh` proves `setup.sh` with stubs for wrangler, the keychain, curl
and the clipboard: a key is never on a command line or on the screen, and a run that can't read the relay's secrets
changes nothing. `test/connector.sh` proves the connector: a pretend Claude (`test/fake-claude.mjs`) signs in and speaks
MCP, a pretend HITList (`test/fake-device.mjs`) holds the devices' sockets. `test/upgrade.sh` proves a redeploy over the
relay that runs today and over 0.9.19's: each writes a database, this one takes it over, and the older one runs again on
what this one left; with a clock, an outage of Stream's MCP over the redeploy, a change of Stream's listing in the week
after it, and what was left waiting. (That way back is rehearsed on this Mac only: Cloudflare takes no version back from
before a class that keeps things was added. If the connector isn't wanted, disconnect it in HITList and leave it be.)

To try a relay with the real HITList behind it, without Claude:

```sh
node test/fake-claude.mjs https://…/mcp sign-in K7MP-2QXW   # the address and the code HITList shows
node test/fake-claude.mjs https://…/mcp list
node test/fake-claude.mjs https://…/mcp call find_tasks '{"filter":"today"}'
node test/fake-claude.mjs https://…/mcp sign-out
```

## HITList in Claude

HITList → Settings → Claude → Claude Account shows the relay's address and, when asked, a code. In Claude, add a custom
connector with that address; a page of this relay asks for the code, and that is all: no account and no password.

**The relay knows nothing about tasks.** It signs Claude in, hands each call to HITList on one device, and hands back
what HITList said, word for word. What Claude can do is what HITList can do, and what you hide from Claude never leaves
the device. The tools and their descriptions are HITList's too: the newest app that connected gives them.

**Which device.** One that has a connection open is asked first and answers in a moment: the device that did the last
change, for ten minutes (it alone surely has it: the others wait for iCloud), then a Mac, then the one heard last. One
that doesn't take a call within 2.5 seconds is passed over. When none is connected, every device with a push token is
woken at once (the ring's register and key, `Wake-ups` below, but on a count apart from the ring's own). One that came
when it was last woken, and has left since, is woken again at once; one that didn't is left alone for 20 seconds, and woken
then if the call still waits. It waits up to 35 seconds for a device to come: 12, for a question that the copy can answer;
8, when that was in vain in the last two minutes. No call lasts longer than 55.

**A change is done at most once.** A device does nothing before the relay says `go`, which it says once for a change,
and writes down first. If the device then falls silent, Claude hears that HITList may have done it and to look before
asking again; no other device is ever offered it. A question may be.

**When no device comes**, a change waits here, 100 at most, for three days: the next device that connects does what
waits, oldest first, before anything new (one too busy to take it in time is offered it again as soon as it says that it is
there), and Claude hears with its next answer how it ended (done, refused, dropped, or "may have been done"). A question is
answered from the copy, if you had HITList leave one, with its moment and the first 140,000 characters of it, or else with a
sentence that HITList can't be reached.

**The sign-in** is OAuth 2.1 as Claude's client asks for it, with this relay as its own authorization server. The code is
eight letters and numbers, good once and for ten minutes; five wrong tries end it, twenty in an hour close the page until
the hour is over (a try while HITList shows no code counts for nothing). It goes back to `claude.ai`, `claude.com` or an
app on the same computer (Claude Code), and nowhere else. Claude's token lives an hour and is renewed
with one that is good once and ends after 180 days unused; when the same sign-in turns out to be used in two places, it
ends for both. "Disconnect" in HITList signs every app out and takes away what waits and the copy; so does a new inbox
key, as whoever had the old one could have let themselves in.

## Where captures come from

- **Stream's MCP** (free): you sign in to Stream once (read only); a cron trigger asks Stream every minute for what
  was said lately. The first poll after an approval takes nothing said before it. Stream ends the connection 90 days
  after you approve it; HITList offers "Reconnect Stream…" two weeks before.
- **Stream's webhook** (Stream's paid plan): Stream sends each capture as it is saved, signed with a secret this relay
  checks before reading it. Unsigned or badly signed requests are refused. Stream never sends one again.

Both can be on. Stream's MCP sends no id, so the relay knows an interaction it has seen by its keys and its words (in
`worker.js`, `sameCapture`, the one place it is decided): the same key by either route (Stream's id, or one made from
the words and the time); else the same words (case, spaces and punctuation aside) said within 2 seconds by the same
route (Stream's listing read again, its words re-cased or trimmed, its time in another field, unit or an epoch as a
string, an id added); else the same words said within 3 minutes by the other route, the nearest, as that route brought
it. Never when the route already brought it under another of Stream's ids. So one capture is one task, and a poll
after an outage of any length adds nothing the webhook brought. The same words said twice a minute apart are two tasks
(Stream gives each its own id); only with neither an id nor a time from Stream are the same words one interaction.

A listing the relay can't read as before (at least 3 interactions unknown at once, and more than half of it) never
brings the past back: only what was said after its last poll that read well, less ten minutes (Stream's listing can
lag; the keys catch the overlap), is taken, and status says so in words. A redeploy whose reader changed starts the
same way; over a database the 0.9.19 relay left, it reaches back an hour at most (that relay forgot a capture's words
after an hour). Deleted in Stream before a device took it is never a task.

The rule "only captures that start with a wake word" lives here, one for every device: **Task**, **Jarvis** or
**TARS** (one or more, chosen on Settings → Stream Ring), also after "Hey", "OK", "Okay" or "Hi". A capture it leaves out is
remembered as seen and never handed over. A capture that starts with a chosen word other than a plain "Task" is handed
over as "Task: " and the rest, which every HITList reads.

## Wake-ups

With an Apple push key (`setup.sh` asks for it; optional), a device that gave its push token with a claim is woken by a
background push when a capture is kept, so the iPhone takes it with the phone asleep in a pocket. A Mac is woken at
once; an iPhone or iPad only if no device has taken the capture 30 seconds on (75 seconds when a Mac came for its
captures in the last two minutes: it is awake and takes it), and again about 5 and 20 minutes after that while no
device has, by the inbox's own alarm, so the background pushes iOS allows HITList are kept for what needs them
(iCloud's among them). A wake-up Apple didn't take (no answer, 429, 5xx) is tried once more a minute on. What 0.9.19 left waiting unclaimed gets the later wake-ups too. A device is
woken at most once every 30 seconds until it has come for its captures, and never for a capture another device holds.
A token Apple calls BadDeviceToken is tried once at Apple's other push service, and the one that took it is remembered
for that token (an Xcode build in Release is signed for development). A token Apple retires or refuses at both is kept
as refused, with the reason, and not pushed again until that device gives a new one. One provider token is signed at a
time. Status says each device's last success and trouble, and a push key that can't be used, with the devices it was
waking; HITList says "wakes this iPhone when you speak" only once Apple has taken a push for it.

## Endpoints

Every answer is JSON, but the sign-in's page and the icon. The `/inbox` and `/connector` endpoints need
`Authorization: Bearer <inbox key>`.

| | |
|---|---|
| `POST /stream` | Stream's webhook: `X-Stream-Signature: t=…,v1=…` (HMAC-SHA256 of `t.body`), ±300 s. 202 kept, 200 duplicate or skipped by the rule, 204 empty, 400, 401, 413. |
| `POST /inbox/claim` | `{"device":"…","push":{token, environment, platform}}`: what waits, oldest first, at most 50, held for that device an hour (it may take its own again at any time, and is woken again at 10 and 40 minutes while it hasn't acked), each with the time it was said: Stream's own when it gives a believable one (with its zone, from 2020, at most five minutes after it arrived), else when it arrived. |
| `POST /inbox/ack` | `{"ids":[…]}`: what a device handled. Its words are deleted. |
| `GET /inbox/status` | What waits, when the last capture came and from where, its top-level fields, the rule and the wake words, each source's state (Stream's: its last poll, the last that read well, and a listing it couldn't read as before, in words), the wake-ups. |
| `POST /inbox/settings` | `{"onlyStartingWithTask":true,"wakeWords":["task","jarvis","tars"]}`, either or both: the rule and the wake words (one or more), for every device. What isn't sent stays as it is. |
| `POST /inbox/test` | A test capture, as if Stream had sent it. |
| `POST /stream/connect-link` | A one-time link (10 minutes) that opens Stream's sign-in. |
| `GET /stream/connect`, `/stream/callback` | Stream's sign-in, there and back. |
| `GET /` | `{"ok":true}` |

HITList's side of the connector:

| | |
|---|---|
| `GET /connector/status` | The address for Claude, the apps signed in (`name`, `since`, `lastUsedAt`), each device heard in the last 60 days (`platform`, `connected`, `lastSeenAt`, `sees`: its own words for what it lets Claude see), the copy's moment and length, how many changes wait. |
| `POST /connector/code` | A sign-in code, `{"code":"K7MP-2QXW","expiresAt":"…"}`; the one before it ends. |
| `POST /connector/disconnect` | Every app signed out; what waits and the copy gone. |
| `GET /connector/socket?device=…&platform=macOS\|iOS\|iPadOS` | The device's WebSocket. JSON text frames with a `type`: it says `hello`, `definitions`, `take`, `result`, `copy`, `bye`; it hears `welcome`, `offer`, `go`, `gone`. The text `ping` is answered `pong`, without waking anything. Closed with 4001 when the same device connects again, 4002 for another `protocol` (run `setup.sh`), 4003 after a new inbox key. |

Claude's side, open to anyone and worth nothing without a code:

| | |
|---|---|
| `POST /mcp` | MCP over Streamable HTTP, versions 2025-11-25, 2025-06-18 and 2025-03-26, stateless, one JSON answer: `initialize`, `ping`, `tools/list`, `tools/call`. 401 with the pointer to the sign-in, when not signed in; `GET` and `DELETE` 405 once signed in. 256 KB a request, 120 calls a minute for each app. |
| `GET /.well-known/oauth-protected-resource`, `/.well-known/oauth-authorization-server` | What describes the sign-in (RFC 9728, RFC 8414), also with `/mcp` after it. |
| `POST /oauth/register` | Claude registers itself (RFC 7591). Nothing is kept: the id it gets says what was registered. |
| `GET`, `POST /oauth/authorize` | The page that asks for the code. |
| `POST /oauth/token`, `/oauth/revoke` | A code for tokens, a renewal (PKCE with S256 only); signing out. |
| `GET /icon.png` | HITList's icon. |

## What it keeps

- A capture's words (as handed over) and when they were said, until a device acks it, or 30 days. Nothing else of
  what Stream sent: never Stream's reply.
- For every interaction it has seen, 30 days: its ids and a one-way hash of its words (case, spaces and punctuation
  aside), by which another route's copy, or the same listing in another shape, is known again.
- Stream's sign-in tokens and the time you approved, while connected.
- Each device's push token, the Apple push service it belongs to, when it last claimed and was woken, when Apple last
  took a push for it, and its last trouble.
- Wake-ups that wait (the inbox's alarm runs them): an iPhone's for a capture no device has taken yet, a retry for one
  Apple didn't take, and a holding device's at 10 and 40 minutes, until they run or the capture is acked.
- The top-level field names of the last capture (how we learn what Stream sends), never their values.
- Secrets live in your Cloudflare account (`wrangler secret`): `INBOX_KEY`, `STREAM_SECRET` for the webhook, and
  `APNS_KEY`, `APNS_KEY_ID`, `APNS_TEAM_ID` for the wake-ups.

For the connector, in a database of its own:

- For each app signed in: the name it gave itself, since when, when it was last used (to the minute), and one-way hashes
  of its tokens, until they end; never a token. The code HITList shows, as a hash keyed with the inbox key, until it is
  used or ten minutes. How many wrong tries there were in the hour.
- A change that waits, as Claude asked it, until a device has done it, or three days; then how it ended (HITList's
  answer, cut at 1,500 characters) until Claude has heard, or a week. A question and its answer are never kept.
- The copy, if you had HITList leave one: the newest, 400,000 characters at most, until you turn it off or disconnect, or
  a month without a newer one.
- Each device's name for itself, its platform and app version, what it says it lets Claude see, and when it was last
  heard, for 60 days. The tools and instructions of the newest app.
- Nothing of a task, a token or a code in any log line: an error is logged by its name alone.

## What it costs

Nothing, on Cloudflare's free plan, which gives each day 100,000 requests to Workers, 100,000 to Durable Objects, 13,000
GB-seconds of their time and 100,000 rows written (developers.cloudflare.com/durable-objects/platform/pricing, read
2026-12-27; the ring's cron alone takes 1,440 requests of each).

- **An open socket for a day**: one request, and no time at all while nobody asks: the object leaves memory after ten
  seconds and the socket stays. Pings are answered without waking it; counted as messages (20 to a request), one every 30
  seconds is 144 requests a day.
- **A question**: one request to the Worker, one to the object, 1/8 GB-second for each second it takes, no row written. A
  change writes about 5 rows, a renewal of Claude's token (once an hour of use) 4, a connection opened or closed 1 or 2.
- So a full day (a Mac and an iPhone connected, a hundred connections, 500 questions, 200 changes) is some 1,200 requests
  and 1,300 rows, 1 or 2 % of what is free. A stranger can have nothing written, but for the count of wrong codes, twenty
  an hour at the most, while HITList shows one.

# Stream ring inbox

A small relay of your own that lets tasks said to a Sandbar **Stream** ring land in HITList with the phone in your
pocket. The ring's audio goes only to the Stream app; nothing outside HITList can write into its iCloud. So Stream's
captures come here, wait, and one of your devices running HITList takes them, makes each a task with the quick-add
parser (dates, `p1`–`p4`, `#Group`), and says it has them. iCloud then carries the task to your other devices.

```
ring → Stream app → this relay (Cloudflare Worker, your account, free) ← HITList (Mac, iPhone) → iCloud
```

It is one Worker with one SQLite Durable Object, plain JavaScript, no packages, no build step.

## Setting it up

From this folder, on a Mac with `wrangler` (`npm install -g wrangler`) and `openssl` (macOS has it):

```sh
wrangler login        # once: signs in to your Cloudflare account
./setup.sh            # deploys, makes the inbox key, connects Stream, copies HITList's inbox link
```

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
changes nothing. `test/upgrade.sh` proves a redeploy over the relay a release before left running: 0.9.19's relay
writes a database, this one takes it over, and 0.9.19's runs again on what this one left; with a clock, an outage of
Stream's MCP over the redeploy, a change of Stream's listing in the week after it, and what was left waiting.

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

Every answer is JSON. The inbox endpoints need `Authorization: Bearer <inbox key>`.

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

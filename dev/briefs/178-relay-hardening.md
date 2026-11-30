# 178: the relay never makes one capture two tasks, and never leaves one waiting in a pocket

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 37 block, the Round 36
record), then `dev/briefs/ROUND-36.md` (all of it: what Stream really sends is in "After the release"),
`relay/stream-inbox/README.md`, and the review you are answering: `round-37/review/relay.md` in the notes folder,
with `claims-and-docs.md` beside it for the relay's own documents.

George, 2026-11-23, of his Stream ring: "I really want this to work flawlessly; it would be a massive upgrade to my
productivity." The relay is live on his Cloudflare account and his Mac and iPhone take captures from it every day.
The review found it sound where it faces the Internet and found seven things in how it keeps captures. Each is below
with what must be true afterwards. The supervisor read every one in `worker.js` and they are real.

**This is the one brief of the round that changes a thing running in production for a person.** George redeploys
with `setup.sh` when the round is done; from that minute your code reads the database 0.9.19's relay wrote. Design
for that minute first.

## What must be true

1. **One capture, one task, whatever Stream's listing looks like** (finding 1). Today a poll's id is Stream's own id
   field if there is one, else a hash of the raw words and the time. If Stream adds an id, trims or re-cases the
   words, renames the time's field or changes its unit, every listed interaction looks new, and up to a hundred
   captures of the past week arrive as tasks at once. Afterwards: an interaction this relay has already seen is known
   again under any of those changes, and **the ids 0.9.19's relay stored still count** (the rows have no words left
   to make a new key from). Say in the code what makes two listings the same capture, in one place. Two captures of
   the same words a minute apart by the webhook alone are two tasks today: say what your rule makes of them, and why.
   When the relay cannot read a listing as it could before (most of what it lists is unknown at once), it must not
   treat the past as new: it says so in its status in words, and takes as new only what was said after its last poll
   that read well.
2. **A poll after any gap never doubles what the webhook brought** (finding 2). The words' hash is forgotten after an
   hour today while a failed poll keeps `baselineDone`: Stream's MCP down for two hours, the webhook working, and
   every capture of those hours is a second task when the poll recovers. Afterwards: an hour, a day or a week of
   failed polls, and the first good one adds nothing the webhook brought.
3. **An iPhone is woken more than once** (finding 3). An unclaimed capture gets one `phones` timer and no other. If
   Apple answers 429 or 5xx, the request times out, or iOS drops the push (it does), the capture waits until HITList
   is opened: the ring's whole purpose fails quietly. Afterwards: while a capture is unclaimed, the phones are woken
   again, a bounded number of times (the supervisor's suggestion: about 5 and 20 minutes after the first; sooner when
   Apple did not take the push), never while a device's claim holds it, and never more often than `PUSH_GAP_MS` to
   one device. Round 36's second review found that waking every device on every capture spends the budget of
   background pushes iCloud's own sync needs: keep that rule (a Mac at once, an iPhone only for what no device took).
4. **Deleted in Stream before any device took it is never a task** (finding 4), whichever route brought it.
5. **A redeploy loses nothing and brings nothing back** (finding 5). A new `READER` starts from "now" and marks all
   before it seen: a capture said in the minute before a deploy, which only the poll would have brought, is lost.
   Afterwards it starts from the last poll that read well.
6. **Only his words and their time are kept** (finding 6). `body` keeps Stream's whole interaction, its reply
   included, until the ack. Keep what the relay reads and the field names the troubleshooting rows show, nothing
   else; and drop what 0.9.19 stored the first time the new relay runs.
7. **The inbox link's key is not left on a screen** (finding 7): `setup.sh` puts the link on the clipboard and
   prints it with the key masked; a run again copies it again. The same pass: its wake-up question promises "the
   moment Stream sends a capture" for an iPhone, which is not what the relay does (a Mac at once, an iPhone after
   half a minute if nothing took it): say what happens.
8. **One provider token at a time**: two sendings that both find the token due sign it once (Apple refuses tokens
   that change too often).
9. **The relay's own documents say what it does**: `README.md` (`POST /inbox/settings` takes `wakeWords`; Jarvis and
   TARS beside Task; the four choices `setup.sh` offers; `openssl` among what it needs; the hold is an hour) and the
   header of `worker.js` ("deduplicated by Stream's interaction id": Stream's MCP sends none).

## The upgrade, rehearsed for real

Before you report, run it as George will: 0.9.19's relay (`git show v0.9.19:relay/stream-inbox/worker.js`, in a
folder of your own) under `wrangler dev --local` with its state kept on disk; captures by both routes, some acked,
some held by a device, some unclaimed, a device registered with a push token, the wake words changed, Stream
connected. Stop it. Start your relay on the same state. Then: nothing acked comes back, what was held is still
held by the same device, what was unclaimed is handed over once, the settings, devices and Stream's sign-in are as
they were, and the poll's first listing of the same interactions adds nothing. And the way back: 0.9.19's relay
starts again on the state yours has touched and serves a claim (schema changes are additive; nothing it reads is
removed or retyped). Make this a script beside `test.sh` that anyone can run again, and say in your report what
happens to a capture that arrives in the seconds of the deploy itself.

## What you may not change

- The devices' protocol: 0.9.19 on a phone must work against your relay, and 0.9.20's app against 0.9.19's relay
  (George may update one before the other). New fields in an answer are optional for a reader that does not know
  them. Brief 179 (the app's side) changes no route this round.
- Who can reach what: every route's authentication stays as it is (the review found it sound).
- The supervisor's decisions of round 36: no task ids derived from capture ids; a claim holds an hour.

## Ownership

`relay/stream-inbox/**`. Nothing in Swift, nothing in `dev/`. Never `wrangler deploy`, `wrangler login`, or
`setup.sh` against the real services: `test.sh` and `test/setup-dry.sh` are how it runs.

## Done

- `test.sh` and `test/setup-dry.sh` green, twice each from clean, with a check for every numbered item that failed
  before its fix (say which, and the count before and after: it was 185).
- The upgrade script green, and the way back.
- Your report: the nine items, each with its check; what George does to redeploy, as exact commands from the
  `HITList` folder, and what he will see; anything in flight at the deploy; what you chose where this brief left a
  choice; what is still not proven without his real relay; and the table COMMON asks for.

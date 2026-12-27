# 221: the relay becomes HITList's connector for Claude

Read `COMMON.md` (its two top sections and the Round 41 block), `ROUND-42.md` whole (the contract is there), then
`relay/stream-inbox/` whole: `README.md`, `worker.js`, `test.sh`, `test/*`. Then Anthropic's own pages, current today (WebFetch):
`https://claude.com/docs/connectors/building.md`, `…/building/authentication.md`, `…/building/troubleshooting.md`,
`…/building/testing.md`, `…/building/lazy-authentication.md`; and the MCP specification of 2025-11-25 (transports, authorization,
tools) at modelcontextprotocol.io.

**Build the relay's side of the contract, in the Worker that already runs the ring.** George redeploys it with the `setup.sh` they
know; its secrets (the inbox key, Apple's push key) stay where they are. The ring's captures are live and must not notice.

## What to build

1. `connector.js`, a module of its own, with a second Durable Object class, `HITListConnector` (binding `CONNECTOR`, one instance,
   SQLite; migration `v2` beside `v1`). `worker.js` gains only its import and export, its routes and one method on `StreamInbox`
   that wakes the devices for a request of Claude's (all of them, at once, a device at most every 20 s; the ring's own spacing and
   timers unchanged). Plain JavaScript, no packages, no build step, as now.
2. **Sign-in**, as Anthropic's page asks for it, exactly: 401 with `WWW-Authenticate: Bearer resource_metadata="…"`; metadata at the
   root and with `/mcp` after it; `resource` the address as the person types it; `POST /oauth/register` (JSON), `GET` and `POST
   /oauth/authorize` (HTML), `POST /oauth/token` (form), `POST /oauth/revoke`. Answers well inside 10 s. `invalid_grant` where the
   RFC says so. An access token lives an hour, a refresh token 180 days from its last use; a refresh token used again within ten
   minutes (an answer lost on the way) gives new ones, later it ends that sign-in. A code used twice ends it too.
   - Redirects: hosts `claude.ai` and `claude.com` over https, and `http` to `localhost`, `127.0.0.1` or `[::1]` with any port. Nothing
     else registers. An authorize request whose client or redirect is wrong gets a page, never a redirect.
   - The page: HITList's name, which app asks and where it goes back to, one field for the code, one button. Dark, plain, readable on
     a phone, no script, no outside resource. Words a person understands: where the code is ("In HITList: Settings → Claude → Claude
     Account → Show code"). Headers that stop framing, caching, referrers and scripts; mind `form-action` and the redirect after it.
   - The code: 8 characters from an alphabet without look-alikes, typed with or without the dash, in any case. Five wrong tries end
     it; twenty wrong tries in an hour close the page for the rest of the hour. Compared in constant time, on hashes.
   - Registrations nobody finished go after a day; at most 50 are kept.
3. **MCP** as the contract has it. `tools/list` and `instructions` are the last definitions a device gave (the newest app's); before any
   device has, a plain error that says to open HITList. `serverInfo`: name `hitlist`, title `HITList`, an icon
   (`GET /icon.png`, embedded; take one from the app's asset catalogue, small). A tool's result goes through untouched, as one text block; what waited and is done since is a second block.
4. **The devices' socket** with the hibernation API, so an open socket costs nothing while nobody asks (the free plan must hold: say in
   the README what a day costs). `ping`/`pong` by auto-response. A socket that does not `take` an offer within 2.5 s is passed over.
   After `go`: 25 s for a question, 45 s for a change. A call waits 60 s in all at the most; Claude's own limit is 240 s.
5. **Waiting changes**: at most 100, three days, then dropped and said so. **The copy**: one, at most 400,000 characters; given to
   Claude cut to 140,000 with a line that says so, with its moment and that HITList could not be asked just now.
6. **Limits**: a request's body 256 KB; 120 calls a minute for each app. Nothing of a task, a token or a code in any log line.
7. `setup.sh`: no new question. At its end one line that the relay is HITList's connector for Claude now, and where HITList shows how
   to connect. `README.md`: what it is, the endpoints, what it keeps, what it costs. Same voice as the rest of it.

## Proof

- `test/connector.sh`, in the manner of `test.sh` (ports 8820 to 8829, state of its own): a pretend Claude (`test/fake-claude.mjs`: the
  whole sign-in as Anthropic's page describes it, refresh, revoke, MCP) and a pretend HITList (`test/fake-device.mjs`: the socket).
  Cover every line of the contract, each refusal, two devices, a socket that dies at each step, a device that comes late, both kinds of
  silence after `go`, a call that waited, the copy, the limits. Move the clock as `test.sh` does; never sleep for minutes.
- `test.sh`, `test/setup-dry.sh` and `test/upgrade.sh` still pass (their ports are 8799 to 8801). `upgrade.sh` also proves a deploy over
  the relay as it runs today, and today's relay again after it: the ring's captures lose nothing either way.
- `fake-claude.mjs` works as a command too: `node test/fake-claude.mjs <address> sign-in <code>`, then `list`, `call <tool> '<json>'`,
  keeping its tokens in a file it is given. The supervisor tries the real app with it.

Yours: `relay/stream-inbox/**`. Nothing else. Commit in steps. Report: what each file does, the tests and their numbers, every
decision George might reverse, what you could not prove without Cloudflare and Claude themselves.

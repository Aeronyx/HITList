# 224: break the relay's connector (round 42)

You did not build this. Your job is to find what is wrong with it before George puts it on the internet and their whole task list
behind it. Read `dev/briefs/ROUND-42.md` (the contract) and `relay/stream-inbox/README.md`, then the code: `connector.js`, what
round 42 changed in `worker.js`, `wrangler.toml` and `setup.sh` (`git diff 47391801 -- relay/`), and only then its tests.

George runs this relay today for the Stream voice ring, with captures in it. They will redeploy it with
`cd relay/stream-inbox && ./setup.sh` and Return at each question. After that anyone in the world can send it requests, and
HITList on their Mac does what it passes on.

## What to go after

1. **Getting in.** Any way to a token without the code HITList shows, or to more than the sign-in gave: the registration, the
   redirect rules, the page, PKCE, `resource`, the code's life and counting, refresh and its reuse, revoke, two sign-ins that meet,
   a second app, a page of somebody else's that leads George to type the code, a program on their own computer.
2. **Reading without being let in.** Tasks, tool names, the copy, the devices, whether anything is connected, whether a code is
   showing: what does each answer, each error, each time taken tell a stranger?
3. **A change done twice, lost, or done for the wrong app.** Interleave everything: sockets that die at each step, two devices,
   an object that restarts, a result that comes late, a waiting change whose app signs out, ids that repeat.
4. **Stopping it.** What can a stranger with the address, and only that, do to George's connection, their ring and the free plan's
   daily limits, beyond what a flood of any address can? What does one bad device message, one huge or odd request do?
5. **The ring.** Everything the ring's inbox did it must still do, in the same way and as fast, over the store it has today and
   through the upgrade; also with a wake-up for Claude in the middle of one of its own.
6. **MCP and OAuth as Claude's own clients do them.** Read claude.com/docs/connectors/building (authentication, and the pages
   beside it) and the MCP specification for yourself; do not trust the builder's reading. The `claude` command on this Mac is a real
   client: `CLAUDE_CONFIG_DIR=<a folder of your own> claude mcp add --transport http …` and `claude mcp login --no-browser` work with
   no Anthropic account and no window. Never use George's own configuration folder.

Prove each finding by running it: a request, its answer. What you could not make happen is not a finding; say it apart, as a doubt.

## What you may change

Mend what you prove, in `relay/stream-inbox/` only, each with a check in `test/connector-checks.mjs` (or the test it belongs to) that
fails before and passes after. Keep the contract, unless it is the contract that is wrong: then say so and leave it. No new
dependency, no new question in `setup.sh`, nothing for its own sake. Commit on your own branch.

## Rules

- `wrangler dev --local` only, on ports 8840 to 8849; a folder of your own for its state. Never deploy, never sign in to Cloudflare, never
  run `setup.sh` for real (`test/setup-dry.sh` is the pretend run), never call George's relay or look for its address or key (they are
  in the keychain: leave it alone).
- The repository is public: no name, address, key or id of anybody's in a file or a commit.
- Do not push, do not merge, do not touch another branch. Stop only what you started. No `sudo`, no `rm -rf`.
- Side by side with you: builders and reviewers use this Mac. Run independent tests at the same time, but don't fill it.

## Report

Your final message is the report (no file): what you broke, worst first, each with how to do it, what it would have meant for
George, and what you did about it; what you tried that held; doubts; the commits; the four test scripts' last lines
(`test.sh`, `test/connector.sh`, `test/upgrade.sh`, `test/setup-dry.sh`).

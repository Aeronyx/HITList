# 239. Tests and the release's checks in a fraction of the time (round 44)

George's words: `ROUND-44.md`, last paragraph: "any change takes over an hour due to how much we check every single time." The report `test-diet` is the design (its option B, all ten points) and
its prototypes are in the folder your prompt names: scripts, a diff of every test edit it timed, tables, a proposal for GitHub. What it measured: the Mac's 3,593 tests in 91 s with the build, 1,300 s until now;
nothing deleted but one test that another holds.

1. **Prompt waits**, the depth switch (`TestDepth`, `HITLIST_WHOLE_TESTS=1`), and the trims, as the diff has them: rebase it on this branch. Everyday depth on every run, the whole depth nightly and
   whenever sync, Claude's tools or the import change.
2. **`scripts/test.sh`** stays the one way in: `core macos ios ui` as before, now `core` and `macos` in processes side by side (`scripts/core-tests.sh`, `scripts/mac-tests.sh`, remembered durations in
   `scripts/test-times.tsv`), `--whole`, and `changed [branch]` for what a change touches. It proves that every test ran exactly once, by name; the second try for up to three failures stays, never after a crash. The
   prototypes' gaps are closed: a non-zero exit from core's, logs to `HITLIST_TEST_LOGS`, the number of processes by the Mac's cores and memory with `HITLIST_TEST_PARTS` over it.
3. **`scripts/release.sh`**: the preflight by the new scripts (`--quick` as George types it, unchanged words), core and the Mac at once where the Mac allows it; the two archives side by side, each in an empty folder of
   its own, with both exit codes read in the parent before anything is exported; exports, checks and uploads one after the other as now. Nothing about what is checked before an upload gets weaker: schema, signing,
   entitlements, Siri's phrase data, versions. Tell the time each step took at its end. Never run it for real: prove it with `--no-upload --no-bump --skip-tests --skip-schema-check` replaced by stubs of
   `xcodebuild` and `xcrun` in a scratch folder's PATH, one archive made to fail, one test suite made to fail, and the happy path.
4. **GitHub** (`tests.yml`): each push core and Mac at everyday depth in three processes, not for pushes of words only (but `dev/cloudkit/` counts as code); each night, when something moved, `--whole core macos` and then the
   iPhone's suite. It can only be tried by a push, which is George's: write it carefully, check it with `actionlint` if it is here, and say what is not proven.
5. **Screen tests**: `IdleWaits` where a minute was lost at each step, the pictures that assert nothing on demand only.
6. **The handbook**: the tiers and their times where `dev/SUPERVISOR.md` (sections 2, 4 and 6), `dev/HANDOFF.md` and `COMMON.md` name the old ones: short.
7. Tests of the scripts themselves with faked logs: a test left out, one reported twice, a crash, one failure that passes alone, four failures.

`mac-tests.sh` replaces the `hit-suite` of this round's tool too. Time everything on this Mac as it is (busy) and say so; the supervisor times it again when it is quiet. Other builders add tests while you work: nothing in your
scripts may depend on a list of classes kept by hand but the three that want the plain store name.

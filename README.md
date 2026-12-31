# HITList

[![Tests](https://github.com/Aeronyx/HITList/actions/workflows/tests.yml/badge.svg?branch=master)](https://github.com/Aeronyx/HITList/actions/workflows/tests.yml)

A task manager for iPhone, iPad and Mac. You type tasks the way you would say them, filter them with a
small query language, and they sync through your own iCloud account. There is no server and no account
to create.

HITList is in beta on TestFlight.
[Privacy policy](https://aeronyx.github.io/HITList/privacy/) ·
[Using it with Claude](https://aeronyx.github.io/HITList/claude/) ·
[Changelog](CHANGELOG.md)

<p align="center">
  <img src="docs/images/mac-today.png" width="720" alt="Today on the Mac: a sidebar with Inbox, Today, Upcoming, Flipboard, Groups and labels beside the day's tasks">
  <img src="docs/images/iphone-today.png" width="200" alt="Today on the iPhone, with the tab bar, the Flipboard's button and the add button">
</p>

## What it does

- **Quick add.** `Pay rent tomorrow 5pm p1 #Finance @bills every month !1hb` becomes a dated, repeating,
  labeled task with a reminder an hour before. Recognized phrases are highlighted as you type, and
  tapping a highlight turns it back into plain text. Repeats read a place in the month or year too:
  `every month on the 28th`, `every 3 months on the 10th`, `quarterly`, `every last day of the month`,
  `every first Monday`, `every year on Mar 3`. Typing `!` opens a list of reminders to pick from, and
  reminders and times read as people say them, aloud too: `remind me 30 minutes before`, `Remind me to call mom at 5`,
  `tomorrow at four`, `every two weeks`.
- **Filters.** `(p1 | p2) & next 7 days & !@waiting`, `#Work & no date`, `due before: next mon`,
  `deadline: this week`. A saved filter is a list like any other.
- **Views.** Inbox, Today, Upcoming (a list on iPhone, a seven-day board on Mac and iPad), Browse, and
  Flipboard: a wall of switches for recurring chores that turn red again when they come due, grouped into
  Switchboards that scroll sideways with a light for every switch and fold away to their lights.
- **Sub-tasks, repeats, reminders, deadlines.** Repeats keep their wall-clock time across daylight-saving
  changes and land on the right day at month ends. A task due on a day stays on that day in every time
  zone, and the lists catch up by themselves when the zone or the day changes.
- **Shared Tasks (preview).** Lists shared with other people through CloudKit sharing.
- **Coming from Todoist.** Paste your Todoist API token and HITList reads the account once, on your device: tasks on
  Todoist's own dates, repeats, reminders, filters, colors and comments, with a preview of what comes and what stays,
  a backup first, and Undo. A backup file works too. Nothing is written to Todoist and the token is kept nowhere.
- **Claude connector.** HITList can be a connector of your Claude account: Claude Duet, claude.ai and Claude's phone apps
  list, add, plan, move, complete and edit the tasks you choose to expose, through a small relay of your own, while HITList on your Mac or
  iPhone does the work. For Claude Desktop and Claude Code an MCP server inside the Mac app does the same with nothing in between. It is
  off by default, and deleting and organizing need a second switch.
- **Widgets.** Today, Upcoming and the Flipboard on the Home Screen, the Lock Screen and the Mac's
  desktop. A task checked off on a widget stays there, checked, until iCloud has it.
- **System integration.** Siri and Shortcuts, Spotlight, local notifications, calendar events beside
  your tasks, and layouts for the foldable iPhone.
- **Companions.** A small pixel creature for each of the eight themes sits on the search field or the
  add button: it idles in its own way, sleeps at night and shows the weather outside on itself (rain beads
  on it and pools at its feet). They can be switched off.

## How it is put together

| Path | Contents |
|------|----------|
| `HITListCore/` | Swift package with no UI and no persistence: the quick-add parser, date expressions, recurrence, the filter language, list ordering, the backup format, the MCP wire types, the Todoist import's mapping, and the sync engine's rules with a simulated iCloud to test them against. About 25,000 lines and 1,650 tests. |
| `HITList/` | The SwiftUI app (iOS 26, macOS 26). `Models/` holds the SwiftData models and schema versions, `Services/` sync, notifications, sharing, intents and the Claude connector, `Support/DesignSystem/` the components every screen is built from. |
| `HITListWidgets/` | The widget extension. It never opens the store: it reads a snapshot the app writes into the App Group, and a tap is written to an outbox the app works through. |
| `HITListShare/` | The share extension: a small card that hands what was shared to the app through the same kind of outbox. |
| `HITListMCP/` | `hitlist-mcp`, the command-line helper Claude launches. It forwards each tool call to the running app. |
| `HITListTests/`, `HITListUITests/` | About 3,300 app tests, hosted in the app against an in-memory store, run on macOS and the iPhone simulator; and about 320 XCUITest flows. |
| `relay/stream-inbox/` | Optional, and nobody's but its owner's: a Cloudflare Worker a person deploys on their own free account so that what they say to a Sandbar Stream ring becomes a task, with a silent push that wakes the app. Plain JavaScript, no packages, its own `test.sh`. |
| `Config/` | Build settings. What belongs to one person (a feedback address, the App Store Connect key's ids) lives in an untracked `Local.xcconfig`. |
| `scripts/` | `test.sh`, `release.sh`, and two helpers that screenshot and drive a Debug build on the Mac. |
| `docs/` | The GitHub Pages site: privacy policy, the Claude setup guide, and `version.json`, which a release writes and the Mac app reads to say a newer version is out. |
| `dev/` | How the work is run: handbook, roadmap, the original design and the task briefs. |

A few decisions shape most of the code.

**Sync without a backend.** Tasks live in SwiftData and sync through the user's private CloudKit database,
so there is nothing to host and no user data to hold. The cost is that the production schema can only
ever grow. Every model change is a new `VersionedSchema` with a lightweight migration, tests pin each
shipped version's entity hashes, and `release.sh` refuses to upload while the Development and Production
schemas differ.

**A sync engine of its own.** SwiftData's CloudKit mirror cannot say what it has sent or why it has
stalled, so HITList is moving to its own engine on `CKSyncEngine`, in a container of its own. How one
record is settled is pure code in the package, tested against a simulated iCloud over thousands of
generated histories, and a deletion is only ever something a person deleted: an item that is merely
missing comes back. The author's devices run it; every other device moves by itself, after a backup, when
he gives the word. The design, and each time it was proven wrong, is in `dev/SYNC-ENGINE.md`.

**Sync you can inspect.** The app keeps a bounded on-device sync log, and Settings can compare this device
with iCloud record by record and hand the log to whoever is helping. Debug builds use their own store, their
own settings and the Development environment, so development never touches real data.

**Shared lists kept apart.** SwiftData cannot use CloudKit's shared database, so Shared Tasks has its own
container, synced with `CKSyncEngine` and `CKShare` and merged field by field. A problem there cannot
disturb the main store.

**Language logic in a package.** Dates, repeats and filters are pure functions of text, a clock and a
calendar. Tests inject both, which is how spring-forward nights, month ends, leap days and week-start
rules are covered without waiting for them.

**A narrow door for Claude.** The helper speaks MCP over stdio and reaches the app through a local
message port guarded by a per-launch token. The app decides per call what a model may see, by label,
and there is no delete tool.

## Building

```bash
brew install xcodegen
xcodegen generate
open HITList.xcodeproj
```

The Xcode project is generated from `project.yml`; edit that, not the project file. Signing, the bundle
identifier and the three CloudKit containers are the author's. To run your own copy, change
`DEVELOPMENT_TEAM` and `bundleIdPrefix` in `project.yml` and the container identifiers in the
entitlements files. Xcode 26 or later.

A Debug build launched on a side store with `-seedDemoData` fills it with the week in the screenshots above
(`HITLIST_STORE_SUFFIX=demo`, `-disableCloudKit YES -seedDemoData`); it never touches the real store.

## Testing

```bash
scripts/test.sh          # package, macOS app tests, iPhone simulator app tests
scripts/test.sh changed  # only what your changes since master touch
scripts/test.sh core     # the package alone
scripts/test.sh ui       # XCUITest flows on the simulator
relay/stream-inbox/test.sh   # the relay, on this Mac, against a pretend Stream and a pretend Apple
```

Each suite prints one summary line and the script exits non-zero on any failure. App tests run against
an in-memory store and skip CloudKit, so they never touch real data. CI runs the package and the macOS
suite, unsigned, on every push to `master`. The relay's tests need `wrangler`, `node`, `jq` and `openssl`
and run nothing in the cloud.

## Releasing

```bash
scripts/release.sh --version X.Y.Z
```

The script checks the CloudKit schemas before it changes anything (the tasks' and Shared Tasks'
containers for drift between Development and Production, the sync engine's against the schema file in
`dev/cloudkit/`), bumps the build number, runs the tests, archives and uploads the iOS and macOS builds
to App Store Connect, then commits and tags. It needs a `## X.Y.Z` section in `CHANGELOG.md` first, and
the untracked `Config/Local.xcconfig`.

## How it is built

HITList is designed and directed by George and written with Claude Code. Each TestFlight build
gets used daily and comes back as a list of notes; those become written briefs with an owner, a file
list and a definition of done; agent sessions implement the briefs in separate git worktrees, tests
first; the branches are merged, the suites run, the app is driven on the simulator and the Mac, and only
then does a build go out. `dev/` holds the handbook for that process and every brief.

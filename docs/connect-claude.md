---
title: Use HITList with Claude
permalink: /claude/
---

# Use HITList with Claude

HITList can let Claude read and update your tasks: list them with HITList's filters ("today | overdue", "#Work & 7 days"), add
and plan many at once, move, edit, complete and reopen them, and, if you allow it, delete tasks and look after your Groups,
labels, filters and Switchboards. You choose which tasks Claude sees. It is off until you turn it on.

There are two ways to connect:

- **Your Claude account** (section 3): Claude Duet, claude.ai, and the Claude apps on your phone and your computers. HITList is
  then a connector like the ones from other services, added by its address. It needs a small relay of your own.
- **On one Mac** (section 4): Claude Desktop and Claude Code on that Mac. It needs nothing else.

## 1. Turn on Claude integration

In HITList, open **Settings → Claude** (on the Mac: Settings, then **Claude** in the list on the left) and
turn on **Claude integration**. HITList says what Claude will be able to see and do; choose **Turn On**.
While it is off, nothing of Claude's gets anything, and Copy for Claude is hidden.

## 2. Choose what Claude sees and may do

Once it is on, Settings → Claude shows the rest:

- **Only tasks with @claude** (the default): Claude sees only tasks labeled `@claude`, so nothing is shared
  until you label a task. Tasks Claude adds get the label, so it can find them again.
- **All tasks but @private**: Claude sees every task except those labeled `@private`.

A task labeled `@private` stays hidden from Claude in both, whatever other label it has; a small gray lock at the end of its
title shows it. The row below the choice renames the chosen one's label. A hidden task's subtasks are hidden with it, and a Group whose tasks are all hidden is
never named to Claude. **Visible now** shows how many open tasks Claude can see.

**Let Claude delete and organize** is off until you turn it on. Without it Claude can read, add, change, complete and reopen.
With it, Claude can also delete tasks, and make, change and delete Groups, labels, filters and Switchboards. A task Claude
deleted can be brought back for 30 days: ask Claude to restore it. A Group, label or Switchboard that also holds tasks hidden from Claude
stays for those when Claude deletes it: Claude's own tasks leave it, and Claude isn't told why it is still there.

Each of your devices has its own choices. If more than one answers Claude, make them the same.

## 3. Connect your Claude account

### What it needs

Claude's servers have to reach HITList, and your tasks live on your devices and in your own iCloud, not on a server. A small relay
in between, on a free Cloudflare account of your own, passes Claude's questions to HITList on your Mac or your iPhone and the
answers back. It is the same relay that brings in what you say to a Stream ring, and
[its page](https://github.com/Aeronyx/HITList/tree/master/relay/stream-inbox) says how to set it up (one command on a Mac) and what it
keeps. If you have one already, run its `setup.sh` once more to update it. HITList shows **Claude Account** in Settings → Claude on every
device that is connected to a relay (Settings → Stream Ring).

### Connect it

1. In Settings → Claude, under **Claude Account**, turn on **Connect your Claude account**. Do the same on your other devices.
2. **Copy the address** HITList shows.
3. In Claude Duet, open **Connections** and choose **Add Custom Connector…**; or open
   [claude.ai → Connectors](https://claude.ai/customize/connectors), then **Add → Add custom connector**. Paste the address, name it
   HITList and connect.
4. The page Claude opens asks for a code. In HITList, click **Show Code** and type it there. A code works once, for ten minutes.

That's all: every Claude app you are signed in to has HITList now. In Claude's settings for the connector you choose which of its tools
may run without asking you first.

### When your devices sleep

HITList on a Mac that is awake answers at once. If none is, the relay wakes HITList on your iPhone, which takes a few seconds. If neither
answers, a change you asked for waits on the relay and is made as soon as one does, and Claude tells you so. Turn on **Answer while my devices
sleep** to let Claude read a copy of your open tasks meanwhile; tasks hidden from Claude are never in it. The relay keeps one copy, from the
device that changed something last: turn it on where you use HITList most, or on all of them. Turned off, the copy is deleted, or, if the
relay can't be reached just then, as soon as it can.

### Disconnect

**Disconnect Claude** in Settings → Claude signs every Claude app out at once, on all your devices, and deletes the copy.

## 4. Connect Claude Desktop or Claude Code on this Mac

With HITList in your Claude account (section 3) these two have it already, when they are signed in to that account; you need nothing here.
Without a relay they can use a small program inside HITList.app, which talks only to HITList on the same Mac. HITList has to be open.

### Claude Desktop

1. In Settings → Claude, under **Claude Desktop**, click **Copy**.
2. In the Claude app: **Claude → Settings… → Developer → Edit Config**. This opens
   `~/Library/Application Support/Claude/claude_desktop_config.json` in Finder; open it in TextEdit.
3. If the file is empty or holds only `{}`, replace everything with what you copied. If it already has an
   `"mcpServers"` section, add the `"hitlist"` entry inside it.
4. Save, then quit Claude (⌘Q) and open it again.
5. In a new chat, click the tools button: **hitlist** is listed. Try "What's due today in HITList?"

The entry looks like this:

```json
{
  "mcpServers": {
    "hitlist": {
      "command": "/Applications/HITList.app/Contents/MacOS/hitlist-mcp"
    }
  }
}
```

### Claude Code

In Settings → Claude, under **Claude Code**, click **Copy**, paste it into Terminal and press Return:

```
claude mcp add --scope user hitlist -- /Applications/HITList.app/Contents/MacOS/hitlist-mcp
```

`claude mcp list` then shows **hitlist**. Every Claude Code session can use it.

### Check it works

- In Settings → Claude, click **Test connection**. "Connected" means Claude can reach HITList.
- Or in Terminal: `/Applications/HITList.app/Contents/MacOS/hitlist-mcp --check`

If Claude says "HITList isn't running on this Mac", open HITList. If it says "Claude integration is off
in HITList", turn on Claude integration in Settings → Claude.

## 5. Claude Duet without a relay

Without a relay, Claude Duet can still run a shortcut you choose. HITList has one action made for it, **Ask HITList**. It follows the
choice of what Claude sees, and does less than the connector: it lists, finds, adds, completes, moves and renames, one thing at a time.

1. Open **Shortcuts** on your Mac (Settings → Claude → Claude Duet → **Open Shortcuts**) and make a new shortcut with one
   action: search for **Ask HITList**. Click its **Request** and choose **Shortcut Input**. Name the shortcut **Ask HITList**.
2. In Claude Duet: **Settings → This Mac → Shortcuts**. Click **Set Up…**, then **Install** (your Mac may ask you to
   allow it). Then click **Choose…** and pick **Ask HITList**.
   Duet says what it needs there (a paired phone or "Use this Mac from your other devices", and a chat limited to your
   trusted devices).
3. In that chat, ask "What's on my HITList today?" Duet shows you each request before it runs.

The answers are short on purpose: links, codes and long numbers in your tasks are left out, because Duet hides an answer that holds
one. If you rename or change the shortcut later, choose it again in Duet. Give Duet only this shortcut: HITList's other actions
(Add Task, Today's Tasks, Complete Task) are for you and do not follow the choice in step 2. And when you let Duet see or
control HITList's window, it sees whatever is on the screen, `@private` tasks too.

## What Claude can do

| Tool | What it does |
|---|---|
| get_overview | What there is: counts, Groups, labels, filters, Switchboards |
| find_tasks | Finds tasks by a HITList filter, by words, or completed ones by date |
| get_tasks | Everything about the tasks it names |
| add_tasks | Adds up to 50 at once, from quick-add text or field by field, with sub-tasks |
| update_tasks | Changes any field: title, description, dates, repeats, reminders, priority, labels, Group, Switchboard |
| complete_tasks, reopen_tasks | Completes tasks (a repeating task moves to its next date) and takes that back |
| delete_tasks, restore_tasks | Deletes tasks, and brings back what it deleted in the last 30 days. Only if you allow it |
| save_lists, delete_lists | Makes, changes and deletes Groups, labels, filters and Switchboards. Only if you allow it |

Tasks in Shared Tasks, which other people see, stay out of Claude's reach. Every change Claude makes is noted in HITList's sync log
(Settings → iCloud → Send sync log…) without the task's text.

## Privacy

What Claude reads is sent to Anthropic as part of your conversation, under your Claude account's terms. Tasks you hide are never given
to Claude: HITList leaves them out on your device, before anything is sent. The program for Claude Desktop and Claude Code talks only to
HITList on the same Mac. With your Claude account connected, Claude's requests and HITList's answers pass through your own relay. It never keeps
a question or its answer; it keeps a change until a device has made it (three days at the most), how one that had to wait ended until Claude has
heard, and a copy of your open tasks only if you ask for that. Turn off Claude integration, or disconnect, to stop.

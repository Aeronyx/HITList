---
title: Use HITList with Claude
permalink: /claude/
---

# Use HITList with Claude

HITList on the Mac can let Claude read and update your tasks: Claude Desktop, Claude Code and Claude Duet can
list tasks with HITList's filters ("today | overdue", "#Work & 7 days"), add tasks with quick-add text
("Call the dentist tomorrow 9am p2 #Health"), complete them and change them. You choose which tasks Claude
sees. It is off until you turn it on, and Claude can never delete a task.

Claude Desktop and Claude Code need HITList open on your Mac; Claude Duet's shortcut doesn't. On the iPhone and iPad,
turning it on gives you the same privacy choice and **Copy for Claude**, which copies the tasks Claude may see as JSON
to paste into any chat.

## 1. Turn on Claude integration

In HITList, open **Settings → Claude** (on the Mac: Settings, then **Claude** in the list on the left) and
turn on **Claude integration**. HITList says what Claude will be able to see and do; choose **Turn On**.
While it is off, Claude Desktop, Claude Code and the Ask HITList action get nothing, and Copy for Claude is hidden.

## 2. Choose what Claude sees

Once it is on, Settings → Claude shows the rest:

- **Only tasks with @claude** (the default): Claude sees only tasks labelled `@claude`, so nothing is shared
  until you label a task. Tasks Claude adds get the label, so it can find them again.
- **All tasks but @private**: Claude sees every task except those labelled `@private`.

A task labelled `@private` stays hidden from Claude in both, whatever other label it has. The row below the choice
renames the chosen one's label. A hidden task's subtasks are hidden with it, and a Group whose tasks are all hidden is
never named to Claude. **Visible now** shows how many open tasks Claude can see.

## 3a. Connect Claude Desktop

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

## 3b. Connect Claude Code

In Settings → Claude, under **Claude Code**, click **Copy**, paste it into Terminal and press Return:

```
claude mcp add --scope user hitlist -- /Applications/HITList.app/Contents/MacOS/hitlist-mcp
```

`claude mcp list` then shows **hitlist**. Every Claude Code session can use it.

## 3c. Connect Claude Duet

Claude Duet doesn't start helpers on your Mac, but it can run shortcuts you choose. HITList has one action made for it,
**Ask HITList** (from HITList 1.0). It follows the choice in step 2.

1. Open **Shortcuts** on your Mac (Settings → Claude → Claude Duet → **Open Shortcuts**) and make a new shortcut with one
   action: search for **Ask HITList**. Click its **Request** and choose **Shortcut Input**. Name the shortcut **Ask HITList**.
2. In Claude Duet: **Settings → This Mac → Shortcuts**. Click **Set Up…**, then **Install** (your Mac may ask you to
   allow it). Then click **Choose…** and pick **Ask HITList**.
   Duet says what it needs there (a paired phone or "Use this Mac from your other devices", and a chat limited to your
   trusted devices).
3. In that chat, ask "What's on my HITList today?" Duet shows you each request before it runs.

Things you can ask for: today, overdue, the Inbox, a filter such as `p1 & #Work`, find a word, add a task, complete one,
show one, move it to another day, rename it. The answers are short on purpose: links, codes and long numbers in your tasks
are left out, because Duet hides an answer that holds one.

If you rename or change the shortcut later, choose it again in Duet. Give Duet only this shortcut: HITList's other actions
(Add Task, Today's Tasks, Complete Task) are for you and do not follow the choice in step 2. And when you let Duet see or
control HITList's window, it sees whatever is on the screen, `@private` tasks too.

## Check it works

- In Settings → Claude, click **Test connection**. "Connected" means Claude can reach HITList.
- Or in Terminal: `/Applications/HITList.app/Contents/MacOS/hitlist-mcp --check`

If Claude says "HITList isn't running on this Mac", open HITList. If it says "Claude integration is off
in HITList", turn on Claude integration in Settings → Claude.

## What Claude can do

| Tool | What it does |
|---|---|
| list_tasks | Lists open tasks, optionally with a HITList filter, completed ones on request |
| get_task | One task with its description and subtasks |
| add_task | Adds a task from quick-add text, exactly as HITList's own quick add reads it |
| complete_task | Completes a task (a repeating task moves to its next date); reopen it from Completed in HITList |
| update_task | Changes the title, description, due date, priority, labels or Group |
| list_groups, list_labels | The Groups and labels Claude can see |

Every change Claude makes is noted in HITList's sync log (Settings → iCloud → Send sync log…) without the task's
text.

## Privacy

HITList itself sends nothing anywhere. The connector is a small program inside HITList.app that Claude
starts on your Mac; it talks only to HITList on the same Mac and never opens your task database itself.
What Claude reads is sent to Anthropic as part of your conversation, under your Claude account's terms.
Tasks you hide are never given to Claude. Turn off Claude integration, or remove the `hitlist` entry from Claude,
to stop.

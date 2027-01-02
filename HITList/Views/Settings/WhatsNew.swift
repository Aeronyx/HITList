import SwiftUI

/// Settings → About → "What's new": a short hand-written list per release. Add an entry for each
/// release, newest first. The sheet shows the newest entry: a released build's own, or in a
/// development build (still numbered like the last release) the one being worked on.
///
/// From 0.9.0 (21) the version stays put and every release is a new build of it (George, 2026-11-10: a new
/// version sends the testers' build back to Beta App Review), so an entry carries its build number and reads
/// "0.9.0 (21)". The versions before that had one build each and carry none.
enum WhatsNew {
    struct Entry: Identifiable, Equatable {
        let version: String
        /// The build these lines shipped in, for builds that share a version; nil for a version with one build.
        var build: Int? = nil
        let items: [String]
        var id: String { label }

        /// "0.9.0 (21)", the form TestFlight and the profile menu use, or "0.8.1" for a version with one build.
        var label: String { build.map { AppInfo.label(version: version, build: String($0)) } ?? version }
    }

    static let entries: [Entry] = [
        // 1.0.5 (round 46): George's notes on 1.0.4.
        Entry(version: "1.0.5", items: [
            "Completing and adding answer the moment you lift your finger. Holiday fireworks and sounds no longer hold them up.",
            "iPhone: the Flipboard is at the top left of Inbox, Today and Upcoming. Or hold Today, and its button turns over.",
            "iPhone: “Undo” and “Added” are back beside the +, with nothing in their way.",
            "A task labeled @private has a small gray lock at the end of its title, and quick add shows a lock as soon as @private is complete.",
            "New sounds: a ricochet as you complete a task, and a softer loading sound as you add one. Settings → Extras has another of each.",
        ]),
        // 1.0.4 (round 45): George's notes on 1.0.3, and the reviews it went out without.
        Entry(version: "1.0.4", items: [
            "iPhone: changes from your other devices arrive while HITList is closed. After a bad connection, sync finds its own way back, and Try Now asks at once.",
            "Mac: lists scroll smoothly, however long and however fast, and stop where they end.",
            "Dates in one press: tap a date and choose Today, Tomorrow, This weekend or Next week. The calendar is one step further.",
            "iPhone: Browse is in the bar at the bottom, with your Groups, labels, filters and search.",
            "iPhone: the Flipboard is the round button at the bottom left, on every page.",
            "The app icon shows how many tasks are due today. Settings → General turns it off.",
            "HITList tells you when an update is out.",
            "New sounds for adding and completing. The old ones: Settings → Extras → Sound set.",
            "Any color for a Group, label or filter: the wheel after the last dot.",
            "The formatting buttons stand right at the description you are writing.",
            "What you type is safer: a card that something else takes the place of is saved, and what you, another device and Claude write in one description all stays.",
            "Mac: the mouse pointer goes back to an arrow when it should.",
        ]),
        // 1.0.3 (round 44): the first day with HITList as George's main app.
        Entry(version: "1.0.3", items: [
            "Descriptions are a little editor: bold, italic, underline, bullets, numbers and links. Return starts a new line on the Mac, and lists carry on by themselves.",
            "Today opens at today’s tasks, with what is overdue a tap away above them. Every page stays where you left it, even after a restart.",
            "Mac: “Add task” at the end of a list opens in full view, and the list stays still.",
            "Check off several tasks quickly: they leave together, so the next one stays where it is.",
            "Mac: point at a task to edit or reschedule it, or drag it to Today, the Inbox or a Group.",
            "Sort by hand: put the Inbox or any Group in your own order.",
            "Speak a task: press the waveform in quick add and say it, date and all. Paste a list, and add every line as its own task.",
            "Adding a task has a small sound. Extras → Adding a task has another, or none.",
            "iPhone: Settings is always at the top right, one tap from every page.",
            "iPhone: keep a task on your Lock Screen. Hold it, choose Show on Lock Screen, and check it off right there.",
            "Tell Siri a task in one sentence: “Remind me to buy dog food in HITList”. Needs iOS 27 or macOS 27 with Apple Intelligence.",
        ]),
        // 1.0.2 (round 43): the iPhone's bottom bar, and a failed save on iOS and macOS 26.
        Entry(version: "1.0.2", items: [
            "iPhone: the bar at the bottom answers the moment you tap it, and its pages open faster.",
            "iOS 26 and macOS 26: a change by Claude that can’t be saved, on a full disk for one, is undone completely. Before, HITList could quit.",
        ]),
        // 1.0.1 (round 42): HITList as a connector of the Claude account. The account's lines are for someone with a relay, which a
        // friend has not: said as what it needs. The tools are everyone's who uses Claude on a Mac.
        Entry(version: "1.0.1", items: [
            "Claude can do much more here: add and change many tasks at once, with sub-tasks, repeats and reminders, and reopen what is done.",
            "Deleting tasks and changing Groups, labels, filters and Switchboards is yours to allow: Settings → Claude → Let Claude delete and organize. A task Claude deletes can be brought back for 30 days.",
            "With a relay of your own, HITList is a connector of your Claude account: Claude Duet, claude.ai and Claude on your phone work with your tasks. Settings → Claude shows how.",
            "Filters and search can ask for deadlines: “deadline: today”, “deadline before: +7 days”, “no deadline”.",
            "Rename a Group or a label, and your saved filters follow.",
            "“This Friday”, typed on a weekend, is the coming Friday.",
            "Mac: in the list that opens on “!”, Return picks the first reminder even when the mouse happens to lie on another.",
        ]),
        // 1.0.0 (round 41): George's notes on 0.9.23 and what the reviews of them found. A friend may import a second time too, and
        // the Duet line is for a Mac.
        Entry(version: "1.0.0", items: [
            "Add a task and “Added to Inbox · Open” shows for a few seconds: tap it to go on with that task.",
            "These small messages go away with a swipe, without doing what they offer. On the Mac, swipe sideways with two fingers.",
            "iPhone and iPad: editing a task stays calm. The keyboard keeps still, and a tap puts the cursor right where your finger is.",
            "A date that was already in a task’s title, or a switch’s name, stays a word while you edit it. Only what you type now is read.",
            "Fast typing loses nothing, in a title or in a task’s sub-tasks, and the next sub-task’s field stays in sight.",
            "“#Inbox” no longer makes a Group of that name, nor does a period after “#Work” make a second Group.",
            "Mac: quitting with a task open keeps what you typed.",
            "Mac: Claude Duet can work with your tasks through a shortcut. Turn on Settings → Claude to see how.",
            "A task with @private is hidden from Claude whatever other label it has.",
            "Importing from Todoist again starts afresh once every import is undone, and the card says what an earlier one leaves as it is.",
        ]),
        // 0.9.23: 0.9.22 was prepared and never released (its preflight failed the morning George's Mac went to macOS 27),
        // so this is both rounds' list, kept to thirteen lines: George's notes on 0.9.21, thirteen reviews of it, and his
        // answers to the questions 0.9.22 left open. Siri's second name is George's ring's and is not listed; the move to
        // the new sync is not a friend's to read.
        Entry(version: "0.9.23", items: [
            "Your completed tasks can come from Todoist too: Import from Todoist… has a switch, Bring completed tasks.",
            "Completed tasks stay out of the way. Search shows your open tasks, then up to three completed ones and a row that opens Completed, which now has a search field of its own. Show completed shows a list’s 100 most recent.",
            "Moving a task from its row can be undone: “Moved to Tomorrow · Undo” shows for a few seconds. Delete now always asks first.",
            "Reminders: only a task with a ! reminder notifies you, and reminders are on once you allow notifications. Settings → Reminders → Tasks with a time also reminds at every timed task’s time; it starts on if your notifications were already on.",
            "A reminder typed as a time on a repeating task, like “Standup every day 9am !8:45am”, rings every day.",
            "A task with a time comes first: inside a day and a priority, timed tasks stand above the ones without a time, in every list.",
            "A repeating task you complete late lands on its next date in the future, not back on today.",
            "More of what you type or say is read: “every third day”, “a week from Friday”, “21 days from today”, “Call mom December twentieth”, “p one”. “Hey Siri, add to HITList” asks what the task is.",
            "Mac: the red button closes the window at once, and on macOS 27 the buttons at the top right keep their place.",
            "Pick Date… on a task’s row opens a calendar that fits the screen, every time.",
            "HITList asks for your location after your first task, not when it first opens.",
            "Phase has a new fold and Hush is finished.",
            "HITList now needs iOS 26 or macOS 26.",
        ]),
        // 0.9.21: George's notes on 0.9.20 and the whole Todoist account. The ring's share of the spoken times is said
        // as Siri's and dictation's, which a friend has too.
        Entry(version: "0.9.21", items: [
            "Bring your whole Todoist over: Settings → iCloud & data → Import from Todoist lets you paste your Todoist token and reads your account once: tasks on Todoist’s own dates, repeats, reminders, filters, colors and comments. You see what will come before anything is saved, and Undo last import takes it back.",
            "Swipe a task all the way right and it moves to tomorrow, no tap needed. Swiping to Delete now always asks first.",
            "A task’s menu (long press) ends Reschedule with Pick Date…, which opens the calendar on that task.",
            "The buttons at the top right are the same on every screen. Upcoming’s List and Week are now inside its menu.",
            "Times said aloud are read: “tomorrow at four”, “half past four”, “every two weeks”, from Siri, dictation or the keyboard.",
            "Mac: an orange dot on Settings when a newer HITList is out.",
        ]),
        // 0.9.20: what a review of 0.9.18 and 0.9.19 found, and the Switchboards' fold. The ring's share of it is
        // George's own and is not listed here.
        Entry(version: "0.9.20", items: [
            "Flipboard: every Switchboard folds away, as Ungrouped does. Tap the arrow after a board's name and it shrinks to its name and its lights; tap a light to open it at that switch.",
            "A reminder typed at the task's own time, like “Call mom 5pm !5pm”, rings once. It used to ring again a few minutes later.",
            "Quick add reads more of what you mean: “tonight at 1” is 1 AM tonight and “tonight at 12” is midnight; “Remind me tomorrow to call Sam” becomes “Call Sam”, due tomorrow; “!at 5pm” sets the task's time again.",
            "Moving the cursor back into a reminder you typed no longer offers a different one.",
        ]),
        // 0.9.19 is George's own (Settings → Stream Ring's wake words), which a friend's HITList doesn't show.
        Entry(version: "0.9.19", items: [
            "Small improvements behind the scenes.",
        ]),
        Entry(version: "0.9.18", items: [
            "Reminders from a list: type “!” in quick add and pick one, like “At time of task”, “30 minutes before” or “In 15 minutes”. Typing more narrows the list, and the short codes still work.",
            "Reminders and times in words: “remind me 30 minutes before”, “Remind me to call mom at 5”, “5 p.m.”, “priority 1”. With no am or pm, “at 2” now means the afternoon and “at 6” the next 6 o’clock to come; say “morning” for the morning.",
        ]),
        Entry(version: "0.9.17", items: [
            "The sync bolt keeps still. On HITList's new sync it stays filled while your changes come and go as usual; it empties when something is still waiting after a few seconds, and when you come back after a minute away, until HITList has caught up.",
            "Back online after a while offline, what you changed is sent at once.",
            "Settings → iCloud & data is shorter: sync, backups, export and import, and what to do if something doesn't sync. Send sync log… there hands the file to whoever is helping you.",
        ]),
        // Seven lines for three rounds' work (0.9.14 and 0.9.15 were never released): the page was nearly two
        // screens long, and `SettingsTidyTests` holds every page under 1,400 pt. The whole of it is in the changelog.
        Entry(version: "0.9.16", items: [
            "A new sync of HITList's own. Your devices move to it by themselves over the coming days, after saving a backup: nothing is deleted and there is nothing to do. Open HITList on each of your devices, so they move together.",
            "Upcoming has a Week layout: your week's tasks on a calendar. Choose it from the Layout button at the top of Upcoming; the list stays the default.",
            "Quick add's options stay on one line that scrolls sideways. Typing “3 days ago” or “last monday” gives a date in the past, as typed.",
            "Lighter on iPhone: switching tabs does less work, and an overdue switch's light no longer keeps the phone busy while the Flipboard is open.",
            "Settings reads more easily: Calendar is one switch and a row that says whether HITList may see your calendars; titles, notes and tips are shorter.",
            "Reminders: HITList asks to send notifications the first time you give a task a reminder.",
            "Safer: a label that is on tasks asks before it is deleted, two Groups, labels or filters can't share a name, what you type in a task's card is kept if you leave HITList, and Import JSON asks before bringing back what you deleted.",
        ]),
        Entry(version: "0.9.13", items: [
            "Flipboard: a switch keeps its own timing when you put it on a Switchboard. Group one that resets once a week with one that resets every other day, and each stays on its own days.",
            "A Switchboard's reset is a default now, not a lock. A new switch on a board starts on the board's Daily or Weekly and resets with it; choose any other interval in the switch's card and it keeps its own days.",
        ]),
        Entry(version: "0.9.12", items: [
            "Tapping a reminder on the Lock Screen or in Notification Center no longer crashes HITList.",
            "Quill sleeps on the corner of his theme's box as himself again, and on the Mac every companion is drawn to fit its larger box. See them in Settings → Appearance → Themes.",
            "Editing a task while it changes on another device no longer puts old text back: the editor saves only what you changed. The same goes for a Group, a label and a filter.",
            "Under the hood, a new sync engine of HITList's own is being built and tested. It is switched off in this version: sync works exactly as before.",
        ]),
        Entry(version: "0.9.11", items: [
            "The sync bolt is filled only when this device and iCloud hold the same tasks. HITList compares the two after you open it; if something differs the bolt says what, and Settings → iCloud & data → Check iCloud: names it and can send or remove it.",
            "HITList is quiet when it has nothing to do. The hollow sync bolt no longer pulses, which on the Mac used a fifth of a processor core, and HITList no longer asks iCloud every 15 seconds whether anything changed.",
            "Companions are livelier: a small move every few seconds, and a little cheer of their own when you complete a task.",
            "Flint blinks properly and shelters under his own wing in the rain. Phase watches the puddle instead of the sky. Quill lies on the corner of his theme's box.",
            "Your calendar has a page of its own: Settings → Calendar → Calendar events turns it on, lists your calendars by account and says how to bring Google Calendar in. Tap an event for its details; a dated task's menu has Add to Calendar.",
            "Coming from Todoist? Settings → iCloud & data → Import from Todoist: choose Todoist's backup file, see what will come in, import, and undo it if you change your mind.",
            "HITList is short for Human-In-The-List. It says so now, in Settings → About.",
        ]),
        Entry(version: "0.9.9", items: [
            "A reminder typed in a task's title works when the task has a time: type !30mb and the reminder shows before you confirm. One typed before the task had a time is set as soon as you give the task a time. And \"tonight\" now means today.",
            "Graphite has a new companion: Flint, a gryphon cub, in place of Gargle. He preens, pounces on his own tail and tries to fly.",
            "Rain looks like rain: blue drops bead on every companion, one runs off now and then, and a small puddle gathers at its feet, by day and asleep. To switch the weather off: Settings → Extras → Weather.",
            "Phase is a ghost you can see through, with black eyes: he thins toward the hem, fades and fills as he moves, and looks worried when the snow is deep. Glim's lantern glows.",
            "Nod has taller eyes and a little canopy over his head in the rain. Tuck sleeps at peace, and sits in a puddle with his pot brimming when it rains. Quill is a touch friendlier.",
            "Each companion sits its own way on its theme in Settings → Appearance → Themes: Quill asleep on a corner, Flint in the air, Glim with his lantern hanging down.",
            "Flipboard: each Switchboard is one row you scroll sideways, with a light for every switch so you can see at a glance what is still off. Tap a light to jump to its switch. Ungrouped switches fold away.",
        ]),
        Entry(version: "0.9.6", items: [
            "Button the mushroom stands on top of the bar now instead of dangling his boots, and his idle moves are a mushroom's: a bob, a puff, a wobble of his cap, a few spores.",
            "Phase is a little cloth ghost with pale glowing eyes. It hovers on top of the +, rain falls straight through it, and snow piles up underneath it.",
            "Gargle is more of a dragon: a snout, warm reptile eyes, a puff of smoke now and then. Hush, Quill and Glim are drawn with more care, and Glim keeps his light out of the rain.",
            "Snow settles on the companions as powder with blue in its shade, not as a white hat. Each one moves like itself, and Tuck sleeps with his eyes shut on their stalks.",
            "Each theme shows its companion's name under it in Settings. To hide them all: Settings → Extras → Show companions.",
            "Quick add, the reminder card and the date card have room around their words: nothing touches a border, and quick add's chips wrap instead of being cut at the edge.",
            "iPhone Duo, closed: a screen's controls sit beside its title, cards open whole, everything lines up with the title, and a companion sits on top of the tab bar.",
            "iPhone Duo, open: search is in the sidebar, the list and the editor meet at the fold, and Upcoming shows whole days.",
            "A task's Group is never cut to a letter: on a crowded row it moves to a line of its own.",
        ]),
        Entry(version: "0.9.4", items: [
            "The sync bolt is filled only when iCloud has confirmed, in the last 30 seconds, that this device and iCloud match. Otherwise it says what it is waiting for.",
            "Check iCloud… in Settings, under iCloud, shows what differs between this device and iCloud, task by task. It changes nothing unless you choose to.",
            "Companions are alive: a blink, a glance or a little loop every few seconds, and they sit on the + instead of floating over it.",
            "Three new companions: Button the mushroom on Rosé, Phase the see-through ghost on Mocha and Gargle the gargoyle pup on Graphite. Tuck's eyes shine.",
            "Repeat has a menu worded for your task's day and a Custom… for anything else, and the date picker has a Repeat button.",
            "Quick add understands \"every 3 days starting friday\" and \"vacuum tue thu sat\". See everything it knows in Settings → General → Quick add guide.",
            "Flipboard: a calmer Add a Switch card, press and drag a switch onto a Switchboard, and Duplicate in a switch's menu.",
            "On the Mac the top-right … is now the Settings button, and a screen-by-screen sweep lined up dozens of small things.",
        ]),
        Entry(version: "0.9.3", items: [
            "Every theme has its own companion now: Nod, Smudge, Quill, Tuck, Hush, Glim, Mallow and Posy. Each sits on its theme's swatch in Settings.",
            "Companions come alive now and then: a few seconds of a routine of their own every several minutes, then quiet again.",
            "They show the weather on themselves: a drip and a shake in the rain, snow that piles up until they shake it off, wilting on a hot day. Weather is on unless you switch it off in Settings → Extras → Weather, and HITList asks for your approximate location once.",
            "A task due on a day stays on that day wherever you are, and the lists catch up by themselves when you change time zone or midnight passes.",
            "Settings is one short screen: you, your themes, then a page for everything else.",
            "Add to HITList from the share sheet: a web page, a link or some text becomes a task.",
            "VoiceOver reads tasks, switches and Settings in full, and the Mac's sync bolt takes a click anywhere on it.",
        ]),
        Entry(version: "0.9.2", items: [
            "Check off a task right on the Today and Upcoming widgets, or flip a switch on the Flipboard widget. It stays checked until iCloud has it, then the next one takes its place.",
            "Companions keep still now: a blink or a swing of a leg every minute or two, and their party trick so rarely you might miss it for a day. Tap one to ask for it.",
            "One companion for each theme: Nod on Slate, Quill on Midnight, Hush on Nord, Pip on Rosé (more to come). It sits on the search field on the Mac and on the + on iPhone.",
            "Companions sleep at night, and dress for rain and snow if you switch on Settings → Extras → Weather.",
            "Widgets catch up with your other devices while HITList is closed.",
        ]),
        Entry(version: "0.9.1", items: [
            "Widgets for your Home Screen, Lock Screen and Mac desktop: Today, Upcoming with a little calendar, and the Flipboard's switches. Tap a task to open it.",
            "The sync bolt keeps still while all is well, and a short iCloud hiccup no longer shows alarming words. If sync ever stops, Settings says so and the Mac offers Relaunch.",
            "Meet Nod and Quill, two small pixel creatures: one sits on the search field, one sleeps at the foot of Browse (on the Mac, beside Settings). Settings → Extras → Companions turns them off.",
            "Calendar events beside your tasks in Today and Upcoming, read-only: turn on Settings → General → Calendar events.",
            "Smoother motion: the new-task card moves with the keyboard, Mac cards come down into place, and the Mac sidebar's highlight glides to the row you pick.",
        ]),
        Entry(version: "0.9.0", build: 21, items: [
            "Switches are routines now: they stay on the Flipboard and never show up in Today. Turn on \"Overdue becomes task\" on a switch to have it wait in Today once it's due.",
            "Switchboards group switches into routines like \"Before Bed\": tap New Switchboard at the foot of the Flipboard. Each resets daily or weekly at its own time, 4 AM unless you change it.",
            "A switch can have a time: type \"Take meds 9pm\" in its card and it reminds you then.",
            "Quick add reads \"every month on the 28th\", \"every first Monday\", \"every last day of the month\" and \"every March 3\". Update every device so they all read them.",
            "Mac: the sidebar and toolbar look the same on every macOS. iPhone: Browse's last row clears the tab bar, and a swipe left deletes a Group. The bolt spins like a coin.",
        ]),
        Entry(version: "0.9.0", build: 20, items: [
            "Shared tasks live in one Group, Shared Tasks: they look like your own, with your friends' pictures where labels go. Type #Shared to add one.",
            "The editor's title understands quick add: type \"tomorrow 5pm p1\" and watch the date and priority fill in.",
            "Larger, lighter rows. Mac: a Search field above Inbox (⌘F), one \"+\" capsule, and the date and Group cards show again.",
            "Adding a Flipboard switch is a small card: type \"every 3 days\" or turn the dial. The lights stay on their switches, and every switch is one size.",
            "The sync bolt can slam (Settings → Extras → Sync bolt), and a tap anywhere on a tip puts it away.",
        ]),
        Entry(version: "0.8.1", items: [
            "The Inbox's top is clean again: one view-options button. Sort by Priority (the default), Group or Date; Today by Priority or Group.",
            "Browse: Groups first, saved filters as chips under the search field, and the search understands filters like #Work or overdue.",
            "Shared tasks show in Today, Upcoming and the Inbox with their list's name; complete them from the row, tap to edit.",
            "iPhone Duo: larger task text on the outer display and more room around the side tab bar.",
            "Switching tabs returns the tab you left to its first screen.",
        ]),
        Entry(version: "0.8.0", items: [
            "Group the Inbox and Today by Group, filter the Inbox, and on iPhone tap the Inbox or Today title to jump to a Group.",
            "The tab bar's highlight slides to the tab you tap, with a light tap you can feel; screens crossfade.",
            "Flipboard switches stay off your lists until they're due; a red one is in Today until you flip it. Long-press a switch for its menu.",
            "Review Inbox is one card at a time, only for tasks with no date or Group: swipe right for Today, left to delete.",
            "Sync fix: flipping a switch, or giving a task a deadline or location, no longer stops that device syncing.",
        ]),
        Entry(version: "0.7.1", items: [
            "Your profile menu has What's New and Send Beta Feedback. Tell George what you think!",
            "Backspace right after a highlight removes the highlight first; the Mac pointer no longer flickers over it.",
            "\"!15m\" reminds you in 15 minutes; \"!15mb\" is 15 minutes before the due time. Tapping a reminder opens its task.",
            "Shared Tasks (preview): share a list with friends from Browse → Shared Tasks.",
            "The bolt strikes once to say you're synced and good to go; Settings → Extras; tasks show up in Spotlight.",
        ]),
        Entry(version: "0.6.0", items: [
            "Claude: on the Mac, Settings → Claude lets Claude Desktop and Claude Code work with the tasks you allow.",
            "Siri and Shortcuts: \"Add a task in HITList\", \"What's on my HITList today\", complete and open from Siri.",
            "Mac board: \"Add task\" opens a small card in that day's column, ready to type; your profile sits top-left.",
            "Holidays bring snow, fireworks and more to completing a task; once in a long while, a sky whale swims by.",
            "Quick add polish, safer account switching, iPhone tabs with Flipboard on the right, and iPhone Duo layouts.",
        ]),
        Entry(version: "0.5.0", items: [
            "Settings → Account: your name and picture, synced through your iCloud; Browse shows who you are.",
            "iPhone tabs: Inbox, Today, Flipboard, Upcoming. The magnifying glass opens Browse, its gear opens Settings.",
            "The editor opens taller, Confirm is bigger, and only Confirm saves; swiping down after typing asks first.",
            "Quick add: a later date or priority overrides an earlier one, tap it off to bring the first back; \"tom 4\" is one box.",
            "Mac: Upcoming is a board of seven days; drag a task to another day to move it.",
        ]),
        Entry(version: "0.4.1", items: [
            "Sub-tasks: a checklist inside any task, from the quick-add \"+\" or the editor; rows show \"2/5\".",
            "A new task editor with one Confirm that saves and closes.",
            "Quick add understands \"in 10 minutes\", \"in two hours\", \"in three days\"; reminder shortcuts light up only with a time.",
            "Repeats keep their exact time across clock changes; equal tasks stay in the order you added them.",
            "One light tap for add, confirm and complete; the Undo toast is one big button beside the \"+\", swipe to dismiss.",
        ]),
        Entry(version: "0.4.0", items: [
            "Tap a highlighted word in quick add to keep it as plain text; times are 24-hour unless you type am or pm.",
            "Monthly repeats keep their day; a repeat typed after its time starts at the next one.",
            "Settings → iCloud shows the sync environment and a Sync log; a stuck sync is called out on the bolt.",
            "Reminders stop when a task is completed, deleted or moved; backups carry every field.",
            "An open quick-add card survives app switches and relaunches; completing is final until Undo.",
        ]),
        Entry(version: "0.3.5", items: [
            "iPhone lists look like the Mac's: flat rows, hairlines, headers over the checkboxes.",
            "Quick-add drafts are sticky, and tapping away asks before discarding one.",
            "The confirm pill fills in as soon as there is a title.",
            "Completing a task is snappier; the undo toast rises above the island.",
        ]),
        Entry(version: "0.3.4", items: [
            "Task rows measure like Todoist's; a description shows its first line under the title.",
            "Mac: one line under section headers, and the toolbar + as before.",
            "Mac: the sidebar fades under the Settings sections instead of being rebuilt.",
            "iPhone: the quick-add card fades away in place with the keyboard after adding a task.",
        ]),
        Entry(version: "0.3.3", items: [
            "Slimmer task rows, all the same height; priority is the checkbox's color, with no badge.",
            "Section headers line up the same on every list; the Inbox's priority headers are readable.",
            "Mac: Settings sections live in the sidebar, System Settings style, with Back on top.",
            "A slightly shorter + oval, and the sync bolt sits nearer its neighbors.",
        ]),
        Entry(version: "0.3.2", items: [
            "The sync bolt's shape says its state: filled, hollow while syncing, struck through when it can't.",
            "Mac: Settings is a full page of its own, with keyboard shortcuts, data counts and theme previews.",
            "Flipboard: add a switch from the grid with the dashed + tile.",
            "Inbox groups tasks by priority; Upcoming's view options choose how many days to show.",
        ]),
        Entry(version: "0.3.1", items: [
            "A small bolt in the toolbar shows sync at a glance; tap it for Settings.",
            "Every screen has the same two controls: Upcoming jumps to today, Browse adds a Group, label or filter.",
            "iPhone: the quick-add card goes away in one motion with the keyboard.",
            "Four more themes: Nord, Tokyo Night, Mocha, Rosé.",
        ]),
        Entry(version: "0.3.0", items: [
            "Mac: date, time, reminder and every other picker open as cards inside the window, with a HITList calendar.",
            "Sync status is a small cloud icon in every screen's toolbar; tap it for Settings.",
            "iPhone: adding a task puts the card away; lists have no \"Add task\" row, just the oval +.",
            "Task rows line up: the second line is always there and the Group sits at its right end.",
            "Mac: a proper toolbar + and an outlined confirm button in the quick-add card.",
        ]),
        Entry(version: "0.2.0", items: [
            "The sync dot pulses once when a change reaches iCloud; Settings says \"Synced just now\".",
            "Check iCloud… tests the path to iCloud and reports what it found.",
            "Reminders: see permission and what's scheduled, open system settings, send a test notification.",
            "Default reminder: remind 5 min to 1 hr before every timed task that has no ! offset of its own.",
            "Morning summary: one notification a day with today's and overdue tasks.",
            "General: start screen, week start, task count on the app icon, confirm before deleting.",
            "About: the version, Copy diagnostics and this list.",
        ]),
        Entry(version: "0.1.0", items: [
            "The first TestFlight build: Inbox, Today, Upcoming, Groups, labels, filters and iCloud sync.",
        ]),
    ]

    /// The newest entry; `release.sh` refuses a release without a CHANGELOG section, and the test
    /// `testWhatsNewCoversThisVersion` fails when this list falls behind the running build (`isBehind`).
    static var current: Entry? { entries.first }

    /// Whether `a` is a later release than `b`: a later version, or a later build of the same one.
    static func isNewer(_ a: Entry, than b: Entry) -> Bool {
        if a.version != b.version { return isNewer(a.version, than: b.version) }
        return (a.build ?? 0) > (b.build ?? 0)
    }

    /// Whether the running app is newer than the newest entry: a later version, or a later build of the entry's
    /// version when the entry names its build. The release's preflight runs with the new build number, so a
    /// release without its lines here fails before anything is uploaded.
    static func isBehind(version: String, build: String, newest: Entry? = current) -> Bool {
        guard let newest else { return true }
        if version != newest.version { return isNewer(version, than: newest.version) }
        guard let covered = newest.build, let running = Int(build) else { return false }
        return running > covered
    }

    /// Whether `a` is a later version than `b` ("0.10.0" after "0.9.1").
    static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }
}

/// The What's new sheet: Done only, one group of bullet rows.
struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    var entry: WhatsNew.Entry? = WhatsNew.current

    var body: some View {
        HITSheetChrome("What's New", primaryTitle: "Done", cancelTitle: nil, background: Theme.background,
                       onPrimary: { dismiss() }) {
            if let entry {
                HITGroup("Version \(entry.label)") {
                    WhatsNewItems(entry: entry)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }
}

/// One version's bullet rows (a sparkle in the accent, then the line), for a `HITGroup`: the sheet's,
/// and the Mac About section's inline list.
struct WhatsNewItems: View {
    let entry: WhatsNew.Entry

    var body: some View {
        ForEach(entry.items, id: \.self) { item in
            HStack(alignment: .firstTextBaseline, spacing: HITSpacing.m) {
                Image(systemName: "sparkle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22)
                Text(item)
                    .font(HITType.body)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .hitRowPadding()
        }
    }
}

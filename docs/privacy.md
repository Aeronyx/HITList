---
title: HITList Privacy Policy
permalink: /privacy/
---

# HITList Privacy Policy

Effective 2026-12-31.

## Who we are

HITList is a task list app for iPhone, iPad and Mac made by George. It is in beta and is
distributed through Apple's TestFlight. In this policy "we" means George, the developer.

## What we collect

Nothing. HITList has no account system of its own, no server that receives anything from you, no analytics, no
advertising and no crash-reporting service. The app does not send your tasks, your profile or anything about how
you use it to us or to anyone else. The only way tasks leave your iCloud is the optional Claude connection
described below, which you switch on and connect yourself, a relay of your own if you set one up, and the optional Shared Tasks lists,
which you share with people you invite. Besides those to such a relay of yours, the only requests the app makes that are not to Apple are
the two described under "Looking for a newer version" and "Importing from Todoist" below: neither carries anything of yours to us.

## Where your data lives

Your tasks, Groups, labels, saved filters and your profile are stored on your device and in your own
iCloud account, in HITList's private iCloud database. Apple keeps that database; we cannot see it, read
it or reach it. It syncs to every device signed in to the same Apple account. If you are not signed in to
iCloud, your data stays on the device. Apple's handling of iCloud data is covered by
[Apple's Privacy Policy](https://www.apple.com/legal/privacy/).

## Your profile

The name and picture you set in Settings → Account are stored the same way as your tasks: in your iCloud
private database, visible only to you on your own devices. The picture is shrunk on your device (512
pixels at most) before it is saved.

## Claude (optional, off unless you turn it on)

HITList can let Claude, Anthropic's assistant, work with your tasks. It is off and hidden until you switch on
Settings → Claude → Claude integration and connect Claude yourself. While it is on, Claude can list, add, complete, reopen and edit the tasks
your privacy setting allows (everything except tasks labelled `@private`, or only tasks labelled `@claude`; one labelled `@private` is
hidden either way); hidden tasks are never shown to it. Deleting tasks and changing your Groups, labels, filters and Switchboards is a
second switch, off until you turn it on; HITList keeps a task Claude deleted for 30 days, on the device that deleted it, so that it can be
brought back (and the name of a Group, label or Switchboard it deleted that stayed for tasks hidden from Claude). An edit replaces what it changes, so HITList's reply to Claude carries a title or description that was replaced, and a
description with text in it is erased only when Claude asks for that in so many words. What Claude does with what it reads is covered by
Anthropic's terms and privacy policy, between you and Anthropic: HITList sends nothing to us or to Anthropic on its own. With the
integration on, "Copy for Claude" only puts the allowed tasks on your clipboard for you to paste wherever you choose.

Claude Desktop and Claude Code on your Mac talk to HITList on that Mac and to nothing else of ours. Claude Duet can run a shortcut you make and
choose, and asks you before each run. (If you let Duet see or control HITList's window, it sees what is on your screen, whatever the
setting.)

You can also connect your Claude account (Claude Duet, claude.ai, the Claude apps). That needs a relay you set up in a Cloudflare account of
your own; we have no part in it and cannot see it. Claude's requests and HITList's answers pass through it. A question and its answer are never
kept. A change Claude asks for is kept until one of your devices has made it, or three days have passed; how a change that had to wait ended,
until Claude has heard, or for a week. Only if you turn on "Answer while my devices sleep", it keeps a copy of the open tasks Claude may see.
Disconnect Claude in HITList deletes all of that and signs every Claude app out. The relay's own page says everything it stores.

## Shared Tasks (optional preview, off unless you turn it on)

If you switch on Shared Tasks (Browse → Shared Tasks) and create or join a shared list, that list's tasks are
stored in the list owner's iCloud account using Apple's CloudKit sharing, and everyone the owner invites can see
and change them. Each member's HITList profile name and picture, and who added or completed each task, are visible
to the other members of that list. HITList has no server of its own here either: the lists move only between the
members' devices through Apple's iCloud. Leaving a list removes your access; the owner can remove members or stop
sharing at any time. Switching Shared Tasks off keeps your lists in iCloud.

## Siri and Shortcuts

HITList's Siri phrases and Shortcuts actions run on your device and use the same data as the app. What you say
to Siri is handled by Apple under Apple's privacy policy. When you ask Siri to add or change a task, HITList gives it
the names of your Groups and the tasks that match your words, so that it can tell which one you mean.

"Add to HITList" in the share sheet keeps only what you share with it (a page's address and title, or the text you
chose) in HITList's own folder on your device until HITList opens and saves it as a task like any other; it uses no
network and reads nothing else from the app you shared from.

## Speaking a task and pasting (only when you press for it)

The microphone in quick add listens from the moment you press it until you press again, type, or stay quiet, and never
otherwise. Your device asks you first. What you say is turned into text on your device with Apple's speech recognition:
the sound is sent to no one and no recording is kept. The words go into the task's title, and nothing is added until you
add it. The first time, your device may fetch your language's speech model from Apple.

Paste in quick add's "+" menu reads your clipboard when you choose it, and not before: until then HITList asks your
device only whether there is any text on it. You can withdraw either permission in your device's settings.

## Your calendars (optional, off unless you turn them on)

If you switch on Settings → Calendar → Calendar events, HITList asks for access to your calendars and shows the
events of the calendars you pick beside your tasks in Today and Upcoming, and a tap on one shows its details.
It reads them to show them, on the device, each time they are shown, and they never leave it: they are not saved
with your tasks, synced through iCloud, put in backups or exports, shown in Spotlight, widgets or Siri, or given to
Claude. Google Calendar, Outlook and others come in through the accounts your device already has (Apple's Calendar
holds them); HITList never signs in to Google or any other calendar service and makes no network request of its own
for your calendars.

HITList writes to a calendar only when you choose Add to Calendar on a task: one event, in the calendar you picked
in Settings → Calendar, with the task's title, time, notes and a link back to the task. If events are off, it asks
only to add events, not to read them. It never changes or deletes an event afterwards, except when you tap Undo on
the "Added" message right away. Switching events off stops the reading; you can also withdraw access in your
device's settings under Privacy & Security → Calendars.

## Your companion's local time and weather (optional)

After you add your first task, HITList asks once to use your location while the app is in use, and only an
approximate one (about the size of a town). It uses it for two things only: to keep your companion on local time
where you are, and to dress it for the weather there. If you choose Don't Allow, nothing else changes, HITList
does not ask again, and your companion keeps your device's time without weather. If your device holds no answer at
all (the question was closed without one, you chose Allow Once, or your device has lost it), HITList may ask once
more, at most every thirty days; Settings → Extras → Weather says so too, and lets you answer there.

When the app comes to the front, at most once an hour, HITList gets that approximate location from your device
and makes two requests with it, both handled by Apple under [Apple's Privacy
Policy](https://www.apple.com/legal/privacy/): it asks Apple Weather (WeatherKit) whether it is raining, snowing,
stormy, cloudy, clear or a hot day there, and it asks Apple's map service (the reverse geocoder in MapKit) which time zone
that place is in. HITList shows no forecast, temperature or place name. The location is never stored, synced
through iCloud, logged, put in backups or exports, or sent anywhere else; the sky and the time zone are kept in
memory only and forgotten after three hours. Your tasks, reminders and lists always follow your device's own time
zone, never this one.

Settings → Extras → Weather switches it off, and with it off, without permission, or with Companions off, HITList
makes no location, weather or map request at all. You can also withdraw the permission in your device's settings
under Privacy & Security → Location Services → HITList.

## Notifications

Reminders, the morning summary and the app badge are scheduled by the app on your device with Apple's
notification system. HITList asks for permission at your first reminder, when you turn one of them on, or, on an iPhone or
iPad, after a card that says what it is for: showing how many tasks are due today on the app's icon. Nothing about your
reminders or that number leaves the device apart from your tasks syncing through iCloud as described above.

## Backups and exports

HITList keeps a daily backup file of your tasks in the app's own folder on your device (on iPhone and iPad
you can see it in the Files app under On My iPhone → HITList; it is part of your device backup like other
app files). Export JSON writes a file wherever you choose. These files are yours: the app never uploads
them anywhere.

## Importing from Todoist (optional, only when you start it)

Settings → iCloud & data → Import from Todoist… can read a backup file you choose, which uses no network at all,
or your Todoist account itself. For the account you paste your own Todoist API token; HITList then connects from
your device straight to Todoist (`api.todoist.com`), reads your projects, tasks, labels, filters, reminders and
comments once, and shows you what it will bring before anything is saved. The token is used for that read and kept
nowhere: not in settings, the Keychain, a file or a log. HITList never changes anything in Todoist, and nothing
passes through us. What you import becomes ordinary HITList tasks, stored and synced like any others. What Todoist
does with the request is covered by Todoist's own privacy policy.

## Looking for a newer version

When you open HITList or come back to it, on iPhone, iPad and Mac, and at most once every four hours, HITList looks up
whether a newer version has been released, so that it can tell you once and show a dot on Settings until you have it.
A build from TestFlight reads one small public file from HITList's own website (`aeronyx.github.io/HITList/version.json`,
hosted by GitHub Pages); a build from the App Store asks Apple's public App Store lookup instead. Nothing is sent but the
request itself: nothing about you, your device or your tasks, no account, no identifier, no cookies. As with any web
request, the host sees the network address it came from, which GitHub and Apple handle under their own privacy policies.
What the answer said is kept on the device, with when it was asked and which version you have been told of, and nowhere
else.

## Diagnostics and the sync log

Settings → About → Copy diagnostics puts a short text on your clipboard: the app version and build, your
device model and system version, the iCloud sync state and the last sync times, the iCloud environment, the
app's storage location on the device, whether notifications are allowed and switched on, and whether a
profile exists and has synced (never its name or picture). The sync log (Settings → iCloud → Send sync log…) records sync
activity on the device (counts, record types, times and error codes; never task titles, Group names or other
content: a task or Group is named only by its kind and the first eight characters of its id). A storage location in the sync
log starts at "~/Library/", so it never carries your Mac's user name. On iPhone and iPad, Share… makes a copy of the
log for the share sheet and removes it when the sheet closes. Neither is ever sent by the app: they reach us only if
you copy, share or save them and send them yourself.

## Beta feedback

On iPhone and iPad, Profile → Send Beta Feedback… opens a new email to the developer in your mail app, with the
app's version and build, your device model (such as "iPhone17,3", never its name) and system version filled in at the
bottom. On a Mac it only copies the developer's email address to your clipboard. Nothing is sent unless you send an
email yourself, and it contains nothing from your tasks or profile unless you type it.

## TestFlight

While HITList is in beta, Apple's TestFlight shares with us the crash reports, screenshots and feedback you
choose to send with Send Beta Feedback, plus the information Apple describes in its
[TestFlight terms](https://www.apple.com/legal/internet-services/itunes/testflight/sren/terms.html), such as
your name and email address as a tester, which builds you installed and how many sessions you had. We use it
only to fix and improve HITList.

## Children

HITList is not directed at children under 13 and we do not knowingly collect information from anyone,
children included.

## Deleting your data

Signing out of iCloud or deleting the app never deletes your iCloud data. To delete it, remove HITList's
data from iCloud: on iPhone or iPad, Settings → [your name] → iCloud → Storage (on iOS 18: Manage Account
Storage) → HITList → Delete Data from iCloud; on a Mac, System Settings → [your name] → iCloud → Manage →
HITList → Delete from iCloud. Settings → Account → Delete profile removes only your profile name and
picture.

## Changes to this policy

If this policy changes, the new version is posted on this page with a new effective date. The history of
every change is in the app's public repository.

## Contact

Use Send Beta Feedback in TestFlight, or open an issue at
[github.com/Aeronyx/HITList/issues](https://github.com/Aeronyx/HITList/issues).

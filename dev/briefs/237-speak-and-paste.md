# 237. Speak a task, and paste several (round 44)

George's words: `ROUND-44.md`: "Paste from other apps", "Microphone access" as options HITList should have; their picture of Todoist's box has a waveform button where the add button goes. The reports `ios-permissions-code` (its
brief 3) and `ios-permissions-research` are the design; what is decided here wins.

**Where they go.** Not two new buttons in the card: it has just been made smaller.
1. **The pill is the microphone while there is nothing to add.** Empty, quick add's pill was a faded arrow that did nothing. Now it shows `waveform` (accent on the pill's hollow form, not faded); from the first letter it is the arrow it
   was. A press listens: the words appear in the title as they are said, the pill is a stop button with a level that moves, and "Listening…" stands where the title's placeholder was. A second press, 2.5 s of quiet, typing, or anything that
   takes the card away stops it. **Speaking never adds the task by itself**: the pill, now the arrow, does. A press within 0.7 s after a task was added does nothing (a double click on Add must not begin to listen). Every form of the
   card, iPhone, iPad and Mac.
2. **"Paste" is the first item of the "+" menu**, there when the clipboard holds text (`hasStrings`, which asks nothing). It reads the clipboard on the tap, so iOS asks once and then shows "Paste from Other Apps" on HITList's page.
   One line goes in at the caret. **Several lines** (from the menu, or pasted into the title by ⌘V or the keyboard, which made one long title until now) ask in the card: "Add 7 tasks" · "Keep as one". Bullets, numbers and
   check boxes at the lines' starts go, ticked ones are left out, each line is read as if it were typed there, all are saved at once, and one toast says "Added 7 tasks to Inbox" with Undo.
3. **Speech stays on the device**: `SpeechAnalyzer` with `SpeechTranscriber`, else `DictationTranscriber` (iOS and macOS 26), never `SFSpeechRecognizer`. The names of Groups and labels are given to it as hints. The final words go
   through the ring's own reader (`SpokenTask.text(from:)`, `IntentActions.dictationNormalized`), then the parser lights the date and time as if typed. The language's model may have to be fetched once: "Getting speech ready…". A
   refused microphone, no model, no language: one plain line in the card, with the way to Settings where that helps.
4. The microphone is asked for at the first press only. `NSMicrophoneUsageDescription` and the Mac's `com.apple.security.device.audio-input` are on the branch. The audio session goes back to `.ambient` afterwards, or the sounds change.
   No sound of its own at the start or the end (George, brief 55).
5. Settings: "Microphone" in the group of brief 236 (`DevicePermissions`; if it is not there yet, leave the line in your report).

**Prove it without a microphone**: this Mac has the transcriber and its English model. Make recordings with `say -o`, feed them through the very same pipeline in a hosted Mac test ("buy milk tomorrow at four p m", "call the bank next
monday priority one", one with a pause), and read title, date and time. The live microphone cannot be proven here: say what is left for George. Others work in `QuickAddPopout` too (228 layout, 232 the description, 235 one line in
`save`): the pill is `addButton(canAdd:)`, the menu `plusMenu`; keep to those.

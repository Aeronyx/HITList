# 235. Rain on the Mac's creature, and a sound for an added task (round 44)

George's words: `ROUND-44.md`, third and sixth points. The report `mac-rain` is the design for the first (its option B, taken whole).

**Rain.** On George's Mac macOS holds no answer about the location, and HITList neither asks again nor says so; and an answer that arrives while the companion is on screen does not dress it.
1. An installation that has asked and finds no answer on file asks once more at the usual quiet moment, at most every thirty days; a refusal is never asked again. `docs/privacy.md` says it.
2. Settings → Extras → Weather says why there is no weather, with "Allow location…" beside it.
3. The companion is dressed when the sky changes while it is in sight, between two acts; night and day still turn only unseen.
4. The log says (kept, `notice`, on a change only) why there is no weather; never a place.
5. **A Debug build and a test host never touch Core Location on a Mac unless a launch argument says so**: they carry the real app's bundle id, and may be what lost the permission. Look for any
   `CLLocationManager` they make today, and pin it with a test.
6. A sheet of pictures of every creature in the Mac's seat, plain beside rain, awake and asleep.

**The sound of an added task.** "Adding a task should have a small sound!"
1. `Resources/Sounds/drop.caf` and `tap.caf` are on the branch: 150 and 90 ms, 7 dB under the completion's. `AddSound` beside `CompletionSound`: Drop (the default), Tap, None, under the key `delight.addSound`; played
   by the same kind of player (ambient, the silent switch mutes it, several overlap), loaded with the others after the page is up.
2. Settings → Extras: the first group is "Sounds and haptics": Completing a task, Adding a task, your own sound, Haptics. The list of an open row plays each with ▶ as now.
3. It plays once when a person adds a task from quick add (every form of the card, a shared task too, several pasted at once: one sound), at the moment it is saved: one line in `QuickAddPopout.save()`. Not for tasks
   that come from Siri, the ring, Claude, the share sheet, an import or sync, and not for a sub-task or a switch.
4. On the iPhone the tap of the pill stays the only haptic. `HingeCreakTests.testEverySoundHITListCanMakeIsKnownAndHasItsSwitch` learns of it.

# 243. Browse in the home bar, two controls at the top right, the Flipboard's new place (round 45)

George: "'Browse' simply has to be fourth home bar button on iOS; we can't hide things like Groups and Labels in a top right submenu. That being said, I also don't want Flipboard to go far away, but we can't
have more than four home bar buttons." And: "we can go back to only having Filter and Settings in the top right and thus have parity between the two platforms."

**Part 1 (decided, begin with it)**
1. The bar is Inbox, Today, Upcoming, Browse. `MobileTab.flipboard` stays a stored value that means the Flipboard wherever it was chosen (the start screen); no choice of a person's is lost.
2. Browse is a page of its own with its own stack: no Back, no push onto another tab. Its search field, chips, Groups, Labels, Completed and guide stay as they are; Settings leaves the list (it is at the top right). A second press on
   Browse goes to its top, a third puts the caret into the search field (or: say what is better). `PagePlaces` keeps its place as every page's.
3. The top right holds two controls everywhere, in this order: the page's own (Filter; New… on Browse; the Flipboard's own on the Flipboard) and Settings. The magnifying glass goes. The same distance and size as on the Mac's pill, where the
   system lets us. Every place that said "the magnifying glass at the top right" (guide, tips, What's New's current text, Siri, deep links, `docs/`) says what is true now.
4. The Duo's upright island and its title row, the iPad's sidebar, widgets, `hitlist://` addresses, Spotlight and "Open Flipboard" by Siri all still arrive.

**Part 2, the Flipboard's place.** The supervisor sends George's choice; do not begin with it before. In all three the Flipboard also stands as a card at the top of Browse, with its red and green count, so nobody has to know a gesture:
- **1, beside the Inbox**: the Inbox's title line holds two names, "Inbox" and "Flipboard", the one in front bright, the other dim. A press on the other name or a swipe across the page's empty parts, its title or from the screen's left edge turns between them
  (rows keep their own swipes). The Inbox button, pressed while the Inbox is at its top, turns too. The bar's Inbox button shows which of the two one is on. Each keeps its place.
- **2, on Today**: a slim strip under Today's title with the day's switches still to flip, flipped in place; its title opens the whole board; it is gone when all are flipped, and can be turned off.
- **3, pulled up from the bar**: an upward swipe on the bar, or a press on the small handle on it, lifts the board as a panel of half the screen over any page.

Whatever it is: one press or one swipe from where people are, never in the way of a row's swipe, a list's scroll or the system's own gestures, right with VoiceOver, Reduce Motion, a full keyboard and Dynamic Type.

**Tests.** `MobileChromeTests.testEveryScreenKeepsItsThreeControlsInTheBar`, `ScreenPillUITests` and whoever counts three now count two. GitHub's iOS 26 put 38 pt where 36 are expected for Browse's last control: measure so that both pass.
Pictures of every tab's top and bar on an iPhone 16, an iPad and a folded and open Duo go to `build.noindex/shots/243/`. The change of tab stays as fast as it is (`ROUND-43.md`, "What answers a tap is drawn before what the tap asks for").

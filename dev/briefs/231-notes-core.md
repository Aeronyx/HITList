# 231. Descriptions: Markdown read, written and edited, without a view (round 44)

George's words: `ROUND-44.md`, the point on "Descriptions". The report `descriptions` is the design; you build its section 1 (core) and section 5 (the readers). Brief 232 builds the editor on your
functions at the same time, so **the names and meanings in `HITListCore/Sources/HITListCore/Notes/` are a contract**: they stand on the branch with empty bodies. You may add to them; to change
one, keep the old one working.

1. **Reading** (`NotesText(markdown:)`), lenient, line by line, as the report lists it: bold, italic, underline (`<u>`), strikethrough, code, links and bare addresses, bullets, numbers, five levels.
   What is no Markdown is words: `5*3*2`, `snake_case`, a path with backslashes, a lone "-", "2026. A year", tables, headings, `- [ ]`, fences.
2. **Writing** (`markdown(over:)`): a line that has not changed keeps its very bytes, so opening and closing a description never writes; what is written reads back the same; no letter is ever lost, a style may be.
3. **Editing** (`NotesEditing`): Return, Tab, Backspace, typed "- " and "1. " and closing marks, the toggles, the caret kept out of a marker, renumbering as one step.
4. **`TaskNotes`**: `plain`, `firstLine`, `savedParts`.
5. **The readers**: a row's description line and its three spoken forms, search and filters (`filterNotes`), Review Inbox, Spotlight and its fingerprint (which must not change for plain text), Add to
   Calendar, Ask HITList's answer. Raw and unchanged: snapshots, Copy for Claude, Claude's tools, sync, the Todoist import. The words of Claude's tools say that a description is Markdown and name
   `<u>` for underline; run `scripts/connector-e2e.sh` after.

Speed: a row's line for every row of a list (`firstLine` of 100,000 characters costs no more than of 100), and reading and writing at each key of a 20,000-letter description under a few milliseconds:
measure both. Property tests with random strings of marks, digits, spaces, tabs, line ends (`\r\n` too), backslashes and emoji; a table of what Todoist and Claude really write.
Everything pure, Swift 6.3 (GitHub's compiler), no regular expressions in the hot paths. Offsets are UTF-16, as the text views count.

#!/bin/zsh
# What a change touches, for `scripts/test.sh changed [branch]` and for scripts/release.sh.
#
#   scripts/changed-tests.sh [<branch, tag or commit to compare with, default master>]
#       depth whole|everyday     whole when sync, Claude's tools or the import changed (WHOLE below)
#       core                     something of HITListCore changed: its suite is run whole, it takes seconds
#       mac <class>              an app test class: in a changed test file, or naming a type that a changed file declares
#       scripts                  the test and release scripts changed
#     and to stderr, for people: about how long that takes, and what it can not say
#   scripts/changed-tests.sh --depth <branch, tag or commit>      only the word: whole or everyday
#
# What is compared is this folder as it stands, uncommitted files included, with where it left the branch. A type that more than MOST
# classes name (Theme, TaskItem…) says nothing and is left out: the whole suites before a merge are for those.
set -uo pipefail
cd "${HITLIST_ROOT:-${0:A:h:h}}" || exit 2
MOST=12
# The trims of round 44 are deepest here, and a fault here costs somebody's tasks.
WHOLE='^(HITList/Models/|HITList/Services/(Sync|SyncEngine|Claude|Import)/|HITList/Services/(CloudSyncMonitor|Deduplicator|SyncState|TakeBack)\.swift|HITList/Views/Import/|HITListCore/Sources/HITListCore/(Sync/|Claude|Connector|MCP|Todoist)|HITListTests/(SyncEngine/|Sync|Claude|Todoist)|HITListCore/Tests/HITListCoreTests/(Sync/|Claude|Connector|MCP|Todoist)|dev/cloudkit/)'

only_depth=0; [[ "${1:-}" == --depth ]] && { only_depth=1; shift; }
base=$(git merge-base "${1:-master}" HEAD 2>/dev/null) || { print -u2 "no such branch, tag or commit: ${1:-master}"; exit 1; }
files=(${(f)"$( { git diff --name-only "$base" && git ls-files --others --exclude-standard; } | sort -u)"}) || exit 1

depth=everyday; print -l -- $files | grep -qE "$WHOLE" && depth=whole
if (( only_depth )); then print -- $depth; exit 0; fi
print "depth $depth"
print -l -- $files | grep -q '^HITListCore/' && print core
print -l -- $files | grep -qE '^(scripts/|ExportOptions\.plist)' && print scripts

classes_of() { sed -nE 's/^(@MainActor )?(final )?class ([A-Za-z0-9_]+) *: *[A-Za-z0-9_]*(XCTestCase|Tests).*/\3/p; s/^(@MainActor )?extension ([A-Za-z0-9_]+Tests)[ :{].*/\2/p' "$@"; }
types_of() { sed -nE 's/^(@[A-Za-z]+(\([^)]*\))? )*(public |final |private |fileprivate |nonisolated |indirect )*(struct|class|enum|actor|protocol|extension) ([A-Z][A-Za-z0-9_]+).*/\5/p' "$1" | sort -u; }
typeset -aU found wide phone
for f in $files; do
  [[ "$f" == *.swift && -f "$f" ]] || continue
  if [[ "$f" == HITListTests/* ]]; then
    names=(${(f)"$(classes_of "$f")"})
    # A file of helpers has no class of its own: whoever uses them is meant.
    (( ${#names} )) && { found+=($names); continue; }
  elif [[ "$f" != HITList/* && "$f" != HITListCore/Sources/* ]]; then continue; fi
  grep -qE '#if (os\(iOS\)|!os\(macOS\)|canImport\(UIKit\))' "$f" && phone+=("$f")
  for type in ${(f)"$(types_of "$f")"}; do
    users=(${(f)"$(grep -rlw -- "$type" HITListTests)"}); names=()
    (( ${#users} )) && names=(${(fu)"$(classes_of $users)"})
    if (( ${#names} > MOST )); then wide+=("$type"); else found+=($names); fi
  done
done
(( ${#found} )) && print -l -- "mac "${^found}

times=build.noindex/test-times-macos.tsv; seconds=0
if [[ -f $times ]]; then seconds=$(awk -F'\t' -v c=" ${(j: :)found} " 'index(c, " " $1 " ") { s += $3 } END { printf "%d", s }' $times)
elif [[ -f scripts/test-times.tsv ]]; then
  seconds=$(awk -F'\t' -v c=" ${(j: :)found} " '$1 == "macos" && index(c, " " $2 " ") { s += $4 } END { printf "%d", s }' scripts/test-times.tsv); fi
print -u2 "▸ changed since ${1:-master}: ${#files} files; ${#found} classes of the Mac's tests, about ${seconds}s one after the other; $depth depth"
(( ${#wide} )) && print -u2 "  named by too many tests to say which: ${(j:, :)wide}"
(( ${#phone} )) && print -u2 "  the iPhone's own code is in ${#phone} of them: scripts/test.sh ios runs what only it has"
exit 0

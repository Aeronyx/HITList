#!/bin/zsh
# What a change touches, for `scripts/test.sh changed [branch]` and for scripts/release.sh.
#
#   scripts/changed-tests.sh [<branch, tag or commit to compare with, default master>]
#       depth whole|everyday     whole when sync, Claude's tools, the import or dates changed (WHOLE below)
#       core                     something of HITListCore changed: its suite is run whole, it takes seconds
#       mac <class>              an app test class: in a changed test file, naming a type that a changed file declares (or declared: it may
#                                be gone), or naming the file itself, as a test that reads the sync engine's schema does
#       scripts                  the test and release scripts changed
#       untold <file>            code that no test names, or too many do: nothing here says whether it still works
#     and to stderr, for people: about how long that takes, and what it can not say
#   scripts/changed-tests.sh --depth <branch, tag or commit>      only the word: whole or everyday
#
# What is compared is this folder as it stands, uncommitted files included, with where it left the branch. A type that more than MOST
# classes name (Theme, TaskItem…) says nothing and is left out: the whole suites before a merge are for those.
set -uo pipefail
source "${0:A:h}/test-parts.sh"
cd "${HITLIST_ROOT:-${0:A:h:h}}" || exit 2
MOST=12
# The trims of round 44 are deepest here, and a fault here costs somebody's tasks: sync, all that Claude can do, the import, and the dates
# that are rewritten when the time zone or an import asks for it.
WHOLE='^(HITList/Models/|HITList/Services/(Sync|SyncEngine|Claude|Import)/|HITList/Services/(CloudSyncMonitor|Deduplicator|SyncState|TakeBack)\.swift|HITList/Services/(Dates/|Intents/AskHITListIntent)|HITListMCP/|HITList/Views/Import/|HITListCore/Sources/HITListCore/(Sync/|Claude|Connector|MCP|Todoist|DayAnchor)|HITListTests/(SyncEngine/|Sync|Claude|Connector|Todoist|Review218|DayAnchor)|HITListCore/Tests/HITListCoreTests/(Sync/|Claude|Connector|MCP|Todoist|DayAnchor)|dev/cloudkit/)'
# Words, pictures of the project's site, and what xcodegen makes: nothing of these is in the app.
WORDS='\.md$|^docs/|^dev/|^\.git|^HITList\.xcodeproj/|^LICENSE'

only_depth=0; [[ "${1:-}" == --depth ]] && { only_depth=1; shift; }
base=$(git merge-base "${1:-master}" HEAD 2>/dev/null) || { print -u2 "no such branch, tag or commit: ${1:-master}"; exit 1; }
files=(${(f)"$( { git -c core.quotepath=off diff --no-renames --name-only "$base" && git -c core.quotepath=off ls-files --others --exclude-standard; } | sort -u)"}) || exit 1

depth=everyday; print -l -- $files | grep -qE "$WHOLE" && depth=whole
if (( only_depth )); then print -- $depth; exit 0; fi
print "depth $depth"
print -l -- $files | grep -q '^HITListCore/' && print core
print -l -- $files | grep -qE '^(scripts/|ExportOptions\.plist)' && print scripts

types_of() { LC_ALL=C sed -nE 's/^(@[A-Za-z]+(\([^)]*\))? )*(public |final |private |fileprivate |nonisolated |indirect )*(struct|class|enum|actor|protocol|extension) ([A-Z][A-Za-z0-9_]+).*/\5/p' | sort -u; }
was() { git show "$base:$1" 2>/dev/null; } # the file as it was where this folder left the branch: nothing for a new one
typeset -aU found wide phone untold screens
# `named <grep argument>…`: the classes whose files say it; false when too many do or none does.
named() {
  local users=(${(f)"$(grep -rl "$@" HITListTests)"}) names=()
  (( ${#users} )) && names=(${(fu)"$(classes_of $users)"})
  (( ${#names} > MOST )) && return 2
  (( ${#names} )) && found+=($names)
}
for f in $files; do
  print -r -- "$f" | grep -qE "$WORDS" && [[ "$f" != dev/cloudkit/* ]] && continue
  [[ "$f" == HITListUITests/* ]] && { screens+=("$f"); continue; }
  [[ "$f" == (HITListCore/Tests/*|scripts/*|ExportOptions.plist) ]] && continue # core's own suite and the scripts' have them
  told=0; [[ "$f" == HITListCore/* ]] && told=1
  if [[ "$f" == HITListTests/*.swift ]]; then
    [[ -f "$f" ]] || continue # tests that are gone
    names=(${(f)"$(classes_of "$f")"})
    # A file of helpers has no class of its own: whoever uses them is meant.
    (( ${#names} )) && { found+=($names); continue; }
  fi
  if [[ "$f" == *.swift ]]; then
    [[ -f "$f" ]] && grep -qE '#if (os\(iOS\)|!os\(macOS\)|canImport\(UIKit\))' "$f" && phone+=("$f")
    for type in ${(f)"$( { [[ -f "$f" ]] && cat "$f"; was "$f"; } | types_of)"}; do
      named -w -e "$type"; case $? in 0) told=1 ;; 2) wide+=("$type") ;; esac
    done
  fi
  # By its name in quotes, alone or at the end of a path.
  named -F -e "\"${f:t}\"" -e "/${f:t}\"" && told=1
  (( told )) || untold+=("$f")
done
(( ${#found} )) && print -l -- "mac "${^found}
(( ${#untold} )) && print -l -- "untold "${^untold}

times=build.noindex/test-times-macos.tsv; seconds=0
if [[ -f $times ]]; then seconds=$(awk -F'\t' -v c=" ${(j: :)found} " 'index(c, " " $1 " ") { s += $3 } END { printf "%d", s }' $times)
elif [[ -f scripts/test-times.tsv ]]; then
  seconds=$(awk -F'\t' -v c=" ${(j: :)found} " '$1 == "macos" && index(c, " " $2 " ") { s += $4 } END { printf "%d", s }' scripts/test-times.tsv); fi
print -u2 "▸ changed since ${1:-master}: ${#files} files; ${#found} classes of the Mac's tests, about ${seconds}s one after the other; $depth depth"
(( ${#wide} )) && print -u2 "  named by too many tests to say which: ${(j:, :)wide}"
(( ${#untold} )) && print -u2 "  not judged here, no test names them or too many do: ${(j:, :)untold[1,12]}$( (( ${#untold} > 12 )) && print " and $(( ${#untold} - 12 )) more")"
(( ${#screens} )) && print -u2 "  ${#screens} of the screen tests' files: scripts/test.sh ui runs them"
(( ${#phone} )) && print -u2 "  the iPhone's own code is in ${#phone} of them: scripts/test.sh ios runs what only it has"
exit 0

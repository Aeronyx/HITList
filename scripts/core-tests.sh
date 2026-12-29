#!/bin/zsh
# HITListCore's tests, in several processes side by side (round 44). `scripts/test.sh core` calls it.
#
#   scripts/core-tests.sh [--whole] [-n N]
#
# The package is built once and its bundle run by `xctest` itself, each process with a share of the classes (`swift test --parallel` starts
# a process for every test and took longer). It passes only when every test `swift test list` names was reported exactly once
# (scripts/test-parts.sh). No second try: nothing in core waits for a window or a timer, and what it bounds it measures in processor time
# (`SyncInvariantsTests.cpuSeconds`), so a failure there is one.
#
# Environment: HITLIST_TEST_PARTS, HITLIST_TEST_LOGS and HITLIST_ROOT as for scripts/mac-tests.sh.
set -uo pipefail
unsetopt BG_NICE # the background is where everything here runs
HERE="${0:A:h}"; ROOT="${HITLIST_ROOT:-${HERE:h}}"; cd "$ROOT" || exit 2
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
source "$HERE/test-parts.sh"

N=""; WHOLE=0
while (( $# )); do
  case "$1" in
    -n) N="${2:-}"; [[ "$N" == <1-99> ]] || { print -u2 -- "-n needs a number"; exit 2; }; shift ;;
    --whole) WHOLE=1 ;;
    -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) print -u2 "unknown argument: $1"; exit 2 ;;
  esac
  shift
done
(( WHOLE )) && export HITLIST_WHOLE_TESTS=1
[[ -n "$N" ]] || N=$(fitting 8 2) || exit 2

mkdir -p "$ROOT/build.noindex/core"
RUN=$(run_folder "$ROOT/build.noindex/core") || { print "✘ core: no folder for the run"; exit 1; }
trap 'keep_logs "$RUN" core' EXIT
trap 'stop_all; print "✘ core: interrupted"; exit 130' INT TERM HUP
LAST="$ROOT/build.noindex/test-times-core"; (( WHOLE )) && LAST="$LAST-whole"
clock=$SECONDS

if ! swift build --build-tests --package-path HITListCore > "$RUN/build.log" 2>&1; then
  errors_in "$RUN/build.log"; print -- "--- the last lines ---"; tail -15 "$RUN/build.log"
  print "✘ core: the build failed, no test ran (log: $RUN/build.log)"; exit 1
fi
built=$(( SECONDS - clock ))
BUNDLE=(HITListCore/.build/debug/*.xctest(N))
(( ${#BUNDLE} == 1 )) || { print "✘ core: ${#BUNDLE} test bundles in HITListCore/.build/debug, not one"; exit 1; }

if ! swift test list --skip-build --package-path HITListCore > "$RUN/list.txt" 2> "$RUN/list.log"; then
  print "✘ core: could not list the tests (log: $RUN/list.log)"; exit 1
fi
sed -nE "s#^HITListCoreTests\.([^/]+)/([^/()]+)(\(\))?\$#\1$TAB\2#p" "$RUN/list.txt" | sort -u > "$RUN/expected.tsv"
expected=$(wc -l < "$RUN/expected.tsv" | tr -d ' ')
if (( expected == 0 || expected != $(grep -c "^HITListCoreTests\." "$RUN/list.txt") )); then
  print "✘ core: could not read the list of tests ($expected of $(grep -c "^HITListCoreTests\." "$RUN/list.txt"): $RUN/list.txt)"; exit 1
fi

SEED="$RUN/seed.tsv"; awk -F'\t' '$1 == "core" { print $2 "\t" $3 "\t" $4 }' "$HERE/test-times.tsv" > "$SEED" 2>/dev/null
share_out "$N" "$RUN" "" "$SEED" "$ROOT"/build.noindex/test-times-core.tsv(N) "$LAST.tsv"(N)
parts=()
for i in {1..$N}; do
  [[ -s "$RUN/$i.list" ]] || continue
  parts+=($i); classes=("${(@f)$(<"$RUN/$i.list")}")
  { xcrun xctest -XCTest "${(j:,:)classes/#/HITListCoreTests.}" "$BUNDLE" > "$RUN/$i.log" 2>&1; print $? > "$RUN/$i.exit"; } &
done
wait

judge "$RUN" $parts
if (( ${#failures} + ${#unreported} )); then
  errors_in "$RUN/"${^parts}.log
  (( ${#failures} )) && wrong+=("failed: ${(j:, :)failures[1,40]}")
  (( ${#unreported} )) && wrong+=("not reported: ${(j:, :)unreported[1,40]}")
fi
summary="$(tally "$RUN") in $(( SECONDS - clock ))s (build ${built}s; ${#parts} at once$( (( WHOLE )) && print "; full depth"))"
if (( ${#wrong} )); then print "✘ core: $summary: ${(j:; :)wrong}"; exit 1; fi
cut -f1,2,4 "$RUN/reported.tsv" | sort > "$LAST.tsv"
print "✔ core: $summary"

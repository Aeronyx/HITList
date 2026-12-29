#!/bin/zsh
# The Mac's app tests, in several processes side by side (round 44). `scripts/test.sh macos` calls it; by itself it takes names too:
#
#   scripts/mac-tests.sh                      # the whole suite
#   scripts/mac-tests.sh PickerTests SubtaskTests/testABlankLineIsNotKept    # only these classes or tests
#   scripts/mac-tests.sh --whole …            # at full depth (HITListTests/TestDepth.swift)
#   scripts/mac-tests.sh --no-build …         # with the tests as they were last built
#   scripts/mac-tests.sh --unsigned …         # as GitHub's runner builds them
#   scripts/mac-tests.sh --skip-unknown …     # names the Mac's tests have not (the iPhone's own) are told and left out, not refused
#   scripts/mac-tests.sh -n 4 …               # in 4 processes (else HITLIST_TEST_PARTS, else what this Mac's processors and memory take)
#
# It builds once, asks the built bundle which tests it has, shares them out by how long they took the last time, and runs the parts side
# by side: about half of the suite is waiting. Each process has settings and a store of its own (HITLIST_STORE_SUFFIX), except the first,
# which has the plain name and with it the classes that want it: three that fail without it (PLAIN), and any that says "this host runs
# on a side store" where it would skip a test. It passes only when every test of the bundle was reported exactly once, by name
# (scripts/test-parts.sh), and none was skipped for that reason.
#
# A second try: up to three tests that failed in a run that went through to its end are run once more, alone. If all of them pass then,
# the suite counts as passed; the summary names them, and their errors are kept in build.noindex/logs/second-tries.log. A crash, more than
# three or one more failure is a failure. Such a test depends on the moment and is to be looked into: the first release runs of 1.0.0
# and of 1.0.1 each stopped after twenty minutes on one, and the second of them was a fault of the app (round 42).
#
# A test that hangs is named: on stderr once a process has been at the same one for three minutes, and at Ctrl-C.
#
# Environment: HITLIST_TEST_PARTS; HITLIST_TEST_QUIET (seconds, instead of those three minutes); HITLIST_TEST_LOGS (a folder that gets the
# logs); HITLIST_TEST_DD (where it builds, default build.noindex/tests); HITLIST_ROOT (another checkout). TEST_RUNNER_* reaches the tests,
# as with xcodebuild.
set -uo pipefail
unsetopt BG_NICE # the background is where everything here runs
HERE="${0:A:h}"; ROOT="${HITLIST_ROOT:-${HERE:h}}"; cd "$ROOT" || exit 2
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
source "$HERE/test-parts.sh"

PLAIN=(AppGroupTests SeedingTests SyncRecoveryTests)
SIDE_STORE="this host runs on a side store"
N=""; BUILD=1; WHOLE=0; UNKNOWN=refuse; signing=(-allowProvisioningUpdates); only=()
while (( $# )); do
  case "$1" in
    -n) N="${2:-}"; [[ "$N" == <1-99> ]] || { print -u2 -- "-n needs a number"; exit 2; }; shift ;;
    --no-build) BUILD=0 ;;
    --whole) WHOLE=1 ;;
    --skip-unknown) UNKNOWN=skip ;;
    # xcodebuild hands TEST_RUNNER_* from its own environment (not from build settings) to the tests, here HITLIST_UNSIGNED=1: those that
    # need an entitlement skip on it. And a build there goes on past its first error, so one run names them all: its compiler is older.
    --unsigned) [[ -n "${CI:-}" ]] || { print -u2 "--unsigned is GitHub's: an app outside the sandbox makes macOS ask whoever sits at this Mac, on the screen, whether it may read the Desktop folder"; exit 2; }
                signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO -IDEBuildingContinueBuildingAfterErrors=YES)
                export TEST_RUNNER_HITLIST_UNSIGNED=1 ;;
    -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    -*) print -u2 "unknown argument: $1"; exit 2 ;;
    *) only+=("$1") ;;
  esac
  shift
done
(( WHOLE )) && export TEST_RUNNER_HITLIST_WHOLE_TESTS=1

DD="${HITLIST_TEST_DD:-$ROOT/build.noindex/tests}"; mkdir -p "$DD" "$ROOT/build.noindex/logs"
RUN=$(run_folder "$DD") || { print "✘ macos: no folder for the run in $DD"; exit 1; }
trap 'keep_logs "$RUN" macos' EXIT
doing=(); phase="build: $RUN/build.log" # the logs of the tests that run now, and before those what it does instead
interrupted() {
  deaf
  local said="$(underway "${doing[@]}")"; stop_all
  [[ -n "$said" ]] && print -r -- "$said"
  print "✘ macos: interrupted in its $phase"; exit 130
}
trap interrupted INT TERM HUP
LAST="$ROOT/build.noindex/test-times-macos"; (( WHOLE )) && LAST="$LAST-whole"
DEST="platform=macOS,arch=$(uname -m)"
clock=$SECONDS

if (( BUILD )); then
  rm -f "$DD"/Build/Products/*.xctestrun(N)
  tests_built() {
    xcodebuild build-for-testing -project HITList.xcodeproj -scheme HITList -destination "$DEST" -derivedDataPath "$DD" \
       COMPILER_INDEX_STORE_ENABLE=NO "${signing[@]}" > "$RUN/build.log" 2>&1
  }
  # Xcode links a debug app in two pieces that write one and the same dependency file. Linked anew without being compiled, as after a
  # release's new build number, the app can lose the data Siri reads (ReminderSchemasTests; 1.0.3's first release run stopped on it):
  # then once more from an empty folder.
  lacks_siris_data() {
    local app=("$DD"/Build/Products/*/HITList.app(N))
    [[ -d "$DD/Build/Intermediates.noindex" ]] && (( ${#app} )) && [[ ! -d "$app[1]/Contents/Resources/Metadata.appintents" ]]
  }
  made=1; tests_built || made=0
  if (( made )) && lacks_siris_data; then rm -rf "${DD:?}/Build"; tests_built || made=0; fi
  if (( ! made )); then
    errors_in "$RUN/build.log"; print -- "--- the last lines ---"; tail -15 "$RUN/build.log"
    print "✘ macos: the build failed, no test ran (log: $RUN/build.log)"; exit 1
  fi
fi
built=$(( SECONDS - clock ))
XCTESTRUN=("$DD"/Build/Products/*macosx*.xctestrun(Nom[1]))
(( ${#XCTESTRUN} )) || { print "✘ macos: nothing is built in $DD"; exit 1; }

# ---- the bundle's own word on which tests it has ----
# Asked every time, but for named tests of a bundle that has not been built again since it was asked.
phase="list of tests: $RUN/list.log"
LIST="$DD/tests-of-the-bundle.txt"; BINARY=("$DD"/Build/Products/*/HITList.app/Contents/PlugIns/HITListTests.xctest/Contents/MacOS/HITListTests(N))
if (( ! BUILD && ${#only} )) && [[ -s "$LIST" && ${#BINARY} == 1 && "$LIST" -nt "$BINARY" ]]; then cp "$LIST" "$RUN/list.txt" || exit 1
elif ! xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "$DEST" -derivedDataPath "$RUN/dd-list" -enumerate-tests \
     -test-enumeration-style flat -test-enumeration-format text -test-enumeration-output-path "$RUN/list.txt" > "$RUN/list.log" 2>&1; then
  print "✘ macos: could not list the tests (log: $RUN/list.log)"; exit 1
else cp "$RUN/list.txt" "$LIST" || rm -f "$LIST"; fi
others=(${(f)"$(LC_ALL=C sed -nE 's#^[[:space:]]*([^/]+)/.+$#\1#p' "$RUN/list.txt" | sort -u | grep -vx HITListTests)"})
(( ${#others} )) && { print "✘ macos: the scheme has tests of ${(j:, :)others} too, and this script runs only HITListTests: teach it first"; exit 1; }
sed -nE "s#^[[:space:]]*HITListTests/([^/]+)/([^/()]+)(\(\))?[[:space:]]*\$#\1$TAB\2#p" "$RUN/list.txt" | sort -u > "$RUN/expected.tsv"
expected=$(wc -l < "$RUN/expected.tsv" | tr -d ' ')
if (( expected == 0 || expected != $(grep -c "HITListTests/" "$RUN/list.txt") )); then
  print "✘ macos: could not read the list of tests ($expected of $(grep -c "HITListTests/" "$RUN/list.txt"): $RUN/list.txt)"; exit 1
fi
if (( ${#only} )); then
  mv "$RUN/expected.tsv" "$RUN/all.tsv"
  print -l -- $only | sort -u | awk -F'\t' -v left="$RUN/unknown.txt" '
    FILENAME == "-" { want[$1] = 1; next }
    ($1 in want) || (($1 "/" $2) in want) { print; had[$1] = 1; had[$1 "/" $2] = 1 }
    END { for (w in want) if (!(w in had)) print w > left }' - "$RUN/all.tsv" > "$RUN/expected.tsv"
  if [[ -s "$RUN/unknown.txt" ]]; then
    unknown=(${(f)"$(sort "$RUN/unknown.txt")"})
    [[ $UNKNOWN == skip ]] || { print "✘ macos: not among the Mac's tests: ${(j:, :)unknown}"; exit 1; }
    print "▸ macos: not among the Mac's tests, left out: ${(j:, :)unknown}"
  fi
  [[ -s "$RUN/expected.tsv" ]] || { print "✔ macos: 0 tests: none of these is the Mac's"; exit 0; }
fi

# ---- shared out, and run side by side ----
says=(${(f)"$(grep -rlF "$SIDE_STORE" HITListTests)"}); (( ${#says} )) && PLAIN+=(${(f)"$(classes_of $says)"})
SEED="$RUN/seed.tsv"; awk -F'\t' '$1 == "macos" { print $2 "\t" $3 "\t" $4 }' "$HERE/test-times.tsv" > "$SEED" 2>/dev/null
times=("$SEED" "$ROOT"/build.noindex/test-times-macos.tsv(N) "$LAST.tsv"(N))
if [[ -z "$N" ]]; then
  N=$(fitting 10 3) || exit 2
  # A few classes need no more processes than one for every ten seconds of them.
  if (( ${#only} )); then
    needs=$(awk -F'\t' 'FILENAME != ARGV[ARGC - 1] { t[$1, $2] = $3; next } { s += (($1, $2) in t) ? t[$1, $2] : 0.05 } END { print int(s / 10) + 1 }' "${times[@]}" "$RUN/expected.tsv")
    (( needs < N )) && N=$needs
  fi
fi
share_out "$N" "$RUN" "${(j: :)PLAIN}" "${times[@]}"

# Another checkout's tests may run at the same time: its processes have other names, eighty of them at the most on one Mac.
OWN="mactests$(( $(print -- "$ROOT" | cksum | cut -d' ' -f1) % 8 ))"
run_part() { # <name> <store suffix or ""> <class or class/test>…
  local name="$1" suffix="$2"; shift 2
  [[ -n "$suffix" ]] && export TEST_RUNNER_HITLIST_STORE_SUFFIX="$suffix"
  xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "$DEST" -derivedDataPath "$RUN/dd-$name" \
    "${@/#/-only-testing:HITListTests/}" > "$RUN/$name.log" 2>&1
  print $? > "$RUN/$name.exit"
}
parts=(); jobs=(); phase="tests"
for i in {1..$N}; do
  [[ -s "$RUN/$i.list" ]] || continue
  parts+=($i); doing+=("$RUN/$i.log"); suffix="$OWN-$i"; grep -qE "^(${(j:|:)PLAIN})(/|\$)" "$RUN/$i.list" && suffix=""
  run_part $i "$suffix" "${(@f)$(<"$RUN/$i.list")}" &
  jobs+=($!); sleep 0.3
done
(( ${#parts} )) || { print "✘ macos: the tests could not be shared out, none ran ($RUN)"; exit 1; }
tell_of_silence macos "${doing[@]}" "$RUN/again.log" &
watcher=$!
wait $jobs

# ---- the parts together ----
judge "$RUN" $parts
aside=(${(f)"$(LC_ALL=C grep -ahoE "HITListTests\.[^]]+\] : Test skipped - $SIDE_STORE" "$RUN/"${^parts}.log | sed -E 's/^HITListTests\.([^ ]+) ([^]]+)\].*/\1\/\2/' | sort -u)"})
(( ${#aside} )) && wrong+=("skipped for want of the plain store name: ${(j:, :)aside}")
summary="$(tally)"
again=($failures $unreported); note=""
if (( ${#again} )); then
  errors_in "$RUN/"${^parts}.log
  if (( ${#wrong} == 0 && ${#again} <= 3 && ${#only} == 0 )); then
    print "▸ macos: ${#failures} failed$( (( ${#unreported} )) && print ", ${#unreported} not reported"); a second try, alone: ${(j:, :)again}"
    doing=("$RUN/again.log"); ( run_part again "" "${again[@]}" )
    if [[ "$(<"$RUN/again.exit")" == 0 && "$(reported "$RUN/again.log" | awk -F'\t' '$3 == "passed" { print $1 "/" $2 }' | sort)" == "$(print -l -- $again | sort)" ]] \
       && ! has_crashed "$RUN/again.log"; then
      note="; passed on a second try, alone: ${(j:, :)again}"
      { print -- "== $(date '+%Y-%m-%d %H:%M'), macos, $(git rev-parse --short HEAD 2>/dev/null): ${note#; }"
        errors_in "$RUN/"${^parts}.log | grep -v "FAILED \*\*"; } >> build.noindex/logs/second-tries.log
    else
      errors_in "$RUN/again.log"
      well=(${(f)"$(reported "$RUN/again.log" | awk -F'\t' '$3 == "passed" { print $1 "/" $2 }')"})
      twice=(${again:|well}); (( ${#twice} )) || twice=($again)
      wrong+=("failed twice: ${(j:, :)twice}")
    fi
  else
    (( ${#failures} )) && wrong+=("failed: ${(j:, :)failures[1,40]}")
    (( ${#unreported} )) && wrong+=("not reported: ${(j:, :)unreported[1,40]}")
  fi
fi
kill $watcher 2>/dev/null
spent="$(( SECONDS - clock ))s (build ${built}s; ${#parts} at once$( (( WHOLE )) && print "; full depth"))"
if (( ${#wrong} )); then print "✘ macos: $summary in $spent: ${(j:; :)wrong}"; exit 1; fi
# How long each took, for the next time.
(( ${#only} )) || cut -f1,2,4 "${told[@]}" | sort > "$LAST.tsv"
print "✔ macos: $summary in $spent$note"

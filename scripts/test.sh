#!/bin/zsh
# HITList tests: the one way in. HITListCore, the app's tests on the Mac and on the iPhone simulator, and the screen tests.
# Prints one summary line per suite and exits non-zero if any suite fails. Runs from any directory.
#
# Usage:
#   scripts/test.sh                    # core, macos, ios
#   scripts/test.sh core macos         # any subset; core and macos run side by side where the Mac allows it
#   scripts/test.sh changed [branch]   # while working: only what the changes since a branch (default master) touch
#   scripts/test.sh ui                 # the iPhone's screen tests (XCUITest, scheme HITListUITests); never by default
#   scripts/test.sh scripts            # the tests of these scripts and of release.sh, with a pretend Xcode (seconds)
#   scripts/test.sh --whole …          # full depth: every seed, round and grown store (TestDepth); each night, and whenever sync,
#                                      # Claude's tools, the import or HITList/Services/Dates change (`changed` and
#                                      # release.sh see to that by themselves)
#   scripts/test.sh --unsigned macos   # build without signing, the way GitHub does
#   scripts/test.sh times              # writes what the last runs here took into scripts/test-times.tsv (tracked: a new checkout's start)
#
# core and macos each run in several processes (scripts/core-tests.sh, scripts/mac-tests.sh), which prove by name that every test ran
# exactly once. `scripts/mac-tests.sh SomeTests` runs named classes.
#
# Environment overrides: DEVELOPER_DIR, SIMULATOR (default "iPhone 17"), HITLIST_TEST_PARTS (processes for each of core and macos),
# HITLIST_TEST_LOGS (a folder that gets the logs; without it they are kept only when a suite fails, and the line says where),
# HITLIST_TEST_QUIET (seconds at one and the same test after which it is named; 180). Ctrl-C names the tests that were underway.
#
# A second try: up to three app tests that failed in a run that went through to its end are run once more, alone (seconds).
# If all of them pass then, the suite counts as passed; the summary names them, and their errors are printed and kept in
# build.noindex/logs/second-tries.log. A crash, a build that failed, more than three failures or one more failure is a
# failure (scripts/mac-tests.sh says why). core has none.
set -uo pipefail
unsetopt BG_NICE # the background is where everything here runs

HERE="${0:A:h}"; ROOT="${HERE:h}"
cd "$ROOT" || exit 2
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SIMULATOR="${SIMULATOR:-iPhone 17}"
source "$HERE/test-parts.sh"

signing=(-allowProvisioningUpdates)
suites=(); whole=(); unsigned=(); since=master; WHOLE=0
while (( $# )); do
  case "$1" in
    # For ios and ui here, for macos in scripts/mac-tests.sh, which says what it does.
    --unsigned) unsigned=(--unsigned); signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO); export TEST_RUNNER_HITLIST_UNSIGNED=1 ;;
    --whole) WHOLE=1 ;;
    core|macos|ios|ui|scripts) suites+=("$1") ;;
    changed) suites+=(changed); [[ "${2:-}" == (|-*|core|macos|ios|ui|scripts) ]] || { since="$2"; shift; } ;;
    times) for s in core macos; do
             last=build.noindex/test-times-$s.tsv
             if [[ -f "$last" ]]; then awk -F'\t' -v s=$s '$3 >= 0.05 { print s "\t" $0 }' "$last"
             else awk -F'\t' -v s=$s '$1 == s' "$HERE/test-times.tsv"; fi
           done > build.noindex/test-times.new && mv build.noindex/test-times.new "$HERE/test-times.tsv" && wc -l "$HERE/test-times.tsv"; exit ;;
    -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) print -u2 "unknown argument: $1 (expected core, macos, ios, ui, scripts, changed, --whole, --unsigned)"; exit 2 ;;
  esac
  shift
done
(( ${#suites} )) || suites=(core macos ios)

# HITLIST_TEST_LOGS pins the log directory (GitHub keeps it after a failure); otherwise a temp dir.
if [[ -n "${HITLIST_TEST_LOGS:-}" ]]; then LOGS="$HITLIST_TEST_LOGS"; mkdir -p "$LOGS"
else LOGS="$(mktemp -d "${${TMPDIR:-/tmp}%/}/hitlist-tests.XXXXXX")"; fi
# What was running says itself where it stood (core and macos; they need a moment), and ios and ui are asked for it here.
busy=(); alone=""
interrupted() {
  deaf
  local s i; [[ -n "$alone" ]] && s="$(underway "$alone")"; stop_all
  print; (( ${#summary} )) && print -rl -- "${summary[@]}" # what had ended before
  [[ -n "$s" ]] && print -r -- "▸ ${${alone:t}:r}"$'\n'"$s"
  for s in $busy; do
    [[ -e "$LOGS/$s.code" ]] && { finish $s; print -r -- "${summary[-1]}"; continue; } # it had ended
    for i in {1..100}; do grep -q "^✘ $s: interrupted" "$LOGS/$s.out" 2>/dev/null && break; zselect -t 10; done
    cat "$LOGS/$s.out" 2>/dev/null
  done
  print "\ninterrupted"; exit 130
}
trap interrupted INT TERM HUP
failed=0
summary=()

# The last "Executed N tests, with [S tests skipped and] F failures" line is the run total (XCTest prints
# one per test class too, and adds the skipped clause only when something was skipped).
xctest_total() {
  LC_ALL=C grep -aE 'Executed [0-9]+ tests?, with ([0-9]+ tests? skipped and )?[0-9]+ failures?' "$1" | tail -1 \
    | LC_ALL=C sed -E 's/^[[:space:]]*Executed ([0-9]+) tests?, with (([0-9]+) tests? skipped and )?([0-9]+) failures?.*/\1 tests, \4 failures, \3 skipped/; s/, +skipped$//'
}

# ---- core and macos: scripts of their own ----
# Their last line is the summary's; what they said before it (errors, a second try) is shown when they end. What can't wait, a test that
# hangs, they say on stderr.
begin() { # <suite> <script> <argument>…
  rm -f "$LOGS/$1.code"
  "${@[2,-1]}" > "$LOGS/$1.out"
  print $? > "$LOGS/$1.code"
}
finish() { # <suite>
  local said=("${(@f)$(<"$LOGS/$1.out")}") code=none
  [[ -s "$LOGS/$1.code" ]] && code=$(<"$LOGS/$1.code")
  (( ${#said} > 1 )) && print -l -- "${said[1,-2]}"
  if [[ "$code" == 0 && "${said[-1]}" == "✔ "* ]]; then summary+=("${said[-1]}"); return; fi
  failed=1
  if [[ "${said[-1]}" == "✘ "* ]]; then summary+=("${said[-1]}"); else summary+=("✘ $1: ended with $code: ${said[-1]}"); fi
}
# Side by side where neither takes the processors from the other: the Mac's tests wait for windows and timers half of the time, and a
# Mac without processors to spare makes them fail. Never on GitHub's three.
together() { (( $(sysctl -n hw.ncpu) >= 8 && $(sysctl -n hw.memsize) / 1073741824 >= 24 )); }

# ---- ios and ui: one xcodebuild ----
# `second_try <name> <log> xcodebuild test …`: the tests that failed in <log>, once more and alone; true when there were one to
# three of them, the run had ended by itself and all pass now. `retried` then names them.
retried=""
second_try() {
  local name="$1" log="$2"; shift 2
  [[ "$1 $2" == "xcodebuild test" ]] || return 1
  # The word alone too: a screen test says "HITList crashed" and goes on, and there is no proof by name here as there is for macos.
  { has_crashed "$log" || LC_ALL=C grep -aq "crashed" "$log"; } && return 1
  local failures only=() again="$LOGS/$name-second-try.log"
  # The simulator's tests are named "-[HITListTests.Class test]" as the Mac's are; the first part is needed here.
  failures=(${(f)"$(LC_ALL=C grep -ahoE "Test [Cc]ase '-\[[^] ]+ [^] ]+\]' failed \(" "$log" | sed -E "s/^[^[]*\[([^.]+)\.([^ ]+) ([^]]+)\].*/\1\/\2\/\3/" | sort -u)"})
  (( ${#failures} >= 1 && ${#failures} <= 3 )) || return 1
  only=("${failures[@]/#/-only-testing:}")
  print "▸ $name: ${#failures} failed; a second try, alone: ${(j:, :)failures}"
  xcodebuild test-without-building "${@[3,-1]}" "${only[@]}" > "$again" 2>&1 || return 1
  # Those that were asked for, all of them passed: a run of no tests at all is no answer.
  [[ "$(reported "$again" | awk -F'\t' '$3 == "passed" { print $1 "/" $2 }' | sort)" == "$(print -l -- ${failures#*/} | sort)" ]] || return 1
  retried="${(j:, :)failures}"
}

run_suite() {
  local name="$1"; shift
  local log="$LOGS/$name.log" start=$SECONDS watcher
  print "▸ $name"; : > "$log"; alone="$log"
  tell_of_silence "$name" "$log" & watcher=$!
  "$@" > "$log" 2>&1
  local code=$? counts; kill $watcher 2>/dev/null; alone=""
  counts="$(xctest_total "$log")"
  if (( code == 0 )) && [[ -z "$counts" || "$counts" == "0 tests"* ]]; then code=1; fi
  [[ -n "$counts" ]] || counts="no tests ran (build failed?)"
  if (( code != 0 )) && second_try "$name" "$log" "$@"; then
    summary+=("✔ $name: $counts in $(( SECONDS - start ))s; passed on a second try, alone: $retried")
    mkdir -p build.noindex/logs
    { print -- "== $(date '+%Y-%m-%d %H:%M'), $name, $(git rev-parse --short HEAD 2>/dev/null): passed on a second try, alone: $retried"
      errors_in "$log" | grep -v "FAILED \*\*"; } | tee -a build.noindex/logs/second-tries.log
  elif (( code == 0 )); then
    summary+=("✔ $name: $counts in $(( SECONDS - start ))s$( (( WHOLE )) && print " (full depth)")")
  else
    summary+=("✘ $name: $counts, exit $code (log: $log)")
    failed=1
    # Surface the cause right away; the full log stays on disk.
    print -- "--- $name: errors ---"
    errors_in "$log"
    print -- "--- $name: last 15 lines ---"
    tail -15 "$log"
  fi
}

# ---- what a change touches ----
classes=(); others=()
if (( ${suites[(Ie)changed]} )); then
  touched="$LOGS/changed.txt"
  "$HERE/changed-tests.sh" "$since" > "$touched" || { print -u2 "could not tell what changed since $since"; exit 2; }
  classes=(${(f)"$(sed -n 's/^mac //p' "$touched")"})
  grep -q '^depth whole' "$touched" && WHOLE=1
  others=(${suites:#changed}); suites=($others)
  grep -q '^core' "$touched" && (( ! ${suites[(Ie)core]} )) && suites+=(core)
  (( ${#classes} )) && (( ! ${suites[(Ie)macos]} )) && suites+=(macos-changed)
  grep -q '^scripts' "$touched" && (( ! ${suites[(Ie)scripts]} )) && suites+=(scripts)
  if (( ! ${#suites} )); then
    if grep -q '^untold' "$touched"; then print "▸ no test ran: code changed since $since for which no class can be picked (above); scripts/test.sh core macos runs everything"
    else print "nothing to test: no code of the app, of core or of the scripts changed since $since"; fi
    exit 0
  fi
fi
(( WHOLE )) && { whole=(--whole); export TEST_RUNNER_HITLIST_WHOLE_TESTS=1; }

core_line=("$HERE/core-tests.sh" $whole)
mac_line=("$HERE/mac-tests.sh" $whole $unsigned)
(( ${suites[(Ie)macos-changed]} )) && { mac_line+=(--skip-unknown $classes); suites=(${suites/macos-changed/macos}); }

if (( ${suites[(Ie)core]} && ${suites[(Ie)macos]} )) && together; then
  print "▸ core and macos, side by side"
  busy=(core macos)
  begin core nice -n 5 "${core_line[@]}" &
  begin macos "${mac_line[@]}" &
  wait
  busy=(); finish core; finish macos
  suites=(${${suites:#core}:#macos})
fi
for suite in "${suites[@]}"; do
  case "$suite" in
    core)    print "▸ core"; busy=(core); begin core "${core_line[@]}"; busy=(); finish core ;;
    macos)   print "▸ macos"; busy=(macos); begin macos "${mac_line[@]}"; busy=(); finish macos ;;
    scripts) print "▸ scripts"; begin scripts "$HERE/script-tests.sh"; finish scripts ;;
    ios)     run_suite ios xcodebuild test -project HITList.xcodeproj -scheme HITList \
               -destination "platform=iOS Simulator,name=$SIMULATOR" "${signing[@]}" ;;
    ui)      run_suite ui xcodebuild test -project HITList.xcodeproj -scheme HITListUITests \
               -destination "platform=iOS Simulator,name=$SIMULATOR" "${signing[@]}" ;;
  esac
done

print
print -l -- "${summary[@]}"
# Keep logs when a caller pinned the directory; otherwise clean up on success.
(( failed )) || [[ -n "${HITLIST_TEST_LOGS:-}" ]] || rm -rf "$LOGS"
exit $failed

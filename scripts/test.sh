#!/bin/zsh
# HITList tests: HITListCore `swift test`, then the app test bundle on macOS and the iPhone simulator.
# Prints one summary line per suite and exits non-zero if any suite fails. Runs from any directory.
#
# Usage:
#   scripts/test.sh                    # core, macos, ios
#   scripts/test.sh core macos         # any subset, in the order given
#   scripts/test.sh ui                 # the iPhone UI tests (XCUITest, scheme HITListUITests); never by default
#   scripts/test.sh --unsigned macos   # build without signing, the way CI does
#
# Environment overrides: DEVELOPER_DIR, SIMULATOR (default "iPhone 17").
# Full logs go to a temporary directory; its path is printed when a suite fails.
#
# A second try: up to three app tests that failed in a run that went through to its end are run once more, alone (seconds).
# If all of them pass then, the suite counts as passed; the summary names them, and their errors are printed and kept in
# build.noindex/logs/second-tries.log. A crash, a build that failed, more than three failures or one more failure is a
# failure. Such a test depends on the moment and is to be looked into: the first release runs of 1.0.0 and of 1.0.1 each
# stopped after twenty minutes on one, and the second of them was a fault of the app (round 42).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SIMULATOR="${SIMULATOR:-iPhone 17}"

signing=(-allowProvisioningUpdates)
# On GitHub's runner a build goes on past its first error, so one run names them all: its compiler is older than the one the
# app is written with, and a run takes half an hour.
building=()
suites=()
for arg in "$@"; do
  case "$arg" in
    # xcodebuild forwards TEST_RUNNER_* from its own environment (not from build settings) to the test
    # process as HITLIST_UNSIGNED=1; tests that need an entitlement skip on it.
    --unsigned) signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO); export TEST_RUNNER_HITLIST_UNSIGNED=1
                building=(-IDEBuildingContinueBuildingAfterErrors=YES) ;;
    core|macos|ios|ui) suites+=("$arg") ;;
    *) print -u2 "unknown argument: $arg (expected core, macos, ios, ui, --unsigned)"; exit 2 ;;
  esac
done
(( ${#suites} )) || suites=(core macos ios)

# HITLIST_TEST_LOGS pins the log directory (CI uploads it as an artifact); otherwise a temp dir.
if [[ -n "${HITLIST_TEST_LOGS:-}" ]]; then LOGS="$HITLIST_TEST_LOGS"; mkdir -p "$LOGS"
else LOGS="$(mktemp -d "${${TMPDIR:-/tmp}%/}/hitlist-tests.XXXXXX")"; fi
failed=0
summary=()

# The last "Executed N tests, with [S tests skipped and] F failures" line is the run total (XCTest prints
# one per test class too, and adds the skipped clause only when something was skipped).
xctest_total() {
  grep -E 'Executed [0-9]+ tests?, with ([0-9]+ tests? skipped and )?[0-9]+ failures?' "$1" | tail -1 \
    | sed -E 's/^[[:space:]]*Executed ([0-9]+) tests?, with (([0-9]+) tests? skipped and )?([0-9]+) failures?.*/\1 tests, \4 failures, \3 skipped/; s/, +skipped$//'
}

# What the app and its Core Data log while they are tested is left out: the tests that break a store on purpose make hundreds
# of such lines, and they hid the one that counted (round 41).
errors_in() {
  grep -E "(^|: )(error|fatal error): |xcodebuild: error|Testing failed|\*\* (BUILD|TEST) FAILED" "$1" \
    | grep -vE '^CoreData: |^[0-9]{4}-[0-9-]+ [0-9:.+-]+ HITList\[[0-9]+:[0-9a-f]+\] ' | sort -u | head -120
}

# `second_try <name> <log> xcodebuild test …`: the tests that failed in <log>, once more and alone; true when there were one to
# three of them, the run had ended by itself and all pass now. `retried` then names them.
retried=""
second_try() {
  local name="$1" log="$2"; shift 2
  [[ "$1 $2" == "xcodebuild test" ]] || return 1
  grep -qE "Restarting after|crashed|Early unexpected exit|[Tt]est runner .*(exited|hung)" "$log" && return 1
  local failures only=() again="$LOGS/$name-second-try.log"
  failures=("${(@f)$(sed -nE "s/^Test [Cc]ase '-\[([A-Za-z0-9_]+)\.([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]' failed .*/\1\/\2\/\3/p" "$log" | sort -u)}")
  failures=(${failures:#})
  (( ${#failures} >= 1 && ${#failures} <= 3 )) || return 1
  only=("${failures[@]/#/-only-testing:}")
  print "▸ $name: ${#failures} failed; a second try, alone: ${(j:, :)failures}"
  xcodebuild test-without-building "${@[3,-1]}" "${only[@]}" > "$again" 2>&1 || return 1
  # As many as were asked for, all of them passed: a run of no tests at all is no answer.
  (( $(grep -cE "^Test [Cc]ase '-\[[^]]+\]' passed " "$again") == ${#failures} )) || return 1
  retried="${(j:, :)failures}"
}

run_suite() {
  local name="$1"; shift
  local log="$LOGS/$name.log" start=$SECONDS
  print "▸ $name"
  "$@" > "$log" 2>&1
  local code=$? counts
  counts="$(xctest_total "$log")"
  [[ -n "$counts" ]] || counts="no tests ran (build failed?)"
  if (( code != 0 )) && second_try "$name" "$log" "$@"; then
    summary+=("✔ $name: $counts in $(( SECONDS - start ))s; passed on a second try, alone: $retried")
    mkdir -p build.noindex/logs
    { print -- "== $(date '+%Y-%m-%d %H:%M'), $name, $(git rev-parse --short HEAD 2>/dev/null): passed on a second try, alone: $retried"
      errors_in "$log" | grep -v "TEST FAILED"; } | tee -a build.noindex/logs/second-tries.log
  elif (( code == 0 )); then
    summary+=("✔ $name: $counts in $(( SECONDS - start ))s")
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

for suite in "${suites[@]}"; do
  case "$suite" in
    core)  run_suite core swift test --package-path HITListCore ;;
    macos) run_suite macos xcodebuild test -project HITList.xcodeproj -scheme HITList \
             -destination 'platform=macOS' "${building[@]}" "${signing[@]}" ;;
    ios)   run_suite ios xcodebuild test -project HITList.xcodeproj -scheme HITList \
             -destination "platform=iOS Simulator,name=$SIMULATOR" "${signing[@]}" ;;
    ui)    run_suite ui xcodebuild test -project HITList.xcodeproj -scheme HITListUITests \
             -destination "platform=iOS Simulator,name=$SIMULATOR" "${signing[@]}" ;;
  esac
done

print
print -l -- "${summary[@]}"
# Keep logs when a caller pinned the directory (CI uploads them); otherwise clean up on success.
(( failed )) || [[ -n "${HITLIST_TEST_LOGS:-}" ]] || rm -rf "$LOGS"
exit $failed

#!/bin/zsh
# The tests of the scripts themselves: `scripts/test.sh scripts` (half a minute, nothing is built).
#
# Each case runs the real scripts in a small repository of its own, made in a temporary folder, with a pretend Xcode first in PATH: it
# lists made-up tests, writes the logs a run would write, and goes wrong as the case says. release.sh is run whole that way, with a pretend
# altool that only notes what it was given. Nothing here reaches Apple, the real store, a simulator or this checkout.
set -uo pipefail
unsetopt BG_NICE
HERE="${0:A:h}"; REPO="${HERE:h}"
LAB="$(mktemp -d "${${TMPDIR:-/tmp}%/}/hitlist-script-tests.XXXXXX")"
trap 'rm -rf "$LAB"' EXIT
trap 'exit 130' INT TERM HUP
mkdir -p "$LAB/bin" "$LAB/repo" "$LAB/said"

# ---- the pretend Xcode ----------------------------------------------------------------------------
# PRETEND_…: FAIL, LEAVE_OUT and FAIL_TORN once (not when run again), ALWAYS_FAIL and NEVER_TOLD each time, TWICE, CRASH, HANGS, each a "Class/test";
# ODD_EXIT, NO_BUILD, NO_LIST; IOS: fails, crashes or nothing; ARCHIVE_ios and ARCHIVE_macos: compile, stopped (once), gone (each time), late or hangs; HANG_TILL_SAID: until the script has named the test, else a minute; NO_SIRI, OLD_BUILD, OLD_WIDGET, SANDBOX, SIGNING.
cat > "$LAB/bin/pretend-tests" <<'P'
#!/bin/zsh
# pretend-tests <bundle> <again: 0|1> <Class or Class/test>…: the log of a run of these
bundle=$1 again=$2; shift 2; bad=0 ran=0
[[ $bundle == HITListTests ]] && all="$LAB/mac.txt" || all="$LAB/core.txt"
for what in $@; do for t in $(grep -E "^$what(/|\$)" $all); do
  name="'-[$bundle.${t%/*} ${t#*/}]'"
  print -- "$t suffix=${HITLIST_STORE_SUFFIX:-} whole=${HITLIST_WHOLE_TESTS:-} schema=${HITLIST_CLOUDKIT_SCHEMA:+yes}" >> $NOTES/ran
  print "Test Case $name started."
  if [[ $t == EpsilonTests/testOne && -n ${HITLIST_STORE_SUFFIX:-} ]]; then
    print "/made/up/EpsilonTests.swift:3: -[$bundle.EpsilonTests testOne] : Test skipped - this host runs on a side store"; print "Test Case $name skipped (0.001 seconds)."; (( ran++ )); continue; fi
  has() { [[ " ${(P)1:-} " == *" $t "* ]]; }
  if has PRETEND_CRASH; then print "Fatal error: Index out of range"; [[ $bundle == HITListTests ]] || exit 133
    print "\nRestarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.\n"; (( bad++, ran++ )); continue; fi
  has PRETEND_NEVER_TOLD && continue
  (( ran++ ))
  has PRETEND_HANGS && { print $$ > $NOTES/hangs; for i in {1..600}; do [[ -n ${PRETEND_HANG_TILL_SAID:-} ]] && grep -q " s now in $t" $NOTES/out && break; sleep 0.1; done; }
  (( ! again )) && has PRETEND_LEAVE_OUT && { print "Test Case $name pas2026-12-28 18:58:50.1-0500 HITList[1:2] [sync] something\nsed (0.030 seconds)."; continue; }
  (( ! again )) && has PRETEND_FAIL_TORN && { print "Test Case $name fai2026-12-28 18:58:50.1-0500 HITList[1:2] [AQ] something\nled (0.030 seconds)."; (( bad++ )); continue; }
  if has PRETEND_ALWAYS_FAIL || { (( ! again )) && has PRETEND_FAIL; }; then
    print "/made/up/${t%/*}.swift:12: error: -[$bundle.${t%/*} ${t#*/}] : XCTAssertEqual failed"; print "Test Case $name failed (0.020 seconds)."; (( bad++ )); continue; fi
  # As a real log has it now and then: the result behind what the app was just writing.
  [[ $t == */testLate ]] && print -n "HITList[1:2] [Common] connection invalidated o"
  print "Test Case $name passed (0.010 seconds)."
  has PRETEND_TWICE && print "Test Case $name passed (0.010 seconds)."
done; done
print "\t Executed $ran tests, with $bad failures (0 unexpected) in 1.0 (1.1) seconds"
(( bad )) && exit 65; exit ${PRETEND_ODD_EXIT:-0}
P
cat > "$LAB/bin/xcodebuild" <<'P'
#!/bin/zsh
all="$*"
get() { local n=$1 i; shift; i=${@[(ie)$n]}; print -r -- "${@[i+1]:-}"; }
case "$all" in
  *-exportArchive*)
    print "export $(get -archivePath "$@")" >> $NOTES/xcode; from=$(get -archivePath "$@"); out=$(get -exportPath "$@"); mkdir -p $out
    if [[ -n ${PRETEND_SIGNING:-} ]]; then print "error: exportArchive No Accounts"; exit 70; fi
    [[ -d $from/app ]] || { print "error: no archive"; exit 66; }
    if [[ -e $from/app/Payload ]]; then (cd $from/app && zip -qr $out/HITList.ipa Payload); else (cd $from/app && tar cf $out/HITList.pkg com.trammells.hitlist.pkg); fi ;;
  archive*)
    p=ios; [[ "$(get -destination "$@")" == *macOS ]] && p=macos
    dd=$(get -derivedDataPath "$@"); print "archive $p begins, folder holds $(ls $dd | wc -l | tr -d ' ')" >> $NOTES/xcode; touch $dd/built
    tries=$NOTES/archive-$p; print >> $tries; how="PRETEND_ARCHIVE_$p"; how=${(P)how:-}
    [[ $p == macos ]] && sleep ${PRETEND_SLOW:-0.5}
    case $how in
      compile) print "/made/up/File.swift:3:7: error: cannot find 'x' in scope"; exit 65 ;;
      stopped) (( $(wc -l < $tries) == 1 )) && { print "Compiling…"; exit 75; } ;;
      gone) print "Compiling…"; exit 75 ;;
      hangs) print $$ > $NOTES/hangs; sleep 60 ;;
    esac
    $LAB/bin/pretend-app $p "$(get -archivePath "$@")/app"
    print "archive $p ends" >> $NOTES/xcode
    if [[ $how == late ]]; then print "error: something after the archive was there"; exit 65; fi ;;
  build-for-testing*)
    print "build ${all}" >> $NOTES/xcode; [[ -n ${PRETEND_NO_BUILD:-} ]] && { print "/made/up/File.swift:3:7: error: cannot find 'x' in scope\n** TEST BUILD FAILED **"; exit 65; }
    dd=$(get -derivedDataPath "$@"); mkdir -p $dd/Build/Products; touch $dd/Build/Products/HITList_macosx27.2-arm64.xctestrun ;;
  *-enumerate-tests*)
    [[ -n ${PRETEND_NO_LIST:-} ]] && { print "xcodebuild: error: no"; exit 70; }
    { print "Plan"; sed 's#^#    HITListTests/#; s#$#()#' $LAB/mac.txt; } > "$(get -test-enumeration-output-path "$@")" ;;
  "test "*)
    print "iPhone: $all" >> $NOTES/xcode; ended() { print "\t Executed $1 tests, with $2 failures (0 unexpected) in 1.0 (1.1) seconds"; }
    case ${PRETEND_IOS:-} in
      "") pretend-tests HITListTests 0 AlphaTests; ended 3 0 ;;
      fails) PRETEND_FAIL=AlphaTests/testLate pretend-tests HITListTests 0 AlphaTests | sed "s/^Test Case \(.*\) failed/connection invalidated oTest Case \1 failed/"; ended 3 1; exit 65 ;;
      crashes) PRETEND_FAIL=AlphaTests/testLate pretend-tests HITListTests 0 AlphaTests; print "AlphaTests.swift:3: error: HITList crashed in Page.body"; ended 3 1; exit 65 ;;
      nothing) ended 0 0 ;;
    esac ;;
  test-without-building*)
    # xcodebuild hands TEST_RUNNER_X to the tests as X
    export HITLIST_STORE_SUFFIX="${TEST_RUNNER_HITLIST_STORE_SUFFIX:-}" HITLIST_WHOLE_TESTS="${TEST_RUNNER_HITLIST_WHOLE_TESTS:-}" HITLIST_CLOUDKIT_SCHEMA="${TEST_RUNNER_HITLIST_CLOUDKIT_SCHEMA:-}"
    again=0; [[ $all == *dd-again* || $all == *platform=iOS* ]] && again=1; only=(${(M)@:#-only-testing:*}); pretend-tests HITListTests $again ${only#-only-testing:HITListTests/} ;;
  *) print "xcodebuild: error: the pretend Xcode does not know: $all"; exit 64 ;;
esac
P
cat > "$LAB/bin/pretend-app" <<'P'
#!/bin/zsh
# pretend-app <ios|macos> <folder>: an app as release.sh looks at one, with this checkout's version
p=$1 to=$2; version=$(sed -nE 's/^ *MARKETING_VERSION: "(.*)"/\1/p' project.yml); build=$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: (.*)/\1/p' project.yml)
if [[ $p == ios ]]; then app=$to/Payload/HITList.app; in=""; else app=$to/com.trammells.hitlist.pkg/Payload/HITList.app; in=Contents/; fi
plist() { mkdir -p ${1:h}; print "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>$version</string><key>CFBundleVersion</key><string>$2</string>$3</dict></plist>" > $1; }
plist $app/${in}Info.plist ${PRETEND_OLD_BUILD:-$build}
plist $app/${in}PlugIns/HITListWidgets.appex/${in}Info.plist ${PRETEND_OLD_WIDGET:-$build}
plist $app/${in}PlugIns/HITListShare.appex/${in}Info.plist $build "<key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.share-services</string><key>NSExtensionAttributes</key><dict><key>NSExtensionActivationRule</key><dict><key>a</key><string>b</string></dict></dict></dict>"
[[ $p == ios ]] && { touch $app/PlugIns/HITListShare.appex/ShareJavaScript.js; mkdir -p $app/Metadata.appintents; [[ -n ${PRETEND_NO_SIRI:-} ]] || touch $app/Metadata.appintents/nlu.lzfse; }
box="<key>com.apple.security.app-sandbox</key><true/>"; group="<key>com.apple.security.application-groups</key><array/>"
print "$box$group" | tee $app/${in}PlugIns/HITListWidgets.appex/entitlements > $app/${in}PlugIns/HITListShare.appex/entitlements
print "$box$group<key>com.apple.developer.icloud-container-environment</key><string>${PRETEND_CLOUD:-Production}</string><key>aps-environment</key><string>production</string>" > $app/entitlements
P
print '#!/bin/zsh\ncat "${@[-1]}/entitlements"' > "$LAB/bin/codesign"
print '#!/bin/zsh\nmkdir -p "$3" && tar xf "$2" -C "$3"' > "$LAB/bin/pkgutil"
print '#!/bin/zsh\nsed -nE "s/^ *CURRENT_PROJECT_VERSION: /build /p" project.yml > HITList.xcodeproj/project.pbxproj' > "$LAB/bin/xcodegen"
cat > "$LAB/bin/swift" <<'P'
#!/bin/zsh
case "$*" in
  build*) [[ -n ${PRETEND_NO_CORE_BUILD:-} ]] && { print "/made/up/Core.swift:3:7: error: cannot find 'x' in scope"; exit 1; }; mkdir -p HITListCore/.build/debug/HITListCorePackageTests.xctest ;;
  "test list"*) sed 's/^/HITListCoreTests./' $LAB/core.txt ;;
  *) print "the pretend swift does not know: $*"; exit 64 ;;
esac
P
cat > "$LAB/bin/xcrun" <<'P'
#!/bin/zsh
case "$1 ${2:-}" in
  "xctest "*) pretend-tests HITListCoreTests 0 ${${(s:,:)3}#HITListCoreTests.}; c=$?; (( c == 65 )) && c=1; exit $c ;;
  "cktool export-schema") cp ${PRETEND_SCHEMA:-dev/cloudkit/sync-engine.ckdb} "${@[-1]}" ;;
  "altool --upload-app") print "$6" >> $NOTES/uploads; print "Delivery UUID: made-up"; [[ "$6" == "${PRETEND_NO_UPLOAD:-}" ]] && { print "ERROR: no"; exit 1; }; exit 0 ;;
  *) print "the pretend xcrun does not know: $*"; exit 64 ;;
esac
P
chmod +x "$LAB"/bin/*
for c in Alpha Beta Gamma Delta Epsilon Zeta AppGroup; do print -l ${c}Tests/{testOne,testTwo,testLate}; done > "$LAB/mac.txt"
for c in Merge Parser Rule; do print -l ${c}Tests/{testOne,testTwo}; done > "$LAB/core.txt"

# ---- a small repository like this one ----------------------------------------------------------------
( cd "$LAB/repo" && mkdir -p scripts dev/cloudkit Config HITList/Services/Sync HITList.xcodeproj HITListTests docs
  cp "$REPO"/scripts/{test,mac-tests,core-tests,changed-tests,test-parts,release}.sh scripts/ && cp "$REPO/ExportOptions.plist" .
  cp "$REPO/dev/cloudkit/sync-engine.ckdb" dev/cloudkit/
  print 'macos\tAlphaTests\ttestOne\t1' > scripts/test-times.tsv
  print 'settings:\n  base:\n    CURRENT_PROJECT_VERSION: 7\n    MARKETING_VERSION: "1.0.0"\n  info:\n    CFBundleVersion: "7"\n    CFBundleShortVersionString: "1.0.0"' > project.yml
  print '# Changes\n\n## 1.0.1\n\nNew.\n\n## 1.0.0 (8)\n\nNew.' > CHANGELOG.md
  print 'build.noindex/\nConfig/Local.xcconfig\n.build/' > .gitignore
  print 'HIT_FEEDBACK_ADDRESS = someone@example.com\nASC_KEY_ID = made-up\nASC_ISSUER_ID = made-up' > Config/Local.xcconfig
  print '{}' > docs/version.json; print plist > HITList/Info.plist; print 'build 7' > HITList.xcodeproj/project.pbxproj
  print 'struct Engine {}' > HITList/Services/Sync/Engine.swift; print 'struct Page {}' > HITList/Page.swift; print 'struct Theme {}' > HITList/Theme.swift
  print 'final class AlphaTests: XCTestCase { let page = Page() }' > HITListTests/AlphaTests.swift
  print 'final class BetaTests: XCTestCase { let engine = Engine() }' > HITListTests/BetaTests.swift
  print 'final class EpsilonTests: XCTestCase { func testOne() throws { try XCTSkipUnless(isMain, "this host runs on a side store") } }' > HITListTests/EpsilonTests.swift
  git init -q -b master . && git config user.name Tests && git config user.email tests@example.com && git config commit.gpgsign false
  git add -A && git commit -qm "The last release" && git tag build-7 )

# ---- the cases ------------------------------------------------------------------------------------
# Each in a copy of the repository, a dozen at a time side by side; what does not hold is written down by `no`.
no() { print -- "$*" >> "$NOTES/wrong"; }
says() { grep -qE -- "$1" "$NOTES/out" || no "does not say: $1"; }
never() { grep -qE -- "$1" "$NOTES/out" && no "says: $1"; return 0; }
ends() { [[ "$code" == "$1" ]] || no "ended with $code, not $1"; }
run() { "$@" > "$NOTES/out" 2>&1; code=$?; }
uploads() { [[ "$(tr '\n' ' ' < "$NOTES/uploads")" == "$1" ]] || no "uploaded '$(tr '\n' ' ' < "$NOTES/uploads")', not '$1'"; }
clean() { [[ -z "$(git status --porcelain)" && "$(<HITList.xcodeproj/project.pbxproj)" == "build 7" ]] || no "the folder was left changed: $(git status --porcelain | tr '\n' ' ')"; }
no_archive() { [[ -e "$NOTES/archive-ios" || -e "$NOTES/archive-macos" ]] && no "an archive was begun"; return 0; }
exported() { [[ "$(grep -c "^export .*/build.noindex/archives" "$NOTES/xcode")" == "$1" ]] || no "exported $(grep -c '^export' "$NOTES/xcode"), not $1"; }

# `instead <command> <lines of sh>`: this in the command's place, for one case. $LAB/bin has the pretend one, if there is one.
instead() { mkdir -p "$NOTES/bin"; print -r -- "#!/bin/sh"$'\n'"$2" > "$NOTES/bin/$1"; chmod +x "$NOTES/bin/$1"; export PATH="$NOTES/bin:$PATH"; }

# A release (or `ctrl_c <command>…`) in a process group of its own, as a terminal's is, that hears Ctrl-C once something in it hangs; nothing
# of it may go on. `ctrl_c twice`: and once more while it puts things back.
ctrl_c() {
  local -a what; what=("${@:#twice}"); (( ${#what} )) || what=(scripts/release.sh --version 1.0.1 --quick)
  perl -e 'setpgrp(0, 0); $SIG{INT} = "DEFAULT"; exec @ARGV' "${what[@]}" > "$NOTES/out" 2>&1 & local pid=$! i
  for i in {1..400}; do [[ -s "$NOTES/hangs" ]] && break; sleep 0.1; done
  sleep 0.5; kill -INT -- -$pid; [[ "${1:-}" == twice ]] && { sleep 0.7; kill -INT -- -$pid 2>/dev/null; }
  wait $pid; code=$?; sleep 1
  kill -0 $(<"$NOTES/hangs") 2>/dev/null && no "something goes on"; return 0
}

typeset -A CASE
CASE=(
# the Mac's tests
"mac: all pass" 'run scripts/mac-tests.sh; ends 0; says "^✔ macos: 21 tests, 0 failures in"; says "3 at once"
  [[ "$(cut -d" " -f1 $NOTES/ran | sort)" == "$(sort $LAB/mac.txt)" ]] || no "not every test ran once"
  grep -E "AppGroupTests|EpsilonTests" $NOTES/ran | grep -qv "suffix= " && no "one that wants the plain store name had another"
  (( $(sed "s/.*suffix=//; s/ .*//" $NOTES/ran | sort -u | wc -l) == 3 )) || no "the processes shared a store name"'
"mac: a test left out" 'export PRETEND_NEVER_TOLD="GammaTests/testTwo"; run scripts/mac-tests.sh; ends 1; says "^✘ macos: 20 tests"; says "GammaTests/testTwo"'
"mac: a line torn by another" 'export PRETEND_LEAVE_OUT="GammaTests/testTwo"; run scripts/mac-tests.sh; ends 0; says "0 failed, 1 not reported; a second try, alone: GammaTests/testTwo"; says "^✔ macos: .*passed on a second try, alone: GammaTests/testTwo"'
"mac: a line torn beside a failure" 'export PRETEND_LEAVE_OUT="GammaTests/testTwo" PRETEND_FAIL="AlphaTests/testTwo"; run scripts/mac-tests.sh -n 1; ends 0; says "1 failed, 1 not reported; a second try, alone: AlphaTests/testTwo, GammaTests/testTwo"; never "a crash"'
"mac: the failure is the torn line" 'export PRETEND_FAIL_TORN="GammaTests/testTwo"; run scripts/mac-tests.sh; ends 0; says "0 failed, 1 not reported; a second try, alone: GammaTests/testTwo"; never "a crash"'
"mac: a torn line, and an end that is none of its doing" 'export PRETEND_LEAVE_OUT="GammaTests/testTwo" PRETEND_ODD_EXIT=70; run scripts/mac-tests.sh -n 1; ends 1; says "ended with 70 and names no failure"; never "second try"'
"mac: a process that stops without a word" 'export PRETEND_NEVER_TOLD="GammaTests/testTwo" PRETEND_FAIL="AlphaTests/testTwo"; run scripts/mac-tests.sh -n 1; ends 1; says "a crash in process 1 \(exit 65\) during GammaTests/testTwo, 1 not reported"; never "second try"'
"mac: four left out" 'export PRETEND_LEAVE_OUT="GammaTests/testTwo BetaTests/testOne BetaTests/testTwo AlphaTests/testOne"; run scripts/mac-tests.sh; ends 1; says "^✘ macos: 17 tests.*not reported: "; never "second try"'
"mac: one reported twice" 'export PRETEND_TWICE="GammaTests/testTwo"; run scripts/mac-tests.sh; ends 1; says "^✘ macos: .*reported twice: GammaTests/testTwo"; never "second try"'
"mac: a crash" 'export PRETEND_CRASH="DeltaTests/testOne"; run scripts/mac-tests.sh; ends 1; says "^✘ macos: .*a crash in process [0-9]+ \(exit 65\) during DeltaTests/testOne, 1 not reported"; never "second try"'
"mac: a crash beside one failure" 'export PRETEND_CRASH="DeltaTests/testOne" PRETEND_FAIL="AlphaTests/testTwo"; run scripts/mac-tests.sh; ends 1; says "a crash in process"; says "failed: AlphaTests/testTwo"; never "second try"'
"mac: one failure that passes alone" 'export PRETEND_FAIL="AlphaTests/testTwo"; run scripts/mac-tests.sh; ends 0; says "a second try, alone: AlphaTests/testTwo"; says "AlphaTests.swift:12: error"; says "^✔ macos: 21 tests, 1 failures in .*passed on a second try, alone: AlphaTests/testTwo"
  grep -q "AlphaTests/testTwo" build.noindex/logs/second-tries.log || no "not written down"'
"mac: one that fails twice" 'export PRETEND_ALWAYS_FAIL="AlphaTests/testTwo"; run scripts/mac-tests.sh; ends 1; says "^✘ macos: .*failed twice: AlphaTests/testTwo"'
"mac: three failures" 'export PRETEND_FAIL="AlphaTests/testTwo BetaTests/testOne GammaTests/testLate"; run scripts/mac-tests.sh; ends 0; says "3 failed; a second try"'
"mac: four failures" 'export PRETEND_FAIL="AlphaTests/testTwo BetaTests/testOne GammaTests/testLate ZetaTests/testOne"; run scripts/mac-tests.sh; ends 1; says "^✘ macos: 21 tests, 4 failures.*failed: "; never "second try"'
"mac: a process that ends badly and says nothing" 'export PRETEND_ODD_EXIT=70; run scripts/mac-tests.sh; ends 1; says "ended with 70 and names no failure"; never "second try"'
"mac: the build fails" 'export PRETEND_NO_BUILD=1; run scripts/mac-tests.sh; ends 1; says "File.swift:3:7: error"; says "^✘ macos: the build failed, no test ran"; [[ -e $NOTES/ran ]] && no "tests ran"'
"mac: no list" 'export PRETEND_NO_LIST=1; run scripts/mac-tests.sh; ends 1; says "could not list the tests"'
"mac: skipped on a side store" 'rm HITListTests/EpsilonTests.swift; run scripts/mac-tests.sh; ends 1; says "^✘ macos: 21 tests, 0 failures, 1 skipped.*skipped for want of the plain store name: EpsilonTests/testOne"'
"mac: unsigned" 'export CI=; run scripts/mac-tests.sh --unsigned; ends 2; [[ -e $NOTES/ran ]] && no "tests ran"; export CI=true; run scripts/mac-tests.sh --unsigned; ends 0; grep -q "CODE_SIGNING_ALLOWED=NO" $NOTES/xcode || no "signed"'
"mac: named ones" 'run scripts/mac-tests.sh BetaTests AlphaTests/testTwo AppGroupTests/testOne; ends 0; says "^✔ macos: 5 tests"
  (( $(wc -l < $NOTES/ran) == 5 )) || no "ran others too"; grep -q "AppGroupTests/testOne suffix= " $NOTES/ran || no "AppGroupTests had a store name of its own"'
"mac: a name that is none" 'run scripts/mac-tests.sh BetaTests PhoneTests; ends 1; says "not among the Mac.s tests: PhoneTests"; [[ -e $NOTES/ran ]] && no "tests ran"; run scripts/mac-tests.sh --skip-unknown BetaTests PhoneTests; ends 0; says "^✔ macos: 3 tests"'
"mac: full depth, logs kept" 'export HITLIST_TEST_LOGS=$PWD/kept; run scripts/mac-tests.sh --whole; ends 0; says "full depth"; grep -q "whole= " $NOTES/ran && no "not all at full depth"; [[ -s kept/macos/1.log ]] || no "no logs kept"'
# the core
"core: all pass" 'run scripts/core-tests.sh; ends 0; says "^✔ core: 6 tests, 0 failures in"; [[ "$(cut -d" " -f1 $NOTES/ran | sort)" == "$(sort $LAB/core.txt)" ]] || no "not every test ran once"'
"core: a failure" 'export PRETEND_FAIL="RuleTests/testTwo"; run scripts/core-tests.sh; ends 1; says "^✘ core: 6 tests, 1 failures.*failed: RuleTests/testTwo"; never "second try"'
"core: a crash" 'export PRETEND_CRASH="RuleTests/testOne"; run scripts/core-tests.sh; ends 1; says "a crash in process [0-9]+ \(exit 133\) during RuleTests/testOne"'
"core: one left out" 'export PRETEND_NEVER_TOLD="RuleTests/testTwo"; run scripts/core-tests.sh; ends 1; says "^✘ core: 5 tests.*not reported: RuleTests/testTwo"'
"core: one reported twice" 'export PRETEND_TWICE="RuleTests/testTwo"; run scripts/core-tests.sh; ends 1; says "reported twice: RuleTests/testTwo"'
"core: the build fails" 'export PRETEND_NO_CORE_BUILD=1; run scripts/core-tests.sh; ends 1; says "^✘ core: the build failed"'
# both, and what a change touches
"both: pass" 'run scripts/test.sh core macos; ends 0; says "^✔ core: 6 tests"; says "^✔ macos: 21 tests"'
"both: core fails" 'export PRETEND_FAIL="RuleTests/testTwo"; run scripts/test.sh core macos; ends 1; says "^✘ core"; says "^✔ macos"'
"both: the Mac fails" 'export PRETEND_CRASH="AlphaTests/testOne"; run scripts/test.sh core macos; ends 1; says "^✔ core"; says "^✘ macos"'
"both: a script that dies" 'print "#!/bin/zsh\nprint ✔ macos: all well\nexit 3" > scripts/mac-tests.sh; run scripts/test.sh core macos; ends 1; says "^✘ macos: ended with 3"'
"ios: passes" 'run scripts/test.sh ios; ends 0; says "^✔ ios: 3 tests, 0 failures"; grep -q "name=iPhone 17" $NOTES/xcode || no "another simulator"'
"ios: one failure that passes alone" 'export PRETEND_IOS=fails; run scripts/test.sh ios; ends 0; says "a second try, alone: HITListTests/AlphaTests/testLate"; says "^✔ ios: .*passed on a second try"'
"ios: the app crashed" 'export PRETEND_IOS=crashes; run scripts/test.sh ios; ends 1; says "^✘ ios"; never "second try"'
"ios: a run of nothing" 'export PRETEND_IOS=nothing; run scripts/test.sh ios; ends 1; says "^✘ ios"'
"changed: a page" 'print "// more" >> HITList/Page.swift; run scripts/test.sh changed; ends 0; says "everyday depth"; [[ "$(cut -d/ -f1 $NOTES/ran | sort -u)" == AlphaTests ]] || no "ran $(cut -d/ -f1 $NOTES/ran | sort -u)"'
"changed: sync" 'git checkout -q -b work; print "// more" >> HITList/Services/Sync/Engine.swift; git commit -qam more; run scripts/test.sh changed master; ends 0; says "whole depth"; grep -q "BetaTests/testOne .*whole=1" $NOTES/ran || no "not at full depth"'
"changed: nothing" 'run scripts/test.sh changed; ends 0; says "nothing to test"'
# the release
"release: a version, all the way" 'run scripts/release.sh --version 1.0.1 --quick; ends 0; uploads "ios macos "; exported 2; says "core and macos, side by side|▸ core"; says "everyday depth"; says "How long it took"; says "in all"; says "Done. Version 1.0.1 build 8"
  [[ "$(git tag)" == *build-8* && "$(git tag)" == *v1.0.1* ]] || no "no tags"; [[ -z "$(git status --porcelain)" ]] || no "not all committed"; grep -q "^## 1.0.1 — build 8, " CHANGELOG.md || no "the changelog has no date"
  grep -q "\"build\": 8" docs/version.json || no "version.json"; grep -q "schema=yes" $NOTES/ran || no "the tests did not get the Production schema"
  grep "archive .* begins" $NOTES/xcode | grep -qv "folder holds 0" && no "an archive began on top of another"
  [[ "$(grep "^archive" $NOTES/xcode | head -2 | grep -c begins)" == 2 ]] || no "the archives were not side by side"
  [[ "$(grep -nE "^(archive .* ends|export .*/build.noindex/archives)" $NOTES/xcode | tail -4 | cut -d: -f2 | cut -d" " -f1 | tr "\n" " ")" == "archive archive export export " ]] || no "exported before both were there"'
"release: a build" 'run scripts/release.sh --quick; ends 0; uploads "ios macos "; grep -q "^## 1.0.0 (8) — " CHANGELOG.md || no "the changelog has no date"'
"release: a dry run" 'run scripts/release.sh --no-upload --no-bump --skip-tests --skip-schema-check; ends 0; uploads ""; exported 2; clean; says "Done. Version 1.0.0 build 7"'
"release: one platform" 'run scripts/release.sh macos --no-upload --no-bump --skip-tests; ends 0; [[ -e $NOTES/archive-ios ]] && no "archived the iPhone app"; exported 1'
"release: a test fails" 'export PRETEND_ALWAYS_FAIL="AlphaTests/testTwo"; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "preflight tests failed"; no_archive; uploads ""; clean'
"release: core fails" 'export PRETEND_FAIL="RuleTests/testTwo"; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "preflight tests failed"; no_archive; uploads ""; clean'
"release: a crash in the tests" 'export PRETEND_CRASH="AlphaTests/testTwo"; run scripts/release.sh --version 1.0.1 --quick; ends 1; no_archive; uploads ""; clean'
"release: a second try" 'export PRETEND_FAIL="AlphaTests/testTwo"; run scripts/release.sh --version 1.0.1 --quick; ends 0; uploads "ios macos "; says "Worth telling Claude"'
"release: the iPhone archive fails" 'export PRETEND_ARCHIVE_ios=compile; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "archive failed: ios"; says "File.swift:3:7: error"; grep -q "archive macos ends" $NOTES/xcode || no "did not wait for the other"; exported 0; uploads ""; clean'
"release: the Mac archive fails" 'export PRETEND_ARCHIVE_macos=compile; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "archive failed: macos"; exported 0; uploads ""; clean; [[ "$(wc -l < $NOTES/archive-macos | tr -d " ")" == 1 ]] || no "a compiler error was tried again"'
"release: both archives fail" 'export PRETEND_ARCHIVE_macos=compile PRETEND_ARCHIVE_ios=compile; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "archive failed: ios .*, macos"; exported 0; uploads ""; clean'
"release: an archive that is there, and an exit code that is not 0" 'export PRETEND_ARCHIVE_macos=late; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "archive failed: macos"; exported 0; uploads ""; clean'
"release: a dry run, an archive fails" 'export PRETEND_ARCHIVE_macos=compile; run scripts/release.sh --no-upload --no-bump --skip-tests --skip-schema-check; ends 1; exported 0; uploads ""; clean'
"release: an archive stopped from outside" 'export PRETEND_ARCHIVE_macos=stopped; run scripts/release.sh --version 1.0.1 --quick; ends 0; says "once more, alone"; uploads "ios macos "; exported 2; [[ "$(wc -l < $NOTES/archive-macos | tr -d " ")" == 2 ]] || no "not tried again"
  grep "archive .* begins" $NOTES/xcode | grep -qv "folder holds 0" && no "the second try was not from an empty folder"'
"release: an archive stopped twice" 'export PRETEND_ARCHIVE_macos=gone; run scripts/release.sh --version 1.0.1 --quick; ends 1; exported 0; uploads ""; clean'
"release: Ctrl-C in the archives" 'export PRETEND_ARCHIVE_macos=hangs PRETEND_ARCHIVE_ios=hangs; ctrl_c; ends 130; says "Archive ios and macos"; says "interrupted"; uploads ""; clean'
"release: Ctrl-C in the tests" 'export PRETEND_HANGS="GammaTests/testOne"; ctrl_c; ends 130; says "Preflight tests"; says "interrupted"; no_archive; uploads ""; clean'
"release: Production lacks a field" 'grep -v "title" dev/cloudkit/sync-engine.ckdb > $NOTES/less.ckdb; export PRETEND_SCHEMA=$NOTES/less.ckdb; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "Production lacks what the sync engine sends"; no_archive; uploads ""; clean'
"release: no account" 'mkdir -p build.noindex/archives/HITList-ios.xcarchive; export PRETEND_SIGNING=1; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "Xcode has no developer account"; no_archive; uploads ""; clean'
"release: no phrase data" 'export PRETEND_NO_SIRI=1; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "no Siri phrase data"; uploads ""; clean'
"release: a build that is not this one" 'export PRETEND_OLD_BUILD=7; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "not version 1.0.1 \(8\)"; uploads ""; clean'
"release: a widget of another build" 'export PRETEND_OLD_WIDGET=7; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "HITListWidgets.s CFBundleVersion differs"; uploads ""; clean'
"release: not for Production" 'export PRETEND_CLOUD=Development; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "is not Production"; uploads ""; clean'
"release: an upload fails" 'export PRETEND_NO_UPLOAD=macos; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "upload macos failed"; uploads "ios macos "; grep -q "VERSION: 8" project.yml || no "took back a number that is used up"'
"release: sync changed" 'print "// more" >> HITList/Services/Sync/Engine.swift; git commit -qam more; run scripts/release.sh --version 1.0.1 --quick; ends 0; says "whole depth"; grep -q "whole= " $NOTES/ran && no "not at full depth"'
"release: no tag of the last build" 'git tag -d build-7 >/dev/null; run scripts/release.sh --version 1.0.1 --quick; ends 0; says "whole depth"'
"release: a folder with changes" 'print more >> CHANGELOG.md; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "working tree is dirty"; no_archive; uploads ""'
# the review of brief 239
"review 239: the project can not be generated" 'instead xcodegen "exit 1"; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "✗"; no_archive; uploads ""; clean'
"review 239: the iPhone app can not be unpacked" 'instead unzip "exit 9"; run scripts/release.sh --version 1.0.1 --quick; says "✗"; uploads ""; clean'
"review 239: the Mac app can not be unpacked" 'instead pkgutil "exit 1"; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "✗"; uploads ""; clean'
"review 239: Ctrl-C twice" 'instead xcodegen "sleep 2; exec $LAB/bin/xcodegen"; export PRETEND_ARCHIVE_macos=hangs PRETEND_ARCHIVE_ios=hangs; ctrl_c twice; ends 130; says "interrupted"; uploads ""; clean'
"review 239: what the parts said can not be put together" 'instead cat "case \$1 in *.tsv) exit 1 ;; esac; exec /bin/cat \"\$@\""; export PRETEND_ALWAYS_FAIL="AlphaTests/testTwo RuleTests/testTwo"; run scripts/release.sh --version 1.0.1 --quick; ends 1; never "✔ (core|macos)"; no_archive; uploads ""; clean'
"review 239: tests of another target in the scheme" 'instead xcodebuild "$LAB/bin/xcodebuild \"\$@\"; c=\$?; for a in \"\$@\"; do [ \"\$b\" = -test-enumeration-output-path ] && echo \"    HITListMoreTests/NewTests/testNew()\" >> \"\$a\"; b=\$a; done; exit \$c"; run scripts/mac-tests.sh; ends 1; says "HITListMoreTests"'
"review 239: tests of another target in the package" 'instead swift "$LAB/bin/swift \"\$@\"; c=\$?; [ \"\$1 \$2\" = \"test list\" ] && echo HITListMoreTests.NewTests/testNew; exit \$c"; run scripts/core-tests.sh; ends 1; says "HITListMoreTests"'
"review 239: a crash told behind what the app was writing" 'instead pretend-tests "$LAB/bin/pretend-tests \"\$@\"; c=\$?; [ \$c = 65 ] && echo \"HITList[1:2] connection invalidated oRestarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.\"; exit \$c"; export PRETEND_FAIL="AlphaTests/testTwo"; run scripts/mac-tests.sh; ends 1; never "second try"'
"review 239: changed: a view of the widgets" 'mkdir -p HITListWidgets/Views; print "struct WeekView {}" > HITListWidgets/Views/WeekView.swift; print "final class GammaTests: XCTestCase { let view = WeekView() }" > HITListTests/GammaTests.swift
  git add -A; git commit -qm more; git tag before; print "// more" >> HITListWidgets/Views/WeekView.swift; run scripts/test.sh changed before; ends 0; never "nothing to test"; grep -q "^GammaTests/" $NOTES/ran || no "the class that names it did not run"'
"review 239: changed: the schema file of the engine" 'print "// more" >> dev/cloudkit/sync-engine.ckdb; run scripts/test.sh changed; never "nothing to test"'
# what mending those findings added
"mac: what went wrong can not be read" 'instead awk "case \"\$*\" in *failed*unreported*|*\" == \\\"failed\\\" { print\"*) exit 2 ;; esac; exec /usr/bin/awk \"\$@\""; export PRETEND_ALWAYS_FAIL="AlphaTests/testTwo"; run scripts/mac-tests.sh; ends 1; says "^✘ macos: .*it does not add up: 20 passed, 0 failed and 0 not reported, of 21 tests"'
"mac: nothing was shared out" 'instead awk "case \"\$*\" in *plain=*) exit 2 ;; esac; exec /usr/bin/awk \"\$@\""; run scripts/test.sh core macos; ends 1; says "^✘ core: the tests could not be shared out"; says "^✘ macos: the tests could not be shared out"; [[ -e $NOTES/ran ]] && no "tests ran"'
"mac: a hung test is named while it hangs" 'export PRETEND_HANGS="GammaTests/testOne" PRETEND_HANG_TILL_SAID=1 HITLIST_TEST_QUIET=2; run scripts/test.sh core macos; ends 0; says "^▸ macos: for [0-9]+ s now in GammaTests/testOne\. .*The log: /.*/[0-9]+\.log"; [[ "$(grep -c "^▸ macos: for" $NOTES/out)" == 1 ]] || no "said $(grep -c "^▸ macos: for" $NOTES/out) times"'
"core: a hung test is named while it hangs" 'export PRETEND_HANGS="RuleTests/testTwo" PRETEND_HANG_TILL_SAID=1 HITLIST_TEST_QUIET=2; run scripts/core-tests.sh; ends 0; says "^▸ core: for [0-9]+ s now in RuleTests/testTwo"'
"ios: a hung test is named while it hangs" 'export PRETEND_HANGS="AlphaTests/testTwo" PRETEND_HANG_TILL_SAID=1 HITLIST_TEST_QUIET=2; run scripts/test.sh ios; ends 0; says "^▸ ios: for [0-9]+ s now in AlphaTests/testTwo"'
"both: Ctrl-C names the test that hangs" 'export PRETEND_HANGS="GammaTests/testOne"; ctrl_c scripts/test.sh core macos; ends 130; says "^(✔ core: 6 tests|✘ core: interrupted)"; says "^  in GammaTests/testOne( for [0-9]+ s)?: /"; says "^✘ macos: interrupted in its tests"
  log=$(sed -nE "s/^  in GammaTests.testOne[^:]*: //p" $NOTES/out); [[ -s "$log" ]] || no "no such log: $log"'
"both: Ctrl-C with the suites one after the other, as on GitHub" 'instead sysctl "echo 3"; export PRETEND_HANGS="GammaTests/testOne"; ctrl_c scripts/test.sh core macos; ends 130; says "^✔ core: 6 tests"; says "^✘ macos: interrupted in its tests"'
"both: Ctrl-C names the test that hangs, on a busy Mac" 'instead tail "sleep 1; exec /usr/bin/tail \"\$@\""; export PRETEND_HANGS="GammaTests/testOne"; ctrl_c scripts/test.sh core macos; ends 130; says "^  in GammaTests/testOne( for [0-9]+ s)?: /"; says "^✘ macos: interrupted in its tests"'
"core: Ctrl-C names the test that hangs" 'export PRETEND_HANGS="RuleTests/testTwo"; ctrl_c scripts/test.sh core; ends 130; says "^  in RuleTests/testTwo( for [0-9]+ s)?: /"; says "^✘ core: interrupted in its tests"'
"ios: Ctrl-C names the test that hangs" 'export PRETEND_HANGS="AlphaTests/testTwo"; ctrl_c scripts/test.sh ios; ends 130; says "^▸ ios"; says "^  in AlphaTests/testTwo( for [0-9]+ s)?: /"'
"release: Ctrl-C names the test that hangs" 'export PRETEND_HANGS="GammaTests/testOne"; ctrl_c; ends 130; says "^  in GammaTests/testOne( for [0-9]+ s)?: /"; says "✗ interrupted"; clean'
"release: the app can not be read" 'instead codesign "exit 1"; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "✗ stopped in \"Verify entitlements ios\": a command failed with 1 \(scripts/release.sh, line [0-9]+\)"; says "the build number is as it was"; uploads ""; clean
  line=$(grep -oE "release.sh, line [0-9]+" $NOTES/out | grep -oE "[0-9]+"); [[ "$(sed -n "${line}p" scripts/release.sh)" == *codesign* ]] || no "line $line is not the one"'
"release: an export that fails and says nothing" 'instead xcodebuild "case \"\$*\" in *-exportArchive*) exit 70 ;; esac; exec $LAB/bin/xcodebuild \"\$@\""; run scripts/release.sh --version 1.0.1 --quick; ends 1; says "✗ export ios failed"; uploads ""; clean'
"release: Ctrl-C twice while it puts things back" 'instead git "[ \"\$1\" = checkout ] && sleep 2; exec /usr/bin/git \"\$@\""; export PRETEND_ARCHIVE_macos=hangs PRETEND_ARCHIVE_ios=hangs; ctrl_c twice; ends 130; says "the build number is as it was"; uploads ""; clean'
"release: Ctrl-C while the project is generated" 'instead xcodegen "$LAB/bin/xcodegen; echo \$\$ > \$NOTES/hangs; exec sleep 60"; ctrl_c; ends 130; says "✗"; says "the build number is as it was"; no_archive; uploads ""; clean'
"release: what was changed can not be taken back" 'instead git "[ \"\$1\" = checkout ] && exit 128; exec /usr/bin/git \"\$@\""; export PRETEND_CRASH="AlphaTests/testTwo"; run scripts/release.sh --version 1.0.1 --quick; ends 1; never "as it was"; says "could not be taken back. Before the next run: git checkout -- project.yml"; no_archive; uploads ""'
"release: uploaded, and the commit fails" 'instead git "[ \"\$1\" = commit ] && exit 1; exec /usr/bin/git \"\$@\""; run scripts/release.sh --version 1.0.1 --quick; ends 1; uploads "ios macos "; says "stopped in \"Commit and tag build 8\""; says "Build 8 may be with Apple already"; grep -q "VERSION: 8" project.yml || no "took back a number that is used up"'
"changed: code no test names" 'mkdir HITListMCP; print "print(1)" > HITListMCP/main.swift; run scripts/test.sh changed; ends 0; never "nothing to test"; says "not judged here.*HITListMCP/main.swift"; says "no test ran: code changed"; [[ -e $NOTES/ran ]] && no "tests ran"'
"changed: a file that is gone" 'git rm -q HITList/Page.swift; run scripts/test.sh changed; ends 0; grep -q "^AlphaTests/" $NOTES/ran || no "the class that names what it held did not run"'
"changed: a type too many tests name" 'for i in {1..13}; do print "final class N${i}Tests: XCTestCase { let theme = Theme() }" > HITListTests/N${i}Tests.swift; done; git add -A; git commit -qm more; print "// more" >> HITList/Theme.swift; run scripts/test.sh changed HEAD; ends 0; says "too many tests to say which: Theme"; says "no test ran: code changed"'
"changed: a file a test reads" 'print "final class GammaTests: XCTestCase { let file = \"dev/cloudkit/sync-engine.ckdb\" }" > HITListTests/GammaTests.swift; git add -A; git commit -qm more; print "// more" >> dev/cloudkit/sync-engine.ckdb; run scripts/test.sh changed HEAD; ends 0; says "whole depth"; [[ "$(cut -d/ -f1 $NOTES/ran | sort -u)" == GammaTests ]] || no "ran $(cut -d/ -f1 $NOTES/ran | sort -u)"'
"changed: words only" 'print more >> CHANGELOG.md; print more > dev/NOTES.md; run scripts/test.sh changed; ends 0; says "nothing to test"'
"changed: how deep" 'for f in HITList/Services/Sync/New.swift HITList/Services/Claude/New.swift HITList/Services/Intents/AskHITListIntent.swift HITListMCP/main.swift HITList/Services/Dates/DayAnchoring.swift HITListCore/Sources/HITListCore/DayAnchor.swift dev/cloudkit/sync-engine.ckdb; do
    mkdir -p ${f:h}; print "// more" >> $f; [[ "$(scripts/changed-tests.sh --depth HEAD)" == whole ]] || no "not whole for $f"; git clean -fdq; git checkout -q .; done
  for f in HITList/Page.swift HITList/Services/Intents/AddTaskIntent.swift docs/version.json; do mkdir -p ${f:h}; print "// more" >> $f; [[ "$(scripts/changed-tests.sh --depth HEAD)" == everyday ]] || no "whole for $f"; git clean -fdq; git checkout -q .; done'
)

export LAB PATH="$LAB/bin:$PATH" HITLIST_TEST_PARTS=3
unset HITLIST_TEST_LOGS HITLIST_ROOT HITLIST_TEST_DD TEST_RUNNER_HITLIST_WHOLE_TESTS HITLIST_WHOLE_TESTS TEST_RUNNER_HITLIST_UNSIGNED TEST_RUNNER_HITLIST_CLOUDKIT_SCHEMA ASC_KEY_ID ASC_ISSUER_ID
names=(${(ko)CASE}); [[ -n "${1:-}" ]] && names=(${(M)names:#*$1*})
clock=$SECONDS; n=0
for name in $names; do
  n=$((n + 1))
  (
    trap - EXIT; export NOTES="$LAB/said/$n"; mkdir -p "$NOTES"; : > "$NOTES/xcode"; : > "$NOTES/uploads"
    cp -R "$LAB/repo" "$LAB/work-$n" && cd "$LAB/work-$n" || exit 1
    eval "$CASE[$name]"
    print done > "$NOTES/done"
  ) &
  (( n % 12 )) || wait
done
wait
failed=0; n=0
for name in $names; do
  n=$((n + 1)); NOTES="$LAB/said/$n"; [[ -e "$NOTES/done" ]] || print "did not come to its end" >> "$NOTES/wrong"
  [[ -s "$NOTES/wrong" ]] || continue
  failed=$((failed + 1)); print "✘ $name"; sed 's/^/    /' "$NOTES/wrong"; print "    --- it said:"; tail -25 "$NOTES/out" | sed 's/^/    | /'
done
if (( ${#names} == 0 )); then print "✘ scripts: no such case"; exit 1; fi
if (( failed )); then print "✘ scripts: $failed of ${#names} cases failed in $(( SECONDS - clock ))s"; exit 1; fi
print "✔ scripts: ${#names} cases, 0 failures in $(( SECONDS - clock ))s"
